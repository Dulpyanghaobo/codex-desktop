import AppKit
import Observation
import StudioCore

@MainActor @Observable final class StudioStore {
    let client = CodexClient()
    let usage = AccountStore()
    let dataDirectory: URL
    let preferences: UserDefaults
    var projects: [ProjectSpace] = []
    var prompts: [SavedPrompt] = []
    var selected: ChatSession?
    var models: [CodexModel] = []
    var features = ServerFeatures()
    var capabilitiesLoaded = false
    var refreshingModels = false
    var modelError: String?
    var lastModelRefresh: Date?
    var accountWarning: String?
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
    var settingsPage = SettingsPage.usage
    var library: LibraryTab?
    var goalEditor: ChatSession?
    var fileSearch: ChatSession?
    var fileQuery = ""
    var fullAccessRequest: ChatSession?
    var searchRequest = 0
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
    @ObservationIgnored var generation = 0
    @ObservationIgnored var sessionsByThread: [String: ChatSession] = [:]

    var project: ProjectSpace? { projects.first { $0.root == selected?.root } }
    var sessions: [ChatSession] { projects.flatMap(\.sessions) }
    var running: [ChatSession] { sessions.filter(\.busy) }
    var waiting: [ChatSession] { sessions.filter { !$0.approvals.isEmpty } }
    var connected: Bool { state == .ready && !connecting }
    var canSend: Bool {
        guard let selected else { return false }
        return connected && !closing && !changingRepository && !selected.busy && !selected.loading && !selected.archiving &&
            auth?.needsLogin != true && model(for: selected) != nil && selected.loaded && !selected.preparingImage &&
            (selected.access != .fullAccess || features.fullAccess) &&
            (!selected.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                (!selected.attachments.isEmpty && selected.mode == .standard))
    }

    convenience init() {
        #if STUDIO_UI_TESTING
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("studio.somnis.mac.qa", isDirectory: true)
        #else
        let directory = URL.applicationSupportDirectory.appendingPathComponent("SOMNIS Studio", isDirectory: true)
        #endif
        self.init(directory: directory, preferences: .standard)
    }

    init(directory: URL, preferences: UserDefaults) {
        dataDirectory = directory
        self.preferences = preferences
        pinned = Set(preferences.stringArray(forKey: "pinnedSkills") ?? [])
        disabledMCP = Set(preferences.stringArray(forKey: "disabledMCP") ?? [])
        notificationsEnabled = preferences.bool(forKey: "notifications")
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
                self.generation += 1
                self.usage.clear()
                self.auth = nil
                self.fullAccessRequest = nil
                self.goalEditor = nil
                self.fileSearch = nil
                self.refreshingModels = false
                self.capabilitiesLoaded = false
                self.features = ServerFeatures()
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
        accountWarning = nil
        modelError = nil
        lastModelRefresh = nil
        models = []
        let last = preferences.bool(forKey: "startInNewTask") && selected?.threadID == nil
            ? nil : preferences.string(forKey: "selectedThread")
        let previous = selected
        do {
            try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try await client.connect(path: preferences.string(forKey: "codexPath") ?? "", workingDirectory: dataDirectory, disabledMCP: disabledMCP)
            guard !closing, client.state == .ready else { connecting = false; return }
            connecting = false
            generation += 1
            let current = generation
            Task { await refreshModels() }
            Task { await loadCapabilities(current) }
            refreshAccount()
            Task { await restoreProjects(previous: previous, last: last, current: current) }
        } catch {
            connecting = false
            if case .failed = state {} else {
                if client.state == .ready { await client.disconnect() }
                state = .failed(error.localizedDescription)
            }
        }
    }

    private func restoreProjects(previous: ChatSession?, last: String?, current: Int) async {
        let priority = project
        if let priority {
            await refresh(priority, restoring: last)
            guard generation == current else { return }
            if selected === previous, let previous, !previous.busy, previous.draft.isEmpty,
               previous.attachments.isEmpty, previous.mode == .standard, previous.access != .fullAccess,
               previous.skill == nil, previous.referenceImage == nil, goalEditor == nil {
                if let last, let match = priority.sessions.first(where: { $0.threadID == last }) {
                    select(match)
                } else if previous.threadID != nil { select(previous) }
            } else if let previous, selected === previous, !previous.loaded { select(previous) }
        }
        let others = projects.filter { $0 !== priority }
        for i in stride(from: 0, to: others.count, by: 3) {
            guard generation == current, connected else { return }
            let jobs = others[i..<min(i + 3, others.count)].map { space in Task { await refresh(space) } }
            for job in jobs { await job.value }
        }
    }

    func refreshModels(ifOlderThan age: TimeInterval = 0) async {
        guard connected, !refreshingModels, !closing else { return }
        if age > 0, let lastModelRefresh, Date().timeIntervalSince(lastModelRefresh) < age { return }
        let current = generation
        refreshingModels = true
        defer { if generation == current { refreshingModels = false } }
        do {
            let updated = try await client.models()
            guard generation == current else { return }
            guard !updated.isEmpty else { throw StudioError("Codex 没有返回可见模型，请检查登录后刷新。") }
            installCatalog(updated)
        } catch is CancellationError {
            return
        } catch {
            guard generation == current else { return }
            modelError = error.localizedDescription
        }
    }

    func installCatalog(_ updated: [CodexModel]) {
        guard !updated.isEmpty else { return }
        models = updated
        modelError = nil
        lastModelRefresh = Date()
        for session in sessions where !session.busy {
            if session.threadID == nil && !session.pickedModel && session.draft.isEmpty &&
                session.attachments.isEmpty && session.referenceImage == nil && session.tierForTurn == nil {
                session.modelID = ""
                session.effort = ""
            }
            normalizeModel(session)
        }
    }

    func loadCapabilities(_ current: Int) async {
        let discovered = await client.features()
        guard generation == current else { return }
        features = discovered
        capabilitiesLoaded = true
    }

    func refreshAccount() {
        guard connected, !closing else { return }
        let version = usage.version
        Task { await readAccount(version) }
        refreshUsage(activity: settingsOpen && settingsPage == .usage)
    }

    private func readAccount(_ version: Int) async {
        for attempt in 0..<2 {
            do {
                let result = try await client.account()
                guard usage.version == version else { return }
                auth = result
                accountWarning = nil
                if result.needsLogin {
                    usage.clear()
                    banner = "请先在终端使用 codex login 登录，再重新连接。"
                }
                return
            } catch {
                guard usage.version == version else { return }
                accountWarning = "暂时无法确认账户。请检查 Codex 登录状态后重试。"
                if attempt == 0 { try? await Task.sleep(for: .seconds(2)) }
                guard usage.version == version, connected else { return }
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
        if session.modelID != chosen.id { session.tierForTurn = nil }
        session.modelID = chosen.id
        let pref = session.effort.isEmpty ? preferences.string(forKey: "effort.\(chosen.id)") : session.effort
        session.effort = chosen.effort(pref) ?? ""
    }

    func choose(model: CodexModel, in session: ChatSession) {
        guard !session.busy, models.contains(where: { $0.id == model.id }) else { return }
        session.pickedModel = true
        if model.id != session.modelID { session.tierForTurn = nil }
        session.modelID = model.id
        session.effort = ""
        preferences.set(model.id, forKey: "model")
        normalizeModel(session)
    }

    func rememberAccess(_ session: ChatSession) {
        guard let id = session.threadID else { return }
        preferences.set(session.access.restored.rawValue, forKey: "access.\(id)")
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
        for session in space.sessions {
            if let thread = session.threadID { sessionsByThread[thread] = nil }
        }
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
        settingsOpen = false
        guard let p = space ?? project ?? projects.first else { pickProject(); return }
        let s = p.sessions.first(where: { $0.threadID == nil && !$0.starting && $0.draft.isEmpty && $0.attachments.isEmpty &&
            $0.skill == nil && $0.referenceImage == nil && $0.goalDraft.isEmpty && $0.access != .fullAccess &&
            $0.tierForTurn == nil && $0.mode == .standard })
            ?? ChatSession(root: p.root)
        if !p.sessions.contains(where: { $0 === s }) { p.sessions.insert(s, at: 0) }
        select(s)
        focusRequest += 1
    }

    func select(_ session: ChatSession) {
        if selected !== session { selected?.popover = nil }
        selected = session
        project?.expanded = true
        session.unread = false
        refreshBadge()
        if !session.busy { normalizeModel(session) }
        preferences.set(session.root.path, forKey: "selectedProject")
        preferences.set(session.threadID, forKey: "selectedThread")
        if !session.loaded && connected { Task { await loadHistory(session) } }
        refreshRequest += 1
    }

    func refresh(_ space: ProjectSpace, more: Bool = false, restoring last: String? = nil) async {
        guard connected, !space.refreshing else { return }
        let current = generation
        space.refreshing = true
        defer { space.refreshing = false }
        do {
            guard try ProjectScope.directory(space.root).path == space.id else { throw StudioError("项目路径已改变，请重新添加。") }
            let page = try await client.threads(in: space.root, cursor: more ? space.nextCursor : nil)
            guard generation == current else { return }
            space.error = nil
            space.nextCursor = page.next
            var summaries = page.data
            if let last, !summaries.contains(where: { $0.id == last }), page.next != nil,
               let saved = try? await client.threads(in: space.root, only: last).data.first(where: { $0.id == last }) {
                summaries.append(saved)
            }
            guard generation == current, projects.contains(where: { $0 === space }) else { return }
            for summary in summaries {
                if let existing = sessionsByThread[summary.id] {
                    if !existing.busy && !existing.loaded { existing.title = summary.title; existing.updated = summary.updated }
                } else {
                    let session = ChatSession(root: space.root, summary: summary)
                    if let mode = preferences.string(forKey: "access.\(summary.id)").flatMap(AccessMode.init) {
                        session.access = mode.restored
                    }
                    normalizeModel(session)
                    sessionsByThread[summary.id] = session
                    space.sessions.append(session)
                }
            }
            space.sessions.sort { $0.updated > $1.updated }
        } catch { if current == generation { space.error = error.localizedDescription } }
    }

    func loadHistory(_ session: ChatSession, older: Bool = false) async {
        guard !session.loading, !session.active, let thread = session.threadID else { return }
        session.loading = true
        let current = generation
        defer { session.loading = false }
        do {
            let page = try await client.history(thread: thread, cursor: older ? session.nextCursor : nil)
            let initial = older ? session.transcript : Transcript()
            let transcript = await Task.detached(priority: .userInitiated) {
                var result = initial
                result.prepend(page.turns)
                return result
            }.value
            guard generation == current, !session.active, session.threadID == thread else { return }
            if !older {
                switch page.turns.last?["status"].string {
                case "completed": session.lastResult = "已完成"
                case "interrupted": session.lastResult = "已停止"
                case "failed": session.lastResult = "失败"
                default: session.lastResult = ""
                }
            }
            session.transcript = transcript
            session.nextCursor = page.next
            session.loaded = true
            session.error = nil
            if !older { await loadGoal(session) }
        } catch { if current == generation { session.error = error.localizedDescription } }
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
