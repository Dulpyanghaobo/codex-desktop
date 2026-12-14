import SwiftUI
import StudioCore

struct MessageView: View {
    let item: TranscriptItem
    var body: some View {
        switch item.kind {
        case .user: UserText(text: item.text)
        case .assistant, .plan:
            if !item.text.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    MarkdownView(text: item.text)
                    if !item.running && !item.isCommentary {
                        CopyButton(text: item.text, title: "复制回复")
                    }
                }
                .contextMenu { Button("复制回复") { copyString(item.text) } }
            }
        case .notice:
            Label(item.text, systemImage: item.status == "failed" ? "exclamationmark.triangle" :
                    item.status == "rerouted" ? "arrow.triangle.swap" : "stop.circle")
                .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
        default: ToolRow(item: item)
        }
    }
}

struct UserText: View {
    let text: String
    var body: some View {
        HStack {
            Spacer(minLength: 36)
            Text(verbatim: text).textSelection(.enabled).font(.system(size: 14)).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 15).padding(.vertical, 11)
                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
                .contextMenu { Button("复制") { copyString(text) } }
        }
    }
}

struct ToolRow: View {
    @Environment(StudioStore.self) private var studio
    let item: TranscriptItem
    @State private var expanded = false
    private var icon: String { item.kind == .command ? "terminal" : item.kind == .patch ? "doc.badge.plus" : "wrench.and.screwdriver" }
    private var label: String {
        if let summary = item.summary { return summary }
        if item.kind == .patch { return item.text.isEmpty ? "修改文件" : "修改  " + item.text }
        if item.kind == .command {
            for prefix in ["/bin/zsh -lc '", "/bin/zsh -c '", "/bin/bash -lc '", "/bin/sh -c '"]
            where item.text.hasPrefix(prefix) && item.text.hasSuffix("'") {
                return String(item.text.dropFirst(prefix.count).dropLast())
            }
            if item.text.isEmpty { return "终端" }
        }
        return item.text.isEmpty ? "工具调用" : item.text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: icon).frame(width: 16)
                    Text(verbatim: label)
                        .font(item.kind == .command && item.summary == nil ? .callout.monospaced() : .callout)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 2)
                    if item.running { ProgressView().controlSize(.mini) }
                    else if item.failed { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange) }
                    else { Image(systemName: "checkmark").font(.caption) }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2)
                }
                .padding(.vertical, 8).padding(.horizontal, 10)
                .background(.primary.opacity(0.036), in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .accessibilityValue(expanded ? "已展开" : "已折叠")
            if expanded {
                if item.kind != .patch {
                    Text(verbatim: item.text).font(.callout.monospaced()).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 6)
                }
                if !item.detail.isEmpty {
                    CodeBlock(language: item.kind == .patch ? "diff" : "输出", content: item.detail)
                }
                if item.kind == .patch {
                    ForEach(item.paths, id: \.self) { path in
                        Button {
                            guard let root = studio.selected?.root else { return }
                            studio.preview(path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path))
                        } label: {
                            Label("预览 " + URL(fileURLWithPath: path).lastPathComponent, systemImage: "doc.text.magnifyingglass")
                        }.buttonStyle(.link).font(.callout)
                    }
                }
                HStack(spacing: 10) {
                    Text(["inProgress": "运行中", "completed": "已完成", "failed": "失败", "declined": "已拒绝",
                          "interrupted": "已停止", "cancelled": "已取消", "disconnected": "已断开"][item.status] ?? item.status)
                    if let code = item.exitCode { Text("退出码 \(code)") }
                    if let ms = item.duration { Text("\(ms) ms") }
                    if item.kind == .command {
                        Spacer()
                        CopyButton(text: item.text, title: "复制原始命令")
                    }
                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6)
            }
        }
    }
}

struct MarkdownView: View {
    @Environment(StudioStore.self) private var studio
    let text: String
    var body: some View {
        let blocks = MarkdownBlock.parse(text)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks.indices, id: \.self) { i in
                switch blocks[i] {
                case .code(let language, let code): CodeBlock(language: language, content: code)
                case .paragraph(let value, let level):
                    Text((try? AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                         ?? AttributedString(value))
                        .textSelection(.enabled)
                        .font(level == 0 ? .system(size: 14) : level == 1 ? .title2.bold() : .title3.bold())
                        .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            if ["https", "http"].contains(url.scheme?.lowercased() ?? "") { return .systemAction }
            studio.preview(url)
            return .handled
        })
    }
}

struct CodeBlock: View {
    let language: String
    let content: String
    @State private var wrapOverride: Bool?
    private var wraps: Bool {
        wrapOverride ?? ["markdown", "md", "text", "plain", "plaintext"].contains(language.lowercased())
    }
    private var source: some View {
        Text(verbatim: content).font(.system(size: 12, design: .monospaced))
            .lineSpacing(3).textSelection(.enabled)
            .fixedSize(horizontal: !wraps, vertical: true).padding(12)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if language == "diff" {
                PatchView(diff: content).padding(8)
            } else {
                HStack {
                    Text(language.isEmpty ? "代码" : language).lineLimit(1)
                    Spacer()
                    IconAction(icon: wraps ? "arrow.left.and.right" : "arrow.turn.down.left",
                               title: wraps ? "保留原始行宽" : "自动换行", size: 19) { wrapOverride = !wraps }
                    CopyButton(text: content, title: "复制代码")
                }.font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 12).frame(height: 30)
                Divider()
                if wraps { source }
                else { ScrollView(.horizontal) { source } }
            }
        }.background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
    }
}

@MainActor func copyString(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

struct CopyButton: View {
    let text: String
    let title: String
    @State private var copied = false
    var body: some View {
        IconAction(icon: copied ? "checkmark" : "doc.on.doc", title: copied ? "已复制" : title, size: 19) {
            copyString(text)
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.3)); copied = false }
        }.font(.caption).foregroundStyle(.secondary)
    }
}
