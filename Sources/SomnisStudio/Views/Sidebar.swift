import SwiftUI
import StudioCore

struct Sidebar: View {
    @Environment(StudioStore.self) private var studio
    @State private var search = ""
    @FocusState private var searching: Bool
    @State private var pendingRemoval: ProjectSpace?
    @State private var pendingRename: ChatSession?
    @State private var pendingArchive: ChatSession?
    @State private var name = ""

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                SideAction("新建任务", icon: "square.and.pencil", key: "⌘N") { studio.newTask() }
                SideAction("添加项目", icon: "folder.badge.plus", key: "⌘O") { studio.pickProject() }
                if studio.projects.count > 0 {
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("筛选会话", text: $search).textFieldStyle(.plain)
                            .focused($searching).help("搜索会话  ⇧⌘F")
                            .onChange(of: studio.searchRequest) { _, _ in searching = true }
                            .onExitCommand { search = ""; studio.focusRequest += 1 }
                        if !search.isEmpty { IconAction(icon: "xmark.circle.fill", title: "清除筛选", size: 16) { search = "" } }
                    }
                    .font(.callout).padding(.horizontal, 10).frame(height: 29)
                    .background(.primary.opacity(0.048), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.top, 6)
                }
            }.padding(.horizontal, 12).padding(.top, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    if !studio.waiting.isEmpty {
                        Button {
                            if let first = studio.waiting.first { studio.select(first) }
                        } label: {
                            Label("\(studio.waiting.count) 个会话等待确认", systemImage: "hand.raised.fill")
                                .font(.callout.weight(.medium)).padding(8)
                        }.buttonStyle(.plain).foregroundStyle(.orange)
                    }
                    Text("项目").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 9).padding(.bottom, 3)
                    ForEach(studio.projects) { space in section(space) }
                    if studio.projects.isEmpty {
                        Text("添加文件夹后，可在这里查看项目和历史会话。")
                            .font(.callout).foregroundStyle(.secondary).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 9)
                    }
                }.padding(.horizontal, 11).padding(.vertical, 20)
            }
            Divider().padding(.horizontal, 15)
            QuotaShortcut()
                .padding(.horizontal, 10).padding(.top, 6)
            HStack(spacing: 9) {
                connection
                Spacer(minLength: 6)
                IconAction(icon: "gearshape", title: "设置  ⌘,", size: 28) { studio.openSettings(studio.settingsPage) }
            }
            .padding(.horizontal, 17).padding(.bottom, 9)
        }
        .alert("从侧栏移除项目？", isPresented: Binding(get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }), presenting: pendingRemoval) { space in
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) { studio.remove(space) }
        } message: { space in Text("保留 \(space.name) 的本地文件和 Codex 历史。未发送的草稿将丢失。") }
        .alert("归档会话？", isPresented: Binding(get: { pendingArchive != nil },
                set: { if !$0 { pendingArchive = nil } }), presenting: pendingArchive) { session in
            Button("取消", role: .cancel) {}
            Button("归档") { Task { await studio.archive(session) } }
        } message: { session in Text("「\(session.displayTitle)」会从 Codex 的会话列表移入归档，可在设置中恢复。") }
        .alert("重命名会话", isPresented: Binding(get: { pendingRename != nil },
                set: { if !$0 { pendingRename = nil } }), presenting: pendingRename) { session in
            TextField("会话名称", text: $name)
            Button("取消", role: .cancel) {}
            Button("保存") { Task { await studio.rename(session, to: name) } }.disabled(name.isEmpty)
        }
    }

    @ViewBuilder private var connection: some View {
        if studio.connecting {
            ProgressView().controlSize(.mini)
            Text("正在连接…").font(.callout).foregroundStyle(.secondary)
        } else if studio.connected {
            Circle().fill(studio.auth?.needsLogin == false ? Color.green : .orange).frame(width: 7, height: 7)
            Text(studio.auth?.needsLogin == true ? "等待登录" :
                    studio.running.isEmpty ? "Codex 已连接" : "\(studio.running.count) 个任务运行中")
                .font(.callout).foregroundStyle(.secondary)
        } else {
            Button("重新连接", systemImage: "arrow.clockwise") { Task { await studio.connect() } }
                .buttonStyle(.plain)
        }
    }

    @ViewBuilder private func section(_ space: ProjectSpace) -> some View {
        let sessions = space.sessions.filter {
            (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || space.name.localizedCaseInsensitiveContains(search))
                && ($0.threadID != nil || $0 === studio.selected || $0.active || !$0.draft.isEmpty || !$0.attachments.isEmpty ||
                    $0.referenceImage != nil || $0.skill != nil || !$0.goalDraft.isEmpty)
        }
        if search.isEmpty || !sessions.isEmpty {
            HStack(spacing: 5) {
                Button {
                    space.expanded.toggle()
                } label: {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(space.expanded ? 90 : 0))
                        .frame(width: 15, height: 22).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(space.expanded ? "折叠" : "展开")
                Button { studio.newTask(in: space) } label: {
                    Label(space.name, systemImage: "folder").font(.body.weight(.medium)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help(space.root.path)
                if space.refreshing { ProgressView().controlSize(.mini) }
                IconAction(icon: "plus", title: "在 \(space.name) 中新建任务", size: 22) { studio.newTask(in: space) }
            }
            .padding(.leading, 4).padding(.trailing, 3).frame(height: 28)
            .contextMenu {
                Button("新建任务") { studio.newTask(in: space) }
                Button("在 Finder 中打开") { NSWorkspace.shared.open(space.root) }
                Button("刷新历史") { Task { await studio.refresh(space) } }
                Divider()
                Button("从侧栏移除…", role: .destructive) { pendingRemoval = space }
                    .disabled(space.sessions.contains(where: \.busy))
            }
            if space.expanded || !search.isEmpty {
                ForEach(sessions) { session in
                    SidebarSession(session: session, selected: studio.selected === session) { studio.select(session) }
                        .contextMenu {
                            Button("重命名…") { name = session.title; pendingRename = session }
                                .disabled(session.threadID == nil || !studio.connected)
                            Button("重新载入历史") { Task { await studio.loadHistory(session) } }
                                .disabled(session.threadID == nil || session.busy || !studio.connected)
                            Button("归档…", systemImage: "archivebox") { pendingArchive = session }
                                .disabled(!studio.canArchive(session))
                            if session.busy { Button("停止任务") { studio.stop(session) } }
                        }
                }
                if space.nextCursor != nil {
                    Button("载入更多会话") { Task { await studio.refresh(space, more: true) } }
                        .font(.callout).buttonStyle(.link).padding(.leading, 27)
                }
                if let error = space.error {
                    Text(error).font(.caption).foregroundStyle(.secondary).padding(.leading, 25)
                }
            }
        }
    }
}

private struct SideAction: View {
    let label: String
    let icon: String
    let key: String
    let action: () -> Void
    @State private var hover = false
    init(_ label: String, icon: String, key: String, action: @escaping () -> Void) {
        self.label = label; self.icon = icon; self.key = key; self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 15)).frame(width: 18)
                Text(label).font(.body.weight(.medium))
                Spacer()
                Text(key).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9).frame(height: 33).contentShape(Rectangle())
            .background(.primary.opacity(hover ? 0.065 : 0), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
}

private struct SidebarSession: View {
    let session: ChatSession
    let selected: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Group {
                    if !session.approvals.isEmpty { Image(systemName: "hand.raised.fill").foregroundStyle(.orange) }
                    else if session.busy { ProgressView().controlSize(.mini) }
                    else if session.unread { Circle().fill(.tint).frame(width: 6, height: 6) }
                    else { Color.clear }
                }.frame(width: 13, height: 14)
                Text(session.threadID == nil && !session.draft.isEmpty ? session.draft : session.displayTitle)
                    .lineLimit(1).truncationMode(.tail)
                    .font(.body.weight(selected ? .medium : .regular))
                Spacer(minLength: 3)
                if session.threadID != nil && !session.busy {
                    Group {
                        if Calendar.current.isDateInToday(session.updated) {
                            let time = Calendar.current.dateComponents([.hour, .minute], from: session.updated)
                            Text(verbatim: String(format: "%02d:%02d", time.hour ?? 0, time.minute ?? 0))
                        } else {
                            Text(session.updated, format: .dateTime.month(.defaultDigits).day())
                        }
                    }.font(.caption2.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                }
            }
            .padding(.horizontal, 8).frame(height: 29).contentShape(Rectangle())
            .background(selected ? Color.primary.opacity(0.10) : .primary.opacity(hover ? 0.05 : 0),
                        in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).onHover { hover = $0 }.help(session.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
