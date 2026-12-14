import Foundation

extension CodexClient {
    public func account() async throws -> AccountStatus {
        AccountStatus(try await request("account/read", ["refreshToken": false]))
    }

    private func allPages(_ method: String, params: [String: JSON]) async throws -> [JSON] {
        var parameters = params
        var result: [JSON] = [], seen = Set<String>()
        while true {
            let response = try await request(method, .object(parameters))
            result += response["data"].array
            guard let cursor = response["nextCursor"].string, !cursor.isEmpty else { return result }
            guard seen.insert(cursor).inserted else { throw StudioError("服务端返回了重复的分页游标。") }
            parameters["cursor"] = .string(cursor)
        }
    }

    public func models() async throws -> [CodexModel] {
        try await allPages("model/list", params: ["limit": 100, "includeHidden": false]).compactMap(CodexModel.init)
    }

    public func threads(in directory: URL, cursor: String? = nil, only threadID: String? = nil) async throws -> (data: [ThreadSummary], next: String?) {
        var params: [String: JSON] = ["cwd": .string(directory.path), "currentAccountOnly": true,
                                      "limit": 40, "sortKey": "updated_at", "sortDirection": "desc",
                                      "sourceKinds": ["cli", "vscode", "appServer", "exec", "unknown"]]
        if let cursor { params["cursor"] = .string(cursor) }
        if let threadID { params["includedThreadIds"] = [.string(threadID)] }
        let response = try await request("thread/list", .object(params))
        let rows = response["data"].array.compactMap(ThreadSummary.init).filter { ProjectScope.matches($0.cwd, directory) }
        return (rows, response["nextCursor"].string)
    }

    @discardableResult
    public func openThread(in directory: URL, model: String?, access: AccessMode, resume id: String? = nil) async throws -> ThreadSummary {
        var params: [String: JSON] = [
            "cwd": .string(directory.path), "approvalPolicy": "untrusted", "approvalsReviewer": "user",
            "permissions": .string(permissions.id(for: access)), "runtimeWorkspaceRoots": [.string(directory.path)],
            "config": permissions.configuration(executable: executable)
        ]
        if let model { params["model"] = .string(model) }
        if let id { params["threadId"] = .string(id); params["excludeTurns"] = true }
        else { params["ephemeral"] = false }
        let body = try await request(id == nil ? "thread/start" : "thread/resume", .object(params), timeout: 90)
        guard let thread = ThreadSummary(body["thread"]), id == nil || thread.id == id,
              ProjectScope.matches(thread.cwd, directory), ProjectScope.matches(body["cwd"].string, directory) else {
            throw StudioError("Codex 会话与选定的目录不符，已阻止发送。")
        }
        try permissions.verify(body, mode: access, directory: directory)
        return thread
    }

    public func history(thread: String, cursor: String? = nil) async throws -> (turns: [JSON], next: String?) {
        var params: [String: JSON] = ["threadId": .string(thread), "sortDirection": "desc",
                                      "itemsView": "full", "limit": 20]
        if let cursor { params["cursor"] = .string(cursor) }
        let response = try await request("thread/turns/list", .object(params), timeout: 60)
        return (Array(response["data"].array.reversed()), response["nextCursor"].string)
    }

    public func rename(thread: String, title: String) async throws {
        _ = try await request("thread/name/set", ["threadId": .string(thread), "name": .string(title)])
    }

    public func send(thread: String, input: [JSON], model: CodexModel, effort: String?, access: AccessMode) async throws -> String {
        guard !input.isEmpty else { throw StudioError("请输入任务。") }
        var params: [String: JSON] = [
            "threadId": .string(thread), "input": .array(input), "model": .string(model.id),
            "approvalPolicy": "untrusted", "approvalsReviewer": "user", "permissions": .string(permissions.id(for: access))
        ]
        if let level = model.effort(effort) { params["effort"] = .string(level) }
        let response = try await request("turn/start", .object(params), timeout: 90)
        guard let id = response["turn"]["id"].string else { throw StudioError("缺少任务编号。") }
        return id
    }

    public func interrupt(thread: String, turn: String, timeout: Double = 12) async throws {
        // 0.174 can acknowledge turn/start before installing its interrupt target.
        // Only retry this narrow race and never substitute a different turn ID.
        for attempt in 0...5 {
            guard lastCompletion[thread] != turn else { return }
            do {
                _ = try await request("turn/interrupt", ["threadId": .string(thread), "turnId": .string(turn)], timeout: timeout)
                return
            } catch let error as StudioError where attempt < 5 && error.code == -32600
                && error.message.localizedCaseInsensitiveContains("no active turn") {
                try await Task.sleep(for: .milliseconds(80 << attempt))
            }
        }
    }

    public func goal(thread: String) async throws -> Goal? {
        let response = try await request("thread/goal/get", ["threadId": .string(thread)])
        return Goal(response["goal"])
    }

    /// Unlike a manual turn, an active Goal can start working without a turn/start.
    /// Install the current selection on the live thread before activating it.
    public func configureGoal(thread: String, model: CodexModel, effort: String?, access: AccessMode) async throws {
        var params: [String: JSON] = [
            "threadId": .string(thread), "model": .string(model.id), "approvalPolicy": "untrusted",
            "approvalsReviewer": "user", "permissions": .string(permissions.id(for: access))
        ]
        if let level = model.effort(effort) { params["effort"] = .string(level) }
        _ = try await request("thread/settings/update", .object(params))
    }

    public func setGoal(thread: String, objective: String? = nil, status: String, budget: Int? = nil) async throws -> Goal {
        var params: [String: JSON] = ["threadId": .string(thread), "origin": "user", "status": .string(status)]
        if let objective { params["objective"] = .string(objective) }
        if let budget { params["tokenBudget"] = .int(budget) }
        guard let value = Goal(try await request("thread/goal/set", .object(params))["goal"]) else {
            throw StudioError("服务端未返回目标状态。")
        }
        return value
    }

    public func clearGoal(thread: String) async throws {
        _ = try await request("thread/goal/clear", ["threadId": .string(thread)])
    }

    public func skills(in directory: URL, reload: Bool = false) async throws -> [JSON] {
        let reply = try await request("skills/list", ["cwds": [.string(directory.path)], "forceReload": .bool(reload)])
        return reply["data"].array.filter { ProjectScope.matches($0["cwd"].string, directory) }.flatMap { $0["skills"].array }
    }

    public func mcpServers(thread: String?) async throws -> [JSON] {
        var params: [String: JSON] = ["limit": 40, "detail": "toolsAndAuthOnly"]
        if let thread { params["threadId"] = .string(thread) }
        return try await allPages("mcpServerStatus/list", params: params)
    }

    public func reloadMCP() async throws {
        _ = try await request("config/mcpServer/reload")
    }
}

extension JSON {
    public static func textInput(_ text: String) -> Self {
        ["type": "text", "text": .string(text), "text_elements": []]
    }
}
