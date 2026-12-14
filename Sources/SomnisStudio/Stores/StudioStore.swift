import AppKit
import Observation
import StudioCore

@MainActor @Observable final class StudioStore {
    let client = CodexClient()
    let dataDirectory: URL
    let preferences: UserDefaults
    var projects: [ProjectSpace] = []
    var prompts: [SavedPrompt] = []
    var selected: ChatSession?
    var models: [CodexModel] = []
    var auth: AccountStatus?
    var state: ConnectionState = .offline
    var connecting = false
    var closing = false
    var banner: String?
    var inspectorOpen = false {
        didSet { preferences.set(inspectorOpen, forKey: "inspector") }
    }
    var inspectorSection: InspectorSection = .files {
        didSet { preferences.set(inspectorSection.rawValue, forKey: "inspectorSection") }
    }
    var focusRequest = 0
    var refreshRequest = 0
    var settingsOpen = false
    var library: LibraryTab?
    var gitOpen = false
    var pinned: Set<String> {
        didSet { preferences.set(pinned.sorted(), forKey: "pinnedSkills") }
    }
    var disabledMCP: Set<String> {
        didSet { preferences.set(disabledMCP.sorted(), forKey: "disabledMCP") }
    }
    var conflict: ChatSession?
    var changingRepository = false
    var notificationsEnabled: Bool {
        didSet { preferences.set(notificationsEnabled, forKey: "notifications") }
    }
    private var startup = false
    private var damagedIndex = false

    var project: ProjectSpace? { projects.first { $0.root == selected?.root } }
    var sessions: [ChatSession] { projects.flatMap(\.sessions) }
    var running: [ChatSession] { sessions.filter(\.busy) }
    var waiting: [ChatSession] { sessions.filter { !$0.approvals.isEmpty } }
    var connected: Bool { state == .ready && !connecting }
    var canSend: Bool {
        guard let selected else { return false }
        return connected && !closing && !changingRepository && !selected.busy && !selected.loading &&
            auth?.needsLogin == false && model(for: selected) != nil &&
            (!selected.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !selected.attachments.isEmpty)
    }

    init() {
        #if STUDIO_UI_TESTING
        dataDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("studio.somnis.mac.qa", isDirectory: true)
        #else
        dataDirectory = URL.applicationSupportDirectory.appendingPathComponent("SOMNIS Studio", isDirectory: true)
        #endif
        preferences = UserDefaults.standard
        pinned = Set(UserDefaults.standard.stringArray(forKey: "pinnedSkills") ?? [])
        disabledMCP = Set(UserDefaults.standard.stringArray(forKey: "disabledMCP") ?? [])
        notificationsEnabled = UserDefaults.standard.bool(forKey: "notifications")
        inspectorOpen = preferences.bool(forKey: "inspector")
        inspectorSection = InspectorSection(rawValue: preferences.string(forKey: "inspectorSection") ?? "") ?? .files
        do {
            let saved = try Workspace.read(at: dataDirectory)
            var paths = Set<String>()
            projects = saved.paths.filter { $0.hasPrefix("/") && paths.insert($0).inserted }.map {
                ProjectSpace(URL(fileURLWithPath: $0, isDirectory: true))
            }
            prompts = saved.prompts
        } catch {
            damagedIndex = true
            banner = "项目索引读取失败，已保留原文件。\(error.localizedDescription)"
        }
        client.onState = { [weak self] state in
            guard let self else { return }
            self.state = state
            switch state {
            case .failed, .offline:
                self.sessions.forEach { $0.resetConnection() }
                self.refreshBadge()
            default: break
            }
        }
        client.onEvent = { [weak self] in self?.receive($0) }
    }

    func start() async {
        guard !startup else { return }
        startup = true
        let path = preferences.string(forKey: "selectedProject")
        if let project = projects.first(where: { $0.id == path }) ?? projects.first {
            let pending = ChatSession(root: project.root)
            project.sessions = [pending]
            selected = pending
        }
        await connect()
    }

    func save() {
        do {
            if damagedIndex {
                let source = dataDirectory.appendingPathComponent("workspace.json")
                try FileManager.default.copyItem(at: source, to: dataDirectory.appendingPathComponent("workspace-\(UUID().uuidString).bak"))
                damagedIndex = false
            }
            try Workspace(paths: projects.map(\.id), prompts: prompts).save(at: dataDirectory)
        } catch { banner = "无法保存项目索引。\(error.localizedDescription)" }
    }

    func connect() async {
        guard !connecting && !closing && running.isEmpty else { return }
        connecting = true
        if !damagedIndex { banner = nil }
        auth = nil
        models = []
        let last = preferences.string(forKey: "selectedThread")
        let previous = selected
        do {
            try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try await client.connect(path: preferences.string(forKey: "codexPath") ?? "", workingDirectory: dataDirectory, disabledMCP: disabledMCP)
            async let status = client.account()
            async let available = client.models()
            (auth, models) = try await (status, available)
            if auth?.needsLogin == true { banner = "请先在终端使用 codex login 登录，再重新连接。" }
            else if models.isEmpty { banner = "当前账户未返回可见模型，请检查 Codex 后重新连接。" }
            connecting = false
            for session in sessions { normalizeModel(session) }
            if let project {
                await refresh(project, restoring: last)
                if selected === previous {
                    if let last, let session = project.sessions.first(where: { $0.threadID == last }) {
                        select(session)
                    } else if let previous, previous.threadID != nil { select(previous) }
                }
            }
            for other in projects where other !== project { await refresh(other) }
        } catch {
            connecting = false
            if case .failed = state {} else {
                if client.state == .ready { await client.disconnect() }
                state = .failed(error.localizedDescription)
            }
        }
    }

    func model(for session: ChatSession) -> CodexModel? {
        models.first { $0.id == session.modelID }
    }

    func normalizeModel(_ session: ChatSession) {
        let saved = preferences.string(forKey: "model")
        let chosen = model(for: session) ?? models.first(where: { $0.id == saved })
            ?? models.first(where: \.isDefault) ?? models.first
        guard let chosen else { return }
        session.modelID = chosen.id
        let pref = session.effort.isEmpty ? preferences.string(forKey: "effort.\(chosen.id)") : session.effort
        session.effort = chosen.effort(pref) ?? ""
    }

    func choose(model: CodexModel, in session: ChatSession) {
        session.modelID = model.id
        session.effort = ""
        preferences.set(model.id, forKey: "model")
        normalizeModel(session)
    }

    func rememberAccess(_ session: ChatSession) {
        guard let id = session.threadID else { return }
        preferences.set(session.access.rawValue, forKey: "access.\(id)")
    }

    func pickProject() {
        showProjectPanel(NSOpenPanel())
    }

    func showProjectPanel(_ panel: NSOpenPanel) {
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "添加项目"
        panel.message = "选择允许 SOMNIS Studio 访问的本地项目文件夹"
        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.addProject(url)
        }
        if let window = NSApp.mainWindow ?? NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }

    func addProject(_ url: URL) {
        do {
            let root = try ProjectScope.directory(url)
            let p: ProjectSpace
            if let existing = projects.first(where: { $0.id == root.path }) { p = existing }
            else {
                p = ProjectSpace(root)
                projects.insert(p, at: 0)
                save()
            }
            newTask(in: p)
            Task { await refresh(p) }
        } catch { banner = error.localizedDescription }
    }

    func remove(_ space: ProjectSpace) {
        guard !space.sessions.contains(where: \.busy) else { return }
        let current = project === space
        projects.removeAll { $0 === space }
        if current {
            selected = nil
            if let project = projects.first { newTask(in: project) }
            else {
                preferences.removeObject(forKey: "selectedProject")
                preferences.removeObject(forKey: "selectedThread")
            }
        }
        save()
    }

    func newTask(in space: ProjectSpace? = nil) {
        guard let p = space ?? project ?? projects.first else { pickProject(); return }
        let s = p.sessions.first(where: { $0.threadID == nil && !$0.starting && $0.draft.isEmpty && $0.attachments.isEmpty })
            ?? ChatSession(root: p.root)
        if !p.sessions.contains(where: { $0 === s }) { p.sessions.insert(s, at: 0) }
        select(s)
        focusRequest += 1
    }

    func select(_ session: ChatSession) {
        selected = session
        project?.expanded = true
        session.unread = false
        refreshBadge()
        normalizeModel(session)
        preferences.set(session.root.path, forKey: "selectedProject")
        preferences.set(session.threadID, forKey: "selectedThread")
        if !session.loaded && connected { Task { await loadHistory(session) } }
        refreshRequest += 1
    }

    func refresh(_ space: ProjectSpace, more: Bool = false, restoring last: String? = nil) async {
        guard connected, !space.refreshing else { return }
        space.refreshing = true
        defer { space.refreshing = false }
        do {
            guard try ProjectScope.directory(space.root).path == space.id else { throw StudioError("项目路径已改变，请重新添加。") }
            let page = try await client.threads(in: space.root, cursor: more ? space.nextCursor : nil)
            space.error = nil
            space.nextCursor = page.next
            var summaries = page.data
            if let last, !summaries.contains(where: { $0.id == last }), page.next != nil,
               let saved = try? await client.threads(in: space.root, only: last).data.first(where: { $0.id == last }) {
                summaries.append(saved)
            }
            for summary in summaries {
                if let existing = space.sessions.first(where: { $0.threadID == summary.id }) {
                    if !existing.busy && !existing.loaded { existing.title = summary.title; existing.updated = summary.updated }
                } else {
                    let session = ChatSession(root: space.root, summary: summary)
                    if let mode = preferences.string(forKey: "access.\(summary.id)").flatMap(AccessMode.init) {
                        session.access = mode
                    }
                    normalizeModel(session)
                    space.sessions.append(session)
                }
            }
            space.sessions.sort { $0.updated > $1.updated }
        } catch { space.error = error.localizedDescription }
    }

    func loadHistory(_ session: ChatSession, older: Bool = false) async {
        guard !session.loading, !session.active, let thread = session.threadID else { return }
        session.loading = true
        defer { session.loading = false }
        do {
            let page = try await client.history(thread: thread, cursor: older ? session.nextCursor : nil)
            if !older {
                session.transcript = Transcript()
                switch page.turns.last?["status"].string {
                case "completed": session.lastResult = "已完成"
                case "interrupted": session.lastResult = "已停止"
                case "failed": session.lastResult = "失败"
                default: session.lastResult = ""
                }
            }
            session.transcript.prepend(page.turns)
            session.nextCursor = page.next
            session.loaded = true
            session.error = nil
            if !older { await loadGoal(session) }
        } catch { session.error = error.localizedDescription }
    }

    func loadGoal(_ session: ChatSession) async {
        guard let thread = session.threadID else { return }
        do {
            session.goal = try await client.goal(thread: thread)
            session.supportsGoals = true
        } catch { session.supportsGoals = false }
    }

    func rename(_ session: ChatSession, to title: String) async {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let thread = session.threadID, !name.isEmpty else { return }
        do { try await client.rename(thread: thread, title: name); session.title = name }
        catch { banner = error.localizedDescription }
    }
}
