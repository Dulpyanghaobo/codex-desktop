import SwiftUI
import StudioCore

struct StudioWindow: View {
    @Environment(StudioStore.self) private var studio
    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var compact = false
    @State private var collapsedForInspector = false

    var body: some View {
        @Bindable var studio = studio
        Group {
            if studio.settingsOpen { SettingsView() }
            else { workspace }
        }
        .sheet(item: $studio.goalEditor) { session in
            GoalEditor(session: session)
        }
        .sheet(item: $studio.fileSearch) { session in
            ProjectFileSearch(session: session)
        }
        .alert("开启 YOLO 完全访问？", isPresented: Binding(get: { studio.fullAccessRequest != nil },
                set: { if !$0 { studio.fullAccessRequest = nil } }), presenting: studio.fullAccessRequest) { session in
            Button("取消", role: .cancel) {}
            Button("仅在此会话开启", role: .destructive) { studio.confirmFullAccess(session) }
        } message: { session in
            Text("仅对「\(session.displayTitle)」生效。Codex 将绕过命令审批与沙箱，可以直接联网、读取或删除项目以外的文件。只在信任此任务和项目内容时开启。\n\n新任务不会继承此权限，重新连接或重启后恢复只读。")
        }
        .sheet(isPresented: $studio.gitOpen) {
            if let session = studio.selected { RepositoryView(session: session) }
        }
        .sheet(item: $studio.library) { tab in
            if let session = studio.selected { LibraryView(session: session, initial: tab) }
        }
        .alert("此项目已有运行中的任务", isPresented: Binding(get: { studio.conflict != nil },
                set: { if !$0 { studio.conflict = nil } }), presenting: studio.conflict) { pending in
            Button("保留草稿并等待", role: .cancel) {}
            if studio.canIsolate(pending) {
                Button("创建独立 Worktree") { Task { await studio.isolate(pending) } }
            }
        } message: { pending in
            if studio.canIsolate(pending) {
                Text("为避免并行写入同一目录，可从当前 HEAD 新建分支和独立目录。只复制任务文字，未提交更改、附件和历史留在原项目。核对后再发送。")
            } else {
                Text("两个任务的工作目录重叠。请等待上一轮结束或切换到其他目录。草稿已保留。")
            }
        }
    }

    private var workspace: some View {
        @Bindable var studio = studio
        return NavigationSplitView(columnVisibility: $columns) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 205, ideal: 255, max: 390)
                .navigationTitle("SOMNIS Studio")
        } detail: {
            VStack(spacing: 0) {
                if case .failed(let message) = studio.state {
                    ProblemBanner(message: message, action: "重新连接") { Task { await studio.connect() } }
                }
                if let message = studio.banner {
                    ProblemBanner(message: message, action: "关闭") { studio.banner = nil }
                }
                if let session = studio.selected {
                    ConversationView(session: session)
                        .id(session.id)
                        .frame(minWidth: 420)
                        .inspector(isPresented: $studio.inspectorOpen) {
                            InspectorView(session: session)
                                .inspectorColumnWidth(min: 265, ideal: 350, max: 680)
                        }
                } else { WelcomeView() }
            }
            .frame(minWidth: 430, maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            .navigationTitle(studio.selected?.displayTitle ?? "SOMNIS Studio")
            .navigationSubtitle(studio.project?.name ?? "")
            .toolbar {
                if studio.selected != nil {
                    ToolbarItemGroup(placement: .primaryAction) {
                        if let session = studio.selected, studio.canIsolate(session) {
                            Button { studio.gitOpen = true } label: {
                                Label("分支与 Worktree", systemImage: "arrow.triangle.branch")
                            }.help("分支与 Worktree  ⌥⌘B")
                        }
                        if let session = studio.selected, studio.features.goals || session.supportsGoals {
                            GoalButton(session: session)
                        }
                        Button { studio.newTask() } label: { Label("新建任务", systemImage: "square.and.pencil") }
                            .help("新建任务  ⌘N")
                        Button { studio.inspectorOpen.toggle() } label: {
                            Label("开发详情", systemImage: "sidebar.right")
                        }.help("显示或隐藏开发详情  ⌥⌘I")
                    }
                }
            }
        }
        .background(GeometryReader { proxy in
            Color.clear.onChange(of: proxy.size.width, initial: true) { _, width in
                compact = width < 1030
                adjustColumns()
            }
        })
        .onChange(of: studio.inspectorOpen) { _, _ in adjustColumns() }
        .onChange(of: studio.searchRequest) { _, _ in columns = .all }
        .onChange(of: columns) { _, value in
            if compact && studio.inspectorOpen && value == .all {
                collapsedForInspector = false
                studio.inspectorOpen = false
            }
        }
    }

    private func adjustColumns() {
        if compact && studio.inspectorOpen && studio.selected != nil {
            if columns != .detailOnly { collapsedForInspector = true; columns = .detailOnly }
        } else if collapsedForInspector {
            columns = .all
            collapsedForInspector = false
        }
    }
}

struct WelcomeView: View {
    @Environment(StudioStore.self) private var studio
    @State private var targeted = false
    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().frame(width: 92, height: 92).accessibilityHidden(true)
            Text("SOMNIS Studio").font(.system(size: 29, weight: .semibold)).tracking(-0.8)
                .padding(.top, 14)
            Text("选择一个本地项目，与 Codex 一起开发。")
                .font(.title3).foregroundStyle(.secondary).padding(.top, 10)
            Button(action: studio.pickProject) {
                Label("打开项目文件夹", systemImage: "folder").padding(.horizontal, 9)
            }
            .controlSize(.large).buttonStyle(.borderedProminent).padding(.top, 28)
            Text("也可以将文件夹拖到这里或应用图标上").font(.callout).foregroundStyle(.secondary).padding(.top, 14)
            Spacer()
            Spacer().frame(height: 64)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .overlay { if targeted { RoundedRectangle(cornerRadius: 14).stroke(.tint, lineWidth: 2).padding(12) } }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, url.isFileURL else { return false }
            studio.addProject(url)
            return true
        } isTargeted: { targeted = $0 }
    }
}

struct ProblemBanner: View {
    let message: String
    let action: String
    let perform: () -> Void
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).textSelection(.enabled).lineLimit(4).frame(maxWidth: .infinity, alignment: .leading)
            Button(action, action: perform).buttonStyle(.link)
        }
        .font(.callout).padding(.horizontal, 16).padding(.vertical, 10).background(.orange.opacity(0.09))
    }
}

struct IconAction: View {
    let icon: String
    let title: String
    var size: CGFloat = 24
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .frame(width: size, height: size).contentShape(Rectangle())
                .background(.primary.opacity(hover ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
        .onHover { hover = $0 }
    }
}
