import SwiftUI
import StudioCore

struct Composer: View {
    @Environment(StudioStore.self) private var studio
    @Bindable var session: ChatSession
    @FocusState private var focused: Bool
    @State private var dropping = false
    @State private var highlighted = 0
    @State private var dismissedSuggestions = false

    private var suggestions: [ComposerAction] {
        guard focused, !session.starting, !dismissedSuggestions else { return [] }
        return ComposerAction.suggestions(for: session.draft)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if session.mode != .standard || !session.attachments.isEmpty || session.skill != nil || session.referenceImage != nil { attachmentList }
            editor
            HStack(spacing: 5) {
                plus
                models
                Spacer(minLength: 0)
                access
                actionButton.padding(.leading, 3)
            }.font(.system(size: 12.5))
        }
        .padding(.horizontal, 12).padding(.top, 16).padding(.bottom, 11)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 19))
        .overlay {
            RoundedRectangle(cornerRadius: 19)
                .stroke(dropping ? Color.accentColor :
                            session.access == .fullAccess ? Color.red.opacity(0.65) : .primary.opacity(focused ? 0.25 : 0.15),
                        lineWidth: dropping ? 2 : 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.055), radius: 8, y: 3)
        .overlay(alignment: .topLeading) {
            if !suggestions.isEmpty {
                SlashMenu(session: session, actions: suggestions, highlighted: $highlighted) { action in
                    studio.perform(action, in: session, remainder: "")
                }
                .offset(x: 4, y: -CGFloat(min(5, suggestions.count)) * 32 - 20)
            }
        }
        .onChange(of: studio.focusRequest, initial: true) { _, _ in focused = true }
        .onChange(of: session.active) { _, active in if !active { focused = true } }
        .onChange(of: session.draft) { _, _ in highlighted = 0; dismissedSuggestions = false }
        .onChange(of: session.popover) { _, value in
            if value == .model { focused = false }
            if value == nil && studio.goalEditor == nil && studio.library == nil { focused = true }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty && !session.starting else { return false }
            studio.attach(urls, to: session)
            return true
        } isTargeted: { dropping = $0 }
    }

    private var editor: some View {
        TextField("任务输入",
                  text: Binding(get: { session.starting ? "" : session.draft },
                                set: { if !session.starting { session.draft = $0 } }),
                  prompt: Text(session.starting ? "正在准备任务…" : session.mode.placeholder)
                    .foregroundStyle(Color.secondary.opacity(0.82)), axis: .vertical)
            .textFieldStyle(.plain).font(.system(size: 15)).lineSpacing(4).lineLimit(2...8)
            .padding(.horizontal, 5).focused($focused).disabled(session.starting || session.archiving)
            .onKeyPress(keys: [.upArrow, .downArrow, .escape, .return, .tab], phases: [.down, .repeat]) { key in
                let editor = (NSApp.currentEvent?.window ?? NSApp.keyWindow ?? NSApp.mainWindow)?.firstResponder as? NSTextView
                guard editor?.hasMarkedText() != true else { return .ignored }
                let actions = suggestions
                if !actions.isEmpty && key.modifiers.intersection([.command, .shift, .option, .control]).isEmpty {
                    switch key.key {
                    case .upArrow: highlighted = (highlighted + actions.count - 1) % actions.count
                    case .downArrow: highlighted = (highlighted + 1) % actions.count
                    case .escape: dismissedSuggestions = true
                    case .tab, .return:
                        studio.perform(actions[min(actions.count - 1, highlighted)], in: session, remainder: "")
                    default: return .ignored
                    }
                    return .handled
                }
                guard key.key == .return else { return .ignored }
                if key.modifiers.contains(.shift) || key.modifiers.contains(.option) ||
                    (studio.preferences.bool(forKey: "commandReturn") && !key.modifiers.contains(.command)) {
                    guard let editor else { return .ignored }
                    editor.insertText("\n", replacementRange: editor.selectedRange())
                    return .handled
                }
                if studio.canSend { studio.submit() }
                return .handled
            }
            .accessibilityLabel("任务输入")
    }

    private var attachmentList: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if session.mode != .standard {
                    chip(session.mode.title, icon: session.mode.symbol, selected: true) {
                        session.mode = .standard
                        focused = true
                    }.help(session.mode == .plan ? "计划模式 · 点按关闭以恢复普通对话" : "只对下一条消息生成图片")
                }
                if let skill = session.skill {
                    chip(skill["name"].string ?? "Skill", icon: "wand.and.stars") { session.skill = nil }
                }
                if let image = session.referenceImage {
                    HStack(spacing: 5) {
                        Image(decorative: image.thumbnail, scale: 2)
                            .resizable().scaledToFill().frame(width: 26, height: 26).clipShape(RoundedRectangle(cornerRadius: 5))
                        Text("参考图").font(.callout)
                        IconAction(icon: "xmark", title: "移除参考图", size: 18) { session.referenceImage = nil }.font(.caption2)
                    }
                }
                ForEach(session.attachments, id: \.self) { file in
                    chip(file.lastPathComponent, icon: ProjectEntry.kind(file) == .image ? "photo" : "doc.text") {
                        session.attachments.removeAll { $0 == file }
                    }.help(file.path)
                }
            }.padding(.leading, 3)
        }.disabled(session.starting)
    }

    private func chip(_ title: String, icon: String, selected: Bool = false, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
            Text(title).lineLimit(1)
            IconAction(icon: "xmark", title: "移除" + title, size: 18, action: remove).font(.caption2)
        }
        .font(.callout.weight(.medium)).padding(.leading, 9).padding(.trailing, 4).padding(.vertical, 4)
        .foregroundStyle(selected ? Color.accentColor : .primary)
        .background((selected ? Color.accentColor : .primary).opacity(selected ? 0.10 : 0.057), in: Capsule())
    }

    private func showing(_ popover: ComposerPopover) -> Binding<Bool> {
        Binding(get: { session.popover == popover }, set: { value in
            if value { session.popover = popover }
            else if session.popover == popover { session.popover = nil }
        })
    }

    private var plus: some View {
        Button { session.popover = .actions } label: {
            Image(systemName: "plus").font(.system(size: 15, weight: .medium))
                .frame(width: 29, height: 29).contentShape(Rectangle())
        }
        .buttonStyle(ComposerButtonStyle(selected: session.popover == .actions))
        .help("生成图片、创建目标、制定计划和添加上下文  /")
        .accessibilityLabel("添加上下文和操作")
        .disabled(session.starting)
        .popover(isPresented: showing(.actions), arrowEdge: .bottom) {
            ActionMenu(session: session).environment(studio)
        }
    }

    private var models: some View {
        Button { session.popover = .model } label: {
            HStack(spacing: 6) {
                if let model = studio.model(for: session) {
                    if let tier = model.tiers.first(where: { $0.id == session.tierForTurn }) {
                        Image(systemName: "bolt.fill").foregroundStyle(.orange).help("下一条消息 · " + tier.name)
                    }
                    Text(model.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                    if !session.effort.isEmpty {
                        Text(effortLabel(session.effort)).foregroundStyle(.secondary).fixedSize()
                    }
                } else {
                    Text(studio.refreshingModels || studio.connecting ? "获取模型中…" : "选择模型").lineLimit(1)
                }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }.padding(.horizontal, 7).frame(height: 29).contentShape(Rectangle())
        }
        .buttonStyle(ComposerButtonStyle(selected: session.popover == .model))
        .help("模型与推理强度  /model")
        .popover(isPresented: showing(.model), arrowEdge: .bottom) {
            ModelMenu(session: session).environment(studio)
        }
    }

    private var access: some View {
        let unrestricted = session.access == .fullAccess
        return Button { session.popover = .access } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    Image(systemName: session.access.symbol)
                    Text(unrestricted ? "YOLO" : session.access.title).fixedSize()
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }
                if unrestricted { Text("YOLO").font(.caption.bold()).fixedSize() }
                else { Image(systemName: session.access.symbol) }
            }
            .foregroundStyle(unrestricted ? Color.red : Color.secondary)
            .padding(.horizontal, 7).frame(height: 29).contentShape(Rectangle())
        }
        .buttonStyle(ComposerButtonStyle(selected: session.popover == .access))
        .help(unrestricted ? "YOLO · 无沙箱和命令审批" : "操作范围 · \(session.access.title)")
        .accessibilityLabel("操作范围 · \(session.access.title)")
        .popover(isPresented: showing(.access), arrowEdge: .bottom) {
            AccessMenu(session: session).environment(studio)
        }
    }

    @ViewBuilder private var actionButton: some View {
        if session.preparingImage { ProgressView().controlSize(.small).frame(width: 31, height: 31) }
        else if session.busy {
            Button { studio.stop(session) } label: { circle("stop.fill", size: 12) }
                .buttonStyle(.plain).disabled(session.stopRequested)
                .help("停止任务  ⌘.").accessibilityLabel("停止任务")
        } else {
            Button { studio.submit() } label: { circle("arrow.up", size: 16) }
                .buttonStyle(.plain).disabled(!studio.canSend)
                .keyboardShortcut(.return, modifiers: [.command])
                .help(studio.preferences.bool(forKey: "commandReturn") ? "发送  ⌘↩︎  ·  换行  ↩︎" : "发送  ↩︎  ·  换行  ⇧↩︎")
                .accessibilityLabel("发送")
        }
    }

    private func circle(_ symbol: String, size: CGFloat) -> some View {
        Image(systemName: symbol).font(.system(size: size, weight: .bold))
            .foregroundStyle(Color(nsColor: .textBackgroundColor))
            .frame(width: 31, height: 31).background(Color.primary, in: Circle())
    }
}

func effortLabel(_ value: String) -> String {
    ["none": "无", "minimal": "极低", "low": "低", "medium": "中", "high": "高",
     "xhigh": "特高", "max": "最大", "ultra": "Ultra", "persistent": "持续"][value] ?? value
}
