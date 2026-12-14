import AppKit
import StudioCore

extension StudioStore {
    func submit() {
        guard canSend, let session = selected else { return }
        if overlapsRunningTask(session) {
            conflict = session
            return
        }
        session.starting = true
        session.error = nil
        session.lastResult = ""
        session.pendingText = session.draft
        session.activeSince = Date()
        Task { await send(session) }
    }

    private func send(_ session: ChatSession) async {
        defer { session.starting = false; if session.turnID == nil { session.pendingText = "" } }
        let prompt = session.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            guard let model = model(for: session),
                  let project = projects.first(where: { $0.root == session.root }) else {
                throw StudioError("请检查项目和模型。")
            }
            guard try ProjectScope.directory(session.root).path == session.root.path else {
                throw StudioError("项目路径已改变，请重新添加。")
            }
            if !session.resumed {
                let isNew = session.threadID == nil
                let summary = try await client.openThread(in: session.root, model: model.id,
                                                          access: session.access, resume: session.threadID)
                session.threadID = summary.id
                session.resumed = true
                if isNew {
                    session.title = String((prompt.isEmpty ? "附件任务" : prompt).prefix(75)).replacingOccurrences(of: "\n", with: " ")
                    session.loaded = true
                }
                if selected === session { preferences.set(summary.id, forKey: "selectedThread") }
            }
            guard !session.stopRequested, !closing, let thread = session.threadID else {
                session.stopRequested = false
                session.lastResult = "已取消"
                session.activeSince = nil
                return
            }
            let input = try userInput(session, prompt: prompt, model: model)
            session.updated = Date()
            rememberAccess(session)
            project.sessions.removeAll { $0 === session }
            project.sessions.insert(session, at: 0)
            let turn = try await client.send(thread: thread, input: input, model: model,
                                             effort: session.effort, access: session.access)
            session.draft = ""
            session.attachments = []
            session.skill = nil
            if session.lastResult.isEmpty && session.turnID == nil { session.turnID = turn }
            if session.stopRequested, session.turnID != nil { await interrupt(session) }
            if !session.supportsGoals { await loadGoal(session) }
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
        if session.goal?.active == true {
            do { session.goal = try await client.setGoal(thread: thread, status: "paused") }
            catch { session.error = "目标暂停失败。\(error.localizedDescription)" }
        }
        guard let turn = session.turnID else { session.stopRequested = false; return }
        do {
            try await client.interrupt(thread: thread, turn: turn)
            if session.turnID == turn {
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
        let request = Approval(event)
        guard let thread = event.threadID ?? request?.threadID,
              let session = sessions.first(where: { $0.threadID == thread }) else {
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
        case "serverRequest/resolved": session.approvals.removeAll { $0.id == p["requestId"] }
        case "thread/name/updated": if let name = p["threadName"].string { session.title = name }
        case "thread/goal/updated": session.goal = Goal(p["goal"]); session.supportsGoals = true
        case "thread/goal/cleared": session.goal = nil
        case "turn/started":
            session.turnID = event.turnID
            session.activeSince = Date()
            session.lastResult = ""
            session.error = nil
        case "item/started", "item/completed":
            if p["item"]["type"] == "userMessage" { session.pendingText = "" }
            if p["item"]["type"] == "fileChange" && event.method == "item/completed" { refreshRequest += 1 }
        case "error":
            if p["willRetry"].bool != true { session.error = p["error"]["message"].string }
        case "turn/completed":
            guard session.turnID == nil || event.turnID == session.turnID else { return }
            session.activeSince = nil
            session.pendingText = ""
            session.turnID = nil
            session.stopRequested = false
            session.approvals.removeAll { $0.params["turnId"].string == event.turnID || $0.params["turnId"] == .null }
            session.updated = Date()
            session.unread = selected !== session || !NSApp.isActive
            let status = p["turn"]["status"].string
            session.lastResult = status == "completed" ? "已完成" : status == "interrupted" ? "已停止" : "失败"
            if status == "completed" { session.error = nil }
            refreshRequest += 1
            notifyCompletion(session)
        default: break
        }
        if event.method == "serverRequest/resolved" { refreshBadge() }
        session.transcript.receive(event)
    }

    func shutdown(completion: @escaping @Sendable () -> Void) {
        closing = true
        var turns: [String: String] = [:], goals: [String] = []
        for session in running {
            guard let thread = session.threadID else { continue }
            if let id = session.turnID { turns[thread] = id }
            if session.goal?.active == true { goals.append(thread) }
        }
        client.terminate(turns: turns, pauseGoals: goals, completion: completion)
    }
}
