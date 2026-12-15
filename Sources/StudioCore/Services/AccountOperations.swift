import Foundation

/// Account panes only expose read operations. Never retain entire account replies,
/// bearer tokens, server URLs, or opaque purchase/reset identifiers in UI state.
extension CodexClient {
    /// Retry a transient read once, on the same connection only. Never retry
    /// invalid parameters, denied requests or account changes.
    private func readUsage(_ method: String, _ params: JSON = [:], timeout: Double) async throws -> JSON {
        let process = pid
        do {
            return try await request(method, params, timeout: timeout)
        } catch let error as StudioError {
            guard state == .ready, Self.canRetryUsage(error) else { throw error }
            try await Task.sleep(for: .milliseconds(850))
            guard process != nil, process == pid, state == .ready else { throw error }
            return try await request(method, params, timeout: timeout)
        }
    }

    nonisolated static func canRetryUsage(_ error: StudioError) -> Bool {
        let description = error.message.lowercased()
        if [-32601, -32602].contains(error.code) ||
            ["401", "403", "429", "not logged in", "unauthorized", "forbidden", "not supported",
             "unsupported", "requires authentication"].contains(where: description.contains) { return false }
        return ["timeout", "timed out", "超时", "connection reset", "network", "error sending request",
                "temporarily unavailable", "502", "503", "504"].contains(where: description.contains)
    }

    public func quota() async throws -> AccountQuota {
        let response = try await readUsage("account/rateLimits/read", ["excludeResetCreditDetails": true], timeout: 18)
        return try AccountQuota(response)
    }

    public func activity() async throws -> AccountActivity {
        let response = try await readUsage("account/usage/read", timeout: 22)
        return AccountActivity(response)
    }

    public func cost(thread: String) async throws -> ThreadCost? {
        let response = try await readUsage("account/usage/read", ["threadId": .string(thread)], timeout: 16)
        return ThreadCost(response["threadUsage"], thread: thread)
    }

    public func accountDetails(_ detail: AccountDetail) async throws -> [AccountRow] {
        let raw: JSON
        switch detail {
        case .security: raw = try await request("account/securitySetup/read", timeout: 15)
        case .voices: raw = try await request("account/voiceSettings/read", timeout: 18)
        case .memory: raw = try await request("memory/status", timeout: 10)
        case .plugins: raw = try await request("plugin/installed", timeout: 20)
        case .connections: raw = try await request("app/installed", timeout: 20)
        }
        return try await Task.detached(priority: .userInitiated) { try detail.rows(raw) }.value
    }

    public func archive(thread: String) async throws {
        _ = try await request("thread/archive", ["threadId": .string(thread)])
    }

    public func unarchive(thread: String, in directory: URL) async throws -> ThreadSummary {
        let reply = try await request("thread/unarchive", ["threadId": .string(thread)])
        guard let summary = ThreadSummary(reply["thread"]), summary.id == thread,
              ProjectScope.matches(summary.cwd, directory) else { throw StudioError("恢复结果与当前项目不符，请刷新历史。") }
        return summary
    }
}

public struct AccountRow: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let detail: String
    public let badge: String
}

public enum AccountDetail: Sendable {
    case security, voices, memory, plugins, connections

    func rows(_ raw: JSON) throws -> [AccountRow] {
        switch self {
        case .security:
            guard let title = raw["notice"]["title"].nonEmpty else { return [] }
            return [.init(id: "notice", name: title, detail: raw["notice"]["description"].string ?? "", badge: "")]
        case .memory:
            guard let ready = raw["v2Ready"].bool, let count = raw["v2ConsolidatedThreads"].int else {
                throw StudioError("Codex 未返回记忆状态。")
            }
            return [.init(id: "memory", name: "Codex 记忆", detail: "已整合 \(count) 个会话",
                          badge: ready ? "已就绪" : "尚未就绪")]
        case .voices:
            let selected = raw["selected"].string
            return raw["voices"].array.compactMap { value -> AccountRow? in
                guard let id = value["voice"].nonEmpty else { return nil }
                return .init(id: id, name: value["name"].nonEmpty ?? id,
                             detail: value["description"].nonEmpty ?? value["accent"].string ?? "",
                             badge: selected == id ? "当前语音" : "")
            }.sorted { !$0.badge.isEmpty && $1.badge.isEmpty }
        case .plugins:
            var result: [AccountRow] = [], seen = Set<String>()
            for source in raw["marketplaces"].array {
                for plugin in source["plugins"].array where plugin["installed"].bool == true {
                    guard let id = plugin["id"].nonEmpty, seen.insert(id).inserted,
                          let title = plugin["interface"]["displayName"].nonEmpty ?? plugin["name"].nonEmpty else { continue }
                    let subtitle = [source["name"].nonEmpty, plugin["localVersion"].nonEmpty].compactMap { $0 }.joined(separator: " · ")
                    result.append(.init(id: id, name: title, detail: subtitle, badge: plugin["enabled"].bool == true ? "已启用" : "已停用"))
                }
            }
            return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .connections:
            return raw["apps"].array.compactMap { value -> AccountRow? in
                guard let id = value["id"].nonEmpty else { return nil }
                return .init(id: id, name: value["runtimeName"].nonEmpty ?? "未命名连接",
                             detail: "", badge: value["enabled"].bool == false ? "已停用" :
                                value["callable"].bool == true ? "可调用" : "暂不可调用")
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }
}
