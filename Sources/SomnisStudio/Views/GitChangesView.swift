import SwiftUI
import StudioCore

struct GitChangesView: View {
    @Environment(StudioStore.self) private var studio
    let session: ChatSession
    @State private var status: GitStatus?
    @State private var error: String?
    @State private var showTurn = false
    @State private var loading = false
    @State private var expanded = Set<String>()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if let branch = status?.branch {
                    Label(branch, systemImage: "arrow.triangle.branch")
                        .lineLimit(1).truncationMode(.middle).font(.callout.weight(.medium))
                } else { Text("Git Diff").font(.headline) }
                Spacer()
                if loading { ProgressView().controlSize(.mini) }
                if !session.transcript.diff.isEmpty {
                    Picker("来源", selection: $showTurn) {
                        Text("工作区").tag(false)
                        Text("本轮").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
            }.padding(.horizontal, 13).padding(.vertical, 10)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if showTurn && !session.transcript.diff.isEmpty {
                        PatchView(diff: session.transcript.diff)
                    } else if let error {
                        Text(error).font(.callout).foregroundStyle(.secondary)
                    } else if let status {
                        if status.files.isEmpty {
                            Label("工作区干净", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                        }
                        let working = status.files.filter(\.unstaged)
                        let staged = status.files.filter(\.staged)
                        if !working.isEmpty { section("未暂存", changes: working, staged: false) }
                        if !staged.isEmpty { section("已暂存", changes: staged, staged: true) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
        }.task(id: studio.refreshRequest) {
            loading = true
            defer { loading = false }
            do {
                let latest = try await GitService(root: session.root).status()
                try Task.checkCancellation()
                status = latest
                error = nil
                if expanded.isEmpty && latest.files.count <= 3 {
                    for file in latest.files where !file.privateFile {
                        if file.staged { expanded.insert("s" + file.path) }
                        if file.unstaged { expanded.insert("w" + file.path) }
                    }
                }
            } catch is CancellationError {} catch { self.error = error.localizedDescription; status = nil }
        }
    }

    @ViewBuilder private func section(_ title: String, changes: [GitChange], staged: Bool) -> some View {
        Text("\(title)  \(changes.count)").font(.caption.weight(.medium)).foregroundStyle(.secondary)
        ForEach(changes) { change in
            let key = (staged ? "s" : "w") + change.path
            DisclosureGroup(isExpanded: Binding(get: { expanded.contains(key) }, set: { value in
                if value { expanded.insert(key) } else { expanded.remove(key) }
            })) {
                if expanded.contains(key) {
                    GitFileDiff(root: session.root, file: change, staged: staged, refresh: studio.refreshRequest)
                        .padding(.top, 7)
                }
            } label: {
                HStack {
                    Text(change.path).lineLimit(1).truncationMode(.middle).font(.callout.weight(.medium)).help(change.path)
                    Spacer()
                    if change.privateFile { Image(systemName: "lock") }
                    Text(String(staged ? change.index : change.working)).font(.caption.monospaced().bold())
                        .foregroundStyle(change.untracked ? .secondary : .primary)
                }
            }
        }
    }
}

private struct GitFileDiff: View {
    let root: URL
    let file: GitChange
    let staged: Bool
    let refresh: Int
    @State private var diff: String?
    @State private var error: String?
    var body: some View {
        Group {
            if let error { Text(error).font(.callout).foregroundStyle(.secondary) }
            else if let diff {
                if diff.isEmpty { Text("没有可显示的文本差异").foregroundStyle(.secondary) }
                else { PatchView(diff: diff, fileAlreadyNamed: true) }
            } else { ProgressView().controlSize(.small) }
        }.task(id: refresh) {
            do {
                let value = try await GitService(root: root).diff(file, staged: staged)
                try Task.checkCancellation()
                error = nil
                diff = value
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}

struct PatchView: View {
    let diff: String
    var fileAlreadyNamed = false
    var body: some View {
        let parsed = UnifiedDiff(diff, fileAlreadyNamed: fileAlreadyNamed)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 9) {
                if parsed.binary { Text("二进制文件").foregroundStyle(.secondary) }
                if !parsed.binary || parsed.additions + parsed.deletions > 0 {
                    Text("+\(parsed.additions)").foregroundStyle(Color(nsColor: .systemGreen))
                    Text("−\(parsed.deletions)").foregroundStyle(Color(nsColor: .systemRed))
                }
                Spacer()
                CopyButton(text: diff, title: "复制完整差异")
            }.font(.caption.monospaced().weight(.medium))
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(parsed.lines.indices, id: \.self) { i in
                    let line = parsed.lines[i]
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if let number = line.number {
                            Text(String(number)).font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 17, alignment: .trailing)
                                .accessibilityHidden(true)
                        }
                        Text(verbatim: line.text)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(line.kind == .hunk ? Color.accentColor : line.kind == .header ? .secondary : .primary)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2).padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(line.kind == .added ? Color.green.opacity(0.15) : line.kind == .removed ? Color.red.opacity(0.13) : .clear)
                }
            }.padding(.vertical, 5).background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}
