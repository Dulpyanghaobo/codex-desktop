import SwiftUI
import StudioCore

struct Composer: View {
    @Environment(StudioStore.self) private var studio
    @Bindable var session: ChatSession
    @FocusState private var focused: Bool
    @State private var dropping = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !session.attachments.isEmpty || session.skill != nil { attachmentList }
            TextField("描述需求，输入问题，或拖入文件…", text: $session.draft, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 15)).lineSpacing(4).lineLimit(2...8)
                .focused($focused).disabled(session.starting)
                .onKeyPress(keys: [.return], phases: .down) { key in
                    let editor = (NSApp.keyWindow ?? NSApp.mainWindow)?.firstResponder as? NSTextView
                    if editor?.hasMarkedText() == true { return .ignored }
                    if key.modifiers.contains(.shift) || key.modifiers.contains(.option) {
                        guard let editor else { return .ignored }
                        editor.insertText("\n", replacementRange: editor.selectedRange())
                        return .handled
                    }
                    if studio.canSend { studio.submit() }
                    return .handled
                }
                .accessibilityLabel("任务输入")
            HStack(spacing: 9) {
                contextMenu
                modelMenu
                effortMenu
                Spacer(minLength: 0)
                accessMenu
                actionButton
            }.font(.callout)
        }
        .padding(.leading, 17).padding(.trailing, 12).padding(.top, 16).padding(.bottom, 11)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 19))
        .overlay {
            RoundedRectangle(cornerRadius: 19)
                .stroke(dropping ? Color.accentColor : .primary.opacity(focused ? 0.25 : 0.14), lineWidth: dropping ? 2 : 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.055), radius: 7, y: 2)
        .onChange(of: studio.focusRequest, initial: true) { _, _ in focused = true }
        .onChange(of: session.active) { _, active in if !active { focused = true } }
        .onChange(of: session.access) { _, _ in studio.rememberAccess(session) }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty && !session.starting else { return false }
            studio.attach(urls, to: session)
            return true
        } isTargeted: { dropping = $0 }
    }

    private var attachmentList: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if let skill = session.skill {
                    chip(skill["name"].string ?? "Skill", icon: "wand.and.stars") { session.skill = nil }
                }
                ForEach(session.attachments, id: \.self) { file in
                    chip(file.lastPathComponent, icon: ProjectEntry.kind(file) == .image ? "photo" : "doc.text") {
                        session.attachments.removeAll { $0 == file }
                    }.help(file.path)
                }
            }
        }.disabled(session.starting)
    }

    private func chip(_ title: String, icon: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Label(title, systemImage: icon).lineLimit(1)
            IconAction(icon: "xmark", title: "移除引用", size: 18, action: remove).font(.caption2)
        }
        .font(.callout).padding(.leading, 8).padding(.trailing, 3).padding(.vertical, 3)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
    }

    private var contextMenu: some View {
        Menu {
            Button("添加图片或文件…", systemImage: "paperclip") { studio.pickFiles(session) }
            Divider()
            Button("选择 Skill…", systemImage: "wand.and.stars") { studio.library = .skills }
            Button("MCP 服务…", systemImage: "point.3.connected.trianglepath.dotted") { studio.library = .mcp }
            Button("常用提示词…", systemImage: "text.quote") { studio.library = .prompts }
            if !studio.prompts.isEmpty {
                Divider()
                ForEach(studio.prompts) { prompt in
                    Button(prompt.name) { append(prompt) }
                }
            }
        } label: {
            Image(systemName: "plus").font(.system(size: 15, weight: .medium))
                .frame(width: 23, height: 24).contentShape(Rectangle())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("附件、Skills、MCP 和常用提示词").accessibilityLabel("添加上下文")
            .disabled(session.starting)
    }

    private func append(_ prompt: SavedPrompt) {
        session.draft += (session.draft.isEmpty ? "" : "\n") + prompt.body
        focused = true
    }

    private var modelMenu: some View {
        Menu {
            ForEach(studio.models) { model in
                Button { studio.choose(model: model, in: session) } label: {
                    if session.modelID == model.id { Label(model.name, systemImage: "checkmark") }
                    else { Text(model.name) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(studio.model(for: session)?.name ?? (studio.connecting ? "正在获取模型" : "无可用模型"))
                    .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.caption2)
            }
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .disabled(studio.models.isEmpty || session.busy).help("选择账户可用模型")
    }

    @ViewBuilder private var effortMenu: some View {
        if let model = studio.model(for: session), !model.efforts.isEmpty {
            Menu {
                ForEach(model.efforts, id: \.self) { effort in
                    Button {
                        session.effort = effort
                        studio.preferences.set(effort, forKey: "effort.\(model.id)")
                    } label: {
                        if effort == session.effort { Label(effortLabel(effort), systemImage: "checkmark") }
                        else { Text(effortLabel(effort)) }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(effortLabel(session.effort))
                    Image(systemName: "chevron.down").font(.caption2)
                }.foregroundStyle(.secondary)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .disabled(session.busy).help("推理强度")
        }
    }

    private var accessMenu: some View {
        Menu {
            Picker("操作范围", selection: $session.access) {
                ForEach(AccessMode.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
            }
            Text("Codex 将按需请求人工确认")
        } label: {
            HStack(spacing: 4) {
                Image(systemName: session.access == .workspace ? "checkmark.shield" : "lock")
                Text(session.access.title).lineLimit(1)
            }.foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .disabled(session.busy).help("\(session.access.title) · 人工审批")
        .accessibilityLabel("操作范围 · \(session.access.title)")
    }

    @ViewBuilder private var actionButton: some View {
        if session.busy {
            Button { studio.stop(session) } label: { circle("stop.fill", size: 13) }
                .buttonStyle(.plain).disabled(session.stopRequested)
                .help("停止任务  ⌘.").accessibilityLabel("停止任务")
        } else {
            Button { studio.submit() } label: { circle("arrow.up", size: 16) }
                .buttonStyle(.plain).disabled(!studio.canSend)
                .keyboardShortcut(.return, modifiers: [.command])
                .help("发送  ↩︎  ·  换行  ⇧↩︎").accessibilityLabel("发送")
        }
    }

    private func circle(_ symbol: String, size: CGFloat) -> some View {
        Image(systemName: symbol).font(.system(size: size, weight: .bold))
            .foregroundStyle(Color(nsColor: .textBackgroundColor))
            .frame(width: 30, height: 30).background(Color.primary, in: Circle())
    }

}

func effortLabel(_ value: String) -> String {
    ["none": "无", "minimal": "极低", "low": "低", "medium": "中", "high": "高",
     "xhigh": "特高", "max": "最大", "ultra": "Ultra"][value] ?? value
}
