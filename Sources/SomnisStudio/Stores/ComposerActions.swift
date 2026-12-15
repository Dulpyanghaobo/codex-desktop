import Foundation
import StudioCore

enum ComposerPopover: String, Identifiable {
    case actions, model, access
    var id: Self { self }
}

extension StudioStore {
    func unavailable(_ action: ComposerAction, in session: ChatSession) -> String? {
        switch action {
        case .image, .plan, .goal:
            if action == .goal && (session.goal != nil || session.supportsGoals) { return nil }
            guard connected else { return "请先连接 Codex。" }
            guard capabilitiesLoaded else { return "正在检查本机 Codex 功能，请稍候。" }
            if action == .image && !features.images { return "当前 Codex 提供方没有启用图片生成。" }
            if action == .plan && !features.plans { return "当前 Codex 没有提供计划模式。" }
            if action == .goal && !features.goals { return "当前 Codex 没有启用 Goal 功能。" }
        default: break
        }
        return nil
    }

    func perform(_ action: ComposerAction, in session: ChatSession, remainder: String? = nil) {
        guard selected === session, !session.starting else { return }
        if action != .usage { settingsOpen = false }
        if let reason = unavailable(action, in: session) {
            session.error = reason
            return
        }
        if let remainder { session.draft = remainder }
        switch action {
        case .image, .plan:
            let next: TaskMode = action == .image ? .image : .plan
            session.mode = session.mode == next && remainder == "" ? .standard : next
            focusRequest += 1
        case .goal:
            if session.goal == nil && (session.goalDraft.isEmpty || remainder?.isEmpty == false) {
                session.goalDraft = session.draft
            }
            goalEditor = session
        case .attach: pickFiles(session)
        case .paste: pasteImage(session)
        case .skills: library = .skills
        case .mcp: library = .mcp
        case .prompts: library = .prompts
        case .model: session.popover = .model
        case .permissions: session.popover = .access
        case .usage: openSettings()
        case .files:
            fileQuery = remainder ?? ""
            if remainder != nil { session.draft = "" }
            fileSearch = session
        case .diff, .status:
            inspectorSection = action == .diff ? .changes : .activity
            inspectorOpen = true
            refreshRequest += 1
        }
    }

    func selectAccess(_ mode: AccessMode, in session: ChatSession) {
        guard selected === session, !session.busy, !session.loading, !session.archiving, mode != session.access else { return }
        if mode == .fullAccess {
            guard connected, features.fullAccess else {
                session.error = "当前 Codex 策略没有允许完全访问。"
                return
            }
            fullAccessRequest = session
        } else {
            let revoke = session.access == .fullAccess
            session.access = mode
            rememberAccess(session)
            if revoke, session.resumed, let id = session.threadID {
                session.loading = true
                Task {
                    defer { session.loading = false }
                    do { try await client.setAccess(thread: id, access: mode) }
                    catch {
                        session.resumed = false
                        session.error = "未确认收回完全访问，下次发送前会重新检查权限。\(error.localizedDescription)"
                    }
                }
            }
        }
    }

    func confirmFullAccess(_ session: ChatSession) {
        guard selected === session, connected, features.fullAccess,
              !session.busy, !session.loading, !session.archiving, !closing else { return }
        session.access = .fullAccess
        rememberAccess(session)
    }

    func implementPlan(in session: ChatSession, turn: String) {
        guard selected === session, !session.busy, !session.loading,
           session.transcript.items.last(where: { $0.kind == .plan || $0.kind == .user })?.turnID == turn else { return }
        session.mode = .standard
        let instruction = "请按刚才制定的计划实施，完成后运行相关测试并总结改动。"
        if !session.draft.hasPrefix(instruction) {
            session.draft = instruction + (session.draft.isEmpty ? "" : "\n" + session.draft)
        }
        focusRequest += 1
    }
}
