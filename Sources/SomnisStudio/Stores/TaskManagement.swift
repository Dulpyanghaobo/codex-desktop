import AppKit
import UserNotifications
import StudioCore

extension StudioStore {
    func overlapsRunningTask(_ session: ChatSession) -> Bool {
        running.contains { $0 !== session && GitService.overlap($0.root, session.root) }
    }

    func canIsolate(_ session: ChatSession) -> Bool {
        FileManager.default.fileExists(atPath: session.root.appendingPathComponent(".git").path)
    }

    var worktreeBase: URL { dataDirectory.appendingPathComponent("Worktrees", isDirectory: true) }

    func isolate(_ source: ChatSession) async {
        guard !changingRepository else { return }
        changingRepository = true
        defer { changingRepository = false }
        do {
            let git = GitService(root: source.root)
            let branch = "studio/" + UUID().uuidString.prefix(8).lowercased()
            let tree = try await git.createWorktree(branch: branch, under: worktreeBase)
            addProject(tree)
            if let target = selected, target.root == tree {
                target.draft = source.draft
                target.modelID = source.modelID
                target.effort = source.effort
                target.access = source.access.restored
                target.mode = source.mode
                banner = "独立分支 \(branch) 已就绪。请核对从 HEAD 创建的工作目录和任务文字。"
            }
        } catch { banner = error.localizedDescription }
    }

    func refreshBadge() {
        let number = sessions.filter { $0.unread || !$0.approvals.isEmpty }.count
        NSApp?.dockTile.badgeLabel = number == 0 ? nil : String(number)
    }

    func enableNotifications(_ enable: Bool) async {
        if !enable { notificationsEnabled = false; return }
        do {
            let center = UNUserNotificationCenter.current()
            let allowed = try await center.requestAuthorization(options: [.alert, .sound])
            notificationsEnabled = allowed
            if !allowed { banner = "系统未授予通知权限，仍可在侧栏查看任务状态。" }
        } catch { banner = error.localizedDescription }
    }

    func notifyCompletion(_ session: ChatSession) {
        refreshBadge()
        guard notificationsEnabled, !closing, let thread = session.threadID, session.lastResult != "已停止" else { return }
        let content = UNMutableNotificationContent()
        content.title = "SOMNIS Studio"
        content.body = session.root.lastPathComponent + " · 任务" + session.lastResult
        content.sound = .default
        content.userInfo = ["thread": thread]
        let request = UNNotificationRequest(identifier: thread, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            if let error {
                Task { @MainActor in self?.banner = "无法发送通知。\(error.localizedDescription)" }
            }
        }
    }

    func changeGoal(_ session: ChatSession, status: String, objective: String? = nil, budget: Int? = nil) async {
        guard connected, !closing, session.supportsGoals || features.goals,
              !session.loading, !session.archiving, session.loaded else { return }
        let activating = status == "active"
        if activating && (session.busy || changingRepository || overlapsRunningTask(session)) {
            session.error = "有任务正在使用该目录，请先停止该任务或使用独立 Worktree。"
            return
        }
        session.loading = true
        session.error = nil
        if activating {
            session.starting = true
            session.activeSince = Date()
            session.runningMode = .standard
        }
        defer {
            session.loading = false
            if activating { session.starting = false }
            if !session.busy { session.activeSince = nil }
        }
        do {
            let isNew = session.threadID == nil
            if activating {
                guard auth?.needsLogin != true, let model = model(for: session) else {
                    throw StudioError("请先确认登录并选择可用模型。")
                }
                let id = try await ensureThread(session, title: objective ?? "会话目标", model: model)
                guard !session.stopRequested && !closing else { session.stopRequested = false; return }
                try await client.configureGoal(thread: id, model: model, effort: session.effort, access: session.access)
                guard !session.stopRequested && !closing else { session.stopRequested = false; return }
            }
            guard let id = session.threadID else { throw StudioError("找不到目标所在会话。") }
            if status == "clear" {
                try await client.clearGoal(thread: id)
                session.goal = nil
                return
            }
            session.goal = try await client.setGoal(thread: id, objective: objective, status: status, budget: budget)
            session.supportsGoals = true
            if let objective {
                session.mode = .standard
                if session.draft.trimmingCharacters(in: .whitespacesAndNewlines) == objective { session.draft = "" }
                session.goalDraft = ""
                session.goalBudget = ""
                if isNew {
                    let title = session.title
                    Task { await rename(session, to: title) }
                }
            }
            if activating && session.stopRequested { await interrupt(session) }
        } catch {
            session.error = error.localizedDescription
            if activating && session.stopRequested { await interrupt(session) }
        }
    }
}
