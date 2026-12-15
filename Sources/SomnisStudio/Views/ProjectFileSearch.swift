import SwiftUI
import StudioCore

struct ProjectFileSearch: View {
    @Environment(StudioStore.self) private var studio
    @Environment(\.dismiss) private var dismiss
    let session: ChatSession
    @State private var token = UUID().uuidString
    @State private var loading = false
    @State private var matches = [ProjectEntry]()
    @State private var error: String?
    @State private var choice: String?
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var studio = studio
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("在 \(session.root.lastPathComponent) 中搜索文件", text: $studio.fileQuery)
                    .textFieldStyle(.plain).font(.title3).focused($focused)
                    .onKeyPress(.upArrow) { step(-1); return .handled }
                    .onKeyPress(.downArrow) { step(1); return .handled }
                    .onSubmit { if let choice { attach(choice) } }
                if loading { ProgressView().controlSize(.small) }
                IconAction(icon: "xmark", title: "取消") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(17)
            Divider()
            if let error {
                ContentUnavailableView(error, systemImage: "exclamationmark.triangle")
            } else if matches.isEmpty {
                ContentUnavailableView(loading ? "正在查找…" : studio.fileQuery.isEmpty ? "输入文件名搜索子目录" : "没有匹配的文件",
                                       systemImage: "doc.text.magnifyingglass")
            } else {
                ScrollViewReader { reader in
                    List(matches, selection: $choice) { entry in
                        Button { attach(entry.id) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: entry.kind == .image ? "photo" : "doc")
                                Text(entry.name).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                                let relative = entry.url.deletingLastPathComponent().path.dropFirst(session.root.path.count + 1)
                                if !relative.isEmpty {
                                    Text(String(relative)).lineLimit(1).truncationMode(.middle)
                                        .foregroundStyle(.secondary).font(.callout)
                                }
                                Spacer()
                                if session.attachments.contains(entry.url) {
                                    Image(systemName: "checkmark").foregroundStyle(.secondary)
                                } else if choice == entry.id {
                                    Image(systemName: "return").foregroundStyle(.secondary)
                                }
                            }.contentShape(Rectangle()).padding(.vertical, 5)
                        }.buttonStyle(.plain).id(entry.id)
                    }.listStyle(.inset)
                        .onChange(of: choice) { _, value in if let value { reader.scrollTo(value) } }
                }
            }
            Divider()
            HStack {
                Text(studio.fileQuery.isEmpty ? "显示项目根目录文件" : "\(matches.count) 个搜索结果")
                Spacer()
                Text("↑↓ 选择     ↩︎ 添加到输入框")
            }.font(.callout).foregroundStyle(.secondary).padding(14)
        }
        .frame(width: 520, height: 384)
        .onAppear { focused = true }
        .task(id: studio.fileQuery) { await search(studio.fileQuery) }
    }

    private func search(_ query: String) async {
        loading = true
        error = nil
        matches = []
        defer { if !Task.isCancelled { loading = false } }
        do {
            if !query.isEmpty { try await Task.sleep(for: .milliseconds(130)) }
            let entries = try await studio.client.findFiles(query, in: session.root, token: token)
            try Task.checkCancellation()
            matches = entries
            choice = entries.first?.id
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func step(_ delta: Int) {
        guard !matches.isEmpty else { return }
        let current = matches.firstIndex(where: { $0.id == choice }) ?? 0
        choice = matches[(current + delta + matches.count) % matches.count].id
    }

    private func attach(_ id: String) {
        guard !loading, let entry = matches.first(where: { $0.id == id }) else { return }
        studio.attach([entry.url], to: session)
        dismiss()
    }
}
