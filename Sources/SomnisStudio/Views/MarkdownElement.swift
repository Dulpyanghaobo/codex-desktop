import SwiftUI
import StudioCore

/// Stable blocks stay equivalent while only the last paragraph streams.
struct MarkdownElement: View, Equatable {
    let block: MarkdownBlock

    var body: some View {
        switch block {
        case .code(let language, let code): CodeBlock(language: language, content: code)
        case .paragraph(let value, let level):
            inlineMarkdown(value)
                .textSelection(.enabled)
                .font(level == 0 ? .system(size: 14) : level == 1 ? .title2.bold() : .title3.bold())
                .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        case .table(let table):
            TableBlock(table: table)
        case .quote(let value):
            HStack(spacing: 10) {
                Capsule().fill(.secondary.opacity(0.35)).frame(width: 3)
                inlineMarkdown(value).textSelection(.enabled).font(.system(size: 14))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.fixedSize(horizontal: false, vertical: true)
        case .rule:
            Divider().padding(.vertical, 4)
        }
    }
}

private func inlineMarkdown(_ value: String) -> Text {
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return Text((try? AttributedString(markdown: value, options: options)) ?? AttributedString(value))
}

private struct TableBlock: View {
    let table: MarkdownTable

    var body: some View {
        ScrollView(.horizontal) {
            LazyVStack(alignment: .leading, spacing: 0) {
                row(table.header).fontWeight(.semibold).background(.primary.opacity(0.053))
                ForEach(table.rows.indices, id: \.self) { i in
                    Divider()
                    row(table.rows[i]).background(.primary.opacity(i.isMultiple(of: 2) ? 0 : 0.02))
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(.primary.opacity(0.11)))
        .frame(maxWidth: CGFloat(table.columns.count) * columnWidth, alignment: .leading)
        .textSelection(.enabled)
    }

    private var columnWidth: CGFloat {
        switch table.columns.count {
        case 1, 2: 246
        case 3: 176
        default: 148
        }
    }

    private func row(_ fields: [String]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(fields.indices, id: \.self) { i in
                let align = table.columns[i]
                inlineMarkdown(fields[i]).font(.system(size: 13)).lineSpacing(3)
                    .multilineTextAlignment(align == .left ? .leading : align == .right ? .trailing : .center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .frame(width: columnWidth, alignment: align == .left ? .leading : align == .right ? .trailing : .center)
            }
        }
    }
}
