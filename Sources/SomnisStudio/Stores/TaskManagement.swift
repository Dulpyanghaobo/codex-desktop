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
                target.access = source.access
                banner = "独立分支 \(branch) 已就绪。请核对从 HEAD 创建的工作目录和任务文字。"
            }
        } catch { banner = error.localizedDescription }
    }

    func refreshBadge() {
        let number = sessions.filter { $0.unread || !$0.approvals.isEmpty }.count
        NSApp.dockTile.badgeLabel = number == 0 ? nil : String(number)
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
        guard connected, !closing, session.supportsGoals, let id = session.threadID, !session.loading else { return }
        let activating = status == "active"
        if activating && (session.busy || changingRepository || overlapsRunningTask(session)) {
            session.error = "有其他任务正在使用该目录，请先停止该任务或使用独立 Worktree。"
            return
        }
        session.loading = true
        session.error = nil
        if activating { session.starting = true }
        defer {
            session.loading = false
            if activating { session.starting = false }
        }
        do {
            if status == "clear" {
                try await client.clearGoal(thread: id)
                session.goal = nil
            } else {
                if activating {
                    guard let model = model(for: session), try ProjectScope.directory(session.root).path == session.root.path else {
                        throw StudioError("请重新检查项目路径和模型。")
                    }
                    if !session.resumed {
                        try await client.openThread(in: session.root, model: model.id, access: session.access, resume: id)
                        session.resumed = true
                    }
                    try await client.configureGoal(thread: id, model: model, effort: session.effort, access: session.access)
                    guard !session.stopRequested && !closing else { session.stopRequested = false; return }
                    rememberAccess(session)
                }
                session.goal = try await client.setGoal(thread: id, objective: objective, status: status, budget: budget)
                if activating && session.stopRequested { await interrupt(session) }
            }
        } catch {
            session.error = error.localizedDescription
            if activating && session.stopRequested { await interrupt(session) }
        }
    }
}
