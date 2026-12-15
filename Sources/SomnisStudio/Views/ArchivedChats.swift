import SwiftUI
import StudioCore

struct ArchivedChats: View {
    @Environment(StudioStore.self) private var studio
    @State private var projectID = ""
    var body: some View {
        if studio.projects.isEmpty {
            SettingsNote("先添加项目，才能查看它的归档会话。")
            Button("添加本地项目…") { studio.pickProject() }
        } else if !studio.canReadAccount {
            AccountReconnect()
        } else {
            let current = studio.projects.first { $0.id == projectID } ?? studio.project ?? studio.projects.first
            if let current {
                Picker("本地项目", selection: Binding(get: { current.id }, set: { projectID = $0 })) {
                    ForEach(studio.projects) { project in
                        Text(project.name).tag(project.id).help(project.id)
                    }
                }.frame(maxWidth: 350)
                ArchiveList(project: current).id(current.id)
            }
        }
    }
}

private struct ArchiveList: View {
    @Environment(StudioStore.self) private var studio
    let project: ProjectSpace
    @State private var rows: [ThreadSummary] = []
    @State private var next: String?
    @State private var loading = false
    @State private var message: String?
    @State private var restoring: String?

    var body: some View {
        SettingsSection("") {
            HStack {
                Text(project.id).font(.callout).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                else {
                    IconAction(icon: "arrow.clockwise", title: "刷新归档列表") { Task { await load() } }
                        .disabled(restoring != nil)
                }
            }
            if let message { SettingsNote(message) }
            if rows.isEmpty && !loading && message == nil {
                SettingsNote("这个项目还没有归档会话。在项目侧栏右键点按已结束的会话即可归档。")
            }
            ForEach(rows) { row in
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(row.title).lineLimit(2)
                        Text(row.updated.formatted()).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if restoring == row.id { ProgressView().controlSize(.small) }
                    else {
                        Button("恢复到侧栏") { Task { await restore(row) } }
                            .disabled(restoring != nil || loading)
                    }
                }
            }
            if let next {
                Button("载入更多") { Task { await load(cursor: next) } }
                    .disabled(loading || restoring != nil)
            }
        }
        .task { await load() }
    }

    private func load(cursor: String? = nil) async {
        guard !loading && restoring == nil else { return }
        loading = true
        message = nil
        defer { loading = false }
        do {
            guard try ProjectScope.directory(project.root).path == project.id else { throw StudioError("项目目录已改变。") }
            let result = try await studio.client.threads(in: project.root, cursor: cursor, archived: true)
            if cursor == nil { rows = [] }
            var seen = Set(rows.map(\.id))
            rows += result.data.filter { seen.insert($0.id).inserted }
            next = result.next
        } catch { message = "无法读取归档列表，请检查项目路径和连接后刷新。" }
    }

    private func restore(_ row: ThreadSummary) async {
        guard !loading && restoring == nil else { return }
        restoring = row.id
        defer { restoring = nil }
        do {
            try await studio.restoreArchived(row.id, in: project)
            rows.removeAll { $0.id == row.id }
            message = "已恢复到「\(project.name)」侧栏。"
        } catch { message = "无法恢复会话，请刷新列表后重试。" }
    }
}
