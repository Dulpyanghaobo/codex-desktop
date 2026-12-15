import AppKit
import StudioCore

extension StudioStore {
    func submit() {
        guard canSend, let session = selected else { return }
        if let command = ComposerAction.parse(session.draft) {
            perform(command.action, in: session, remainder: command.remainder)
            guard (command.action == .plan || command.action == .image), !command.remainder.isEmpty,
                  session.draft == command.remainder else { return }
        }
        if session.mode != .standard,
           let reason = unavailable(session.mode == .image ? .image : .plan, in: session) {
            session.error = reason
            return
        }
        if overlapsRunningTask(session) {
            conflict = session
            return
        }
        session.starting = true
        session.error = nil
        session.lastResult = ""
        session.runningMode = session.mode
        let pending = TaskMode.displayText(session.mode.inputText(session.draft))
        session.pendingText = ([pending] + session.attachments.map { "附件 · " + $0.lastPathComponent })
            .filter { !$0.isEmpty }.joined(separator: "\n")
        session.activeSince = Date()
        Task { await send(session) }
    }

    func ensureThread(_ session: ChatSession, title: String, model: CodexModel) async throws -> String {
        guard let project = projects.first(where: { $0.root == session.root }),
              try ProjectScope.directory(session.root).path == session.root.path else {
            throw StudioError("项目路径已改变，请重新添加。")
        }
        guard session.access != .fullAccess || features.fullAccess else {
            throw StudioError("本机 Codex 不允许完全访问，请切换到受限模式。")
        }
        if !session.resumed {
            let isNew = session.threadID == nil
            let summary = try await client.openThread(in: session.root, model: model.id,
                                                      access: session.access, resume: session.threadID)
            session.threadID = summary.id
            session.resumed = true
            if isNew {
                session.title = String((title.isEmpty ? "附件任务" : title).prefix(75)).replacingOccurrences(of: "\n", with: " ")
                session.loaded = true
            }
            if selected === session { preferences.set(summary.id, forKey: "selectedThread") }
        }
        guard let thread = session.threadID else { throw StudioError("尚未建立会话。") }
        sessionsByThread[thread] = session
        session.updated = Date()
        rememberAccess(session)
        project.sessions.removeAll { $0 === session || $0.threadID == thread }
        project.sessions.insert(session, at: 0)
        return thread
    }

    private func send(_ session: ChatSession) async {
        defer { session.starting = false; if session.turnID == nil { session.pendingText = "" } }
        let prompt = session.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let mode = session.runningMode
        do {
            guard let model = model(for: session) else { throw StudioError("请先选择可用模型。") }
            let thread = try await ensureThread(session, title: TaskMode.displayText(mode.inputText(prompt)), model: model)
            guard !session.stopRequested, !closing else {
                session.stopRequested = false
                session.lastResult = "已取消"
                session.activeSince = nil
                return
            }
            var input = try userInput(session, prompt: mode.inputText(prompt), model: model)
            if let image = session.referenceImage {
                guard model.acceptsImages else { throw StudioError("该模型未声明支持参考图，请切换模型。") }
                input.append(try await image.referenceInput())
            }
            guard !session.stopRequested && !closing else {
                session.stopRequested = false
                session.lastResult = "已取消"
                session.activeSince = nil
                return
            }
            let turn = try await client.send(thread: thread, input: input, model: model,
                                             effort: session.effort, access: session.access,
                                             mode: features.plans ? mode : nil, tierForTurn: session.tierForTurn)
            session.draft = ""
            session.attachments = []
            session.referenceImage = nil
            session.skill = nil
            session.tierForTurn = nil
            if mode == .image { session.mode = .standard }
            if session.lastResult.isEmpty && session.turnID == nil { session.turnID = turn }
            if session.stopRequested, session.turnID != nil { await interrupt(session) }
        } catch {
            session.stopRequested = false
            if session.turnID == nil { session.activeSince = nil }
            session.error = error.localizedDescription
        }
    }

    func userInput(_ session: ChatSession, prompt: String, model: CodexModel) throws -> [JSON] {
        var input: [JSON] = []
        if !prompt.isEmpty { input.append(.textInput(prompt)) }
        for attachment in session.attachments {
            input.append(try ProjectFiles.attachmentInput(attachment, in: session.root, acceptsImages: model.acceptsImages))
        }
        if let skill = session.skill, let name = skill["name"].string, let path = skill["path"].string {
            input.append(["type": "skill", "path": .string(path), "name": .string(name)])
        }
        return input
    }

    func stop(_ session: ChatSession) {
        guard session.busy, !session.stopRequested else { return }
        session.stopRequested = true
        if session.turnID != nil || !session.starting { Task { await interrupt(session) } }
    }

    func interrupt(_ session: ChatSession) async {
        guard let thread = session.threadID else { session.stopRequested = false; return }
        guard session.interruptPending == nil else { return }
        let token = UUID()
        session.interruptPending = token
        defer { if session.interruptPending == token { session.interruptPending = nil } }
        if session.goal?.active == true {
            do { session.goal = try await client.setGoal(thread: thread, status: "paused") }
            catch { session.error = "目标暂停失败。\(error.localizedDescription)" }
        }
        guard session.interruptPending == token else { return }
        guard let turn = session.turnID else { session.stopRequested = false; return }
        do {
            try await client.interrupt(thread: thread, turn: turn)
            if session.turnID == turn {
                if session.interruptPending == token { session.interruptPending = nil }
                try await Task.sleep(for: .seconds(3))
                if session.turnID == turn {
                    session.stopRequested = false
                    session.error = "正在等待服务端确认停止，可再次停止。"
                }
            }
        } catch {
            if session.turnID == turn { session.error = error.localizedDescription; session.stopRequested = false }
        }
    }

    func respond(_ approval: Approval, in session: ChatSession, answer: Approval.Answer) {
        do {
            try client.respond(approval, with: answer)
            session.approvals.removeAll { $0.id == approval.id }
            refreshBadge()
        } catch { session.error = error.localizedDescription }
    }

    func receive(_ event: CodexEvent) {
        switch event.method {
        case "account/rateLimits/updated":
            usageChanged()
            return
        case "account/updated":
            if event.params["reason"] != "workspaceRoutingReady" {
                usage.clear()
                auth = nil
                refreshAccount()
                Task { await refreshModels() }
            }
            return
        default: break
        }
        let request = Approval(event)
        guard let thread = event.threadID ?? request?.threadID,
              let session = sessionsByThread[thread] else {
            if let request { try? client.respond(request, with: .cancel) }
            return
        }
        if let request {
            session.approvals.removeAll { $0.id == request.id }
            session.approvals.append(request)
            refreshBadge()
            return
        }
        let p = event.params
        switch event.method {
        case "serverRequest/resolved":
            session.approvals.removeAll { $0.id == p["requestId"] }
            refreshBadge()
            return
        case "thread/name/updated":
            if let name = p["threadName"].string { session.title = name }
            return
        case "thread/goal/updated":
            session.goal = Goal(p["goal"])
            session.supportsGoals = true
            return
        case "thread/goal/cleared":
            session.goal = nil
            return
        case "turn/started":
            session.turnID = event.turnID
            if session.activeSince == nil { session.activeSince = Date() }
            session.lastResult = ""
            session.error = nil
        case "item/started", "item/completed":
            if p["item"]["type"] == "userMessage" { session.pendingText = "" }
            if p["item"]["type"] == "fileChange" && event.method == "item/completed" { refreshRequest += 1 }
        case "error":
            if p["willRetry"].bool != true { session.error = p["error"]["message"].string }
            return
        case "turn/completed":
            guard session.turnID == nil || event.turnID == session.turnID else { return }
            session.activeSince = nil
            session.pendingText = ""
            session.turnID = nil
            session.stopRequested = false
            session.interruptPending = nil
            session.approvals.removeAll { $0.params["turnId"].string == event.turnID || $0.params["turnId"] == .null }
            session.updated = Date()
            session.unread = settingsOpen || selected !== session || !NSApp.isActive
            let status = p["turn"]["status"].string
            session.lastResult = status == "completed" ? "已完成" : status == "interrupted" ? "已停止" : "失败"
            if status == "completed" { session.error = nil }
            refreshRequest += 1
            notifyCompletion(session)
            usageChanged()
        case "item/agentMessage/delta", "item/plan/delta", "item/mcpToolCall/progress",
             "item/fileChange/patchUpdated", "item/fileChange/outputDelta", "item/commandExecution/outputDelta",
             "turn/diff/updated", "turn/plan/updated", "model/rerouted", "thread/tokenUsage/updated": break
        default: return
        }
        session.transcript.receive(event)
    }

    func shutdown(completion: @escaping @Sendable () -> Void) {
        closing = true
        usage.clear()
        var turns: [String: String] = [:], goals: [String] = []
        for session in running {
            guard let thread = session.threadID else { continue }
            if let id = session.turnID { turns[thread] = id }
            if session.goal?.active == true { goals.append(thread) }
        }
        client.terminate(turns: turns, pauseGoals: goals, completion: completion)
    }
}
