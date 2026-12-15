import SwiftUI
import StudioCore

struct ComposerButtonStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        Content(configuration: configuration, selected: selected)
    }

    private struct Content: View {
        let configuration: Configuration
        let selected: Bool
        @State private var hovered = false
        func opacity() -> Double {
            configuration.isPressed ? 0.14 : hovered || selected ? 0.078 : 0
        }
        var body: some View {
            configuration.label
                .background(.primary.opacity(opacity()), in: RoundedRectangle(cornerRadius: 8))
                .onHover { hovered = $0 }
        }
    }
}

struct ActionMenu: View {
    @Environment(StudioStore.self) private var studio
    let session: ChatSession

    var body: some View {
        VStack(spacing: 1) {
            rows([.attach, .paste, .files])
            Divider().padding(.vertical, 4)
            rows([.image, .goal, .plan])
            Divider().padding(.vertical, 4)
            rows([.skills, .mcp, .prompts])
            if !studio.prompts.isEmpty {
                Divider().padding(.vertical, 4)
                ForEach(studio.prompts.prefix(3)) { prompt in
                    Button {
                        session.popover = nil
                        session.draft += (session.draft.isEmpty ? "" : "\n") + prompt.body
                        studio.focusRequest += 1
                    } label: {
                        Label(prompt.name, systemImage: "text.append").lineLimit(1)
                            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                            .contentShape(Rectangle())
                    }.buttonStyle(ComposerButtonStyle())
                }
            }
        }.padding(7).frame(width: 247)
    }

    private func rows(_ actions: [ComposerAction]) -> some View {
        ForEach(actions) { action in
            let restriction = studio.unavailable(action, in: session)
            Button {
                session.popover = nil
                // Allow AppKit to dismiss the transient popover before showing a sheet.
                Task { @MainActor in
                    await Task.yield()
                    studio.perform(action, in: session)
                }
            } label: {
                ActionLabel(action: action, session: session, unavailable: restriction != nil)
            }.buttonStyle(ComposerButtonStyle()).help(restriction ?? action.title)
        }
    }
}

private struct ActionLabel: View {
    let action: ComposerAction
    let session: ChatSession
    var unavailable = false
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: action.symbol).frame(width: 17).font(.system(size: 14))
            Text(action == .goal && session.goal != nil ? "管理目标" : action.title)
            Spacer()
            if unavailable { Image(systemName: "info.circle").foregroundStyle(.secondary) }
            else { Text(action.shortcut).font(.system(size: 11)).foregroundStyle(.secondary) }
        }.padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
    }
}

struct SlashMenu: View {
    let session: ChatSession
    let actions: [ComposerAction]
    @Binding var highlighted: Int
    let select: (ComposerAction) -> Void
    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(actions.enumerated()), id: \.element) { index, action in
                        Button { select(action) } label: {
                            ActionLabel(action: action, session: session)
                        }
                        .buttonStyle(ComposerButtonStyle(selected: highlighted == index))
                        .id(index)
                    }
                }
            }
            .onChange(of: highlighted) { _, i in reader.scrollTo(i) }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: 238, height: CGFloat(min(5, actions.count)) * 32)
        .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(.primary.opacity(0.10)))
        .shadow(color: .black.opacity(0.13), radius: 11, y: 3)
    }
}

struct ModelMenu: View {
    @Environment(StudioStore.self) private var studio
    let session: ChatSession
    @State private var query = ""
    @State private var highlightedID: String?
    @FocusState private var searching: Bool

    private var results: [CodexModel] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return studio.models.filter { $0.matches(query: text) }
    }

    private func moveSelection(_ direction: Int) {
        let matches = results
        guard !matches.isEmpty else { return }
        let index = matches.firstIndex { $0.id == (highlightedID ?? (query.isEmpty ? session.modelID : "")) } ?? 0
        highlightedID = matches[(index + direction + matches.count) % matches.count].id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索 \(studio.models.count) 个模型", text: $query).textFieldStyle(.plain)
                    .focused($searching)
                    .task {
                        // Wait for AppKit to install the popover as a child window.
                        try? await Task.sleep(for: .milliseconds(90))
                        if !Task.isCancelled { searching = true }
                    }
                    .onChange(of: query) { _, value in
                        highlightedID = value.isEmpty ? nil : results.first?.id
                    }
                    .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { key in
                        let input = NSApp.currentEvent?.window?.firstResponder as? NSTextView
                        guard input?.hasMarkedText() != true else { return .ignored }
                        moveSelection(key.key == .downArrow ? 1 : -1)
                        return .handled
                    }
                    .onSubmit {
                        guard !session.busy else { return }
                        if let model = results.first(where: { $0.id == highlightedID }) {
                            studio.choose(model: model, in: session)
                        } else if !query.isEmpty { return }
                        session.popover = nil
                    }
                if !query.isEmpty {
                    IconAction(icon: "xmark.circle.fill", title: "清除搜索", size: 18) { query = ""; searching = true }
                        .foregroundStyle(.secondary)
                }
                if studio.refreshingModels { ProgressView().controlSize(.mini) }
                else {
                    IconAction(icon: "arrow.clockwise", title: "刷新可用模型") {
                        Task {
                            await studio.refreshModels()
                            await studio.loadCapabilities(studio.generation)
                        }
                    }.disabled(!studio.connected)
                }
            }.padding(.horizontal, 8)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if results.isEmpty {
                            Text(studio.refreshingModels ? "正在读取模型…" : "没有匹配的模型")
                                .padding(.horizontal, 10).padding(.vertical, 6)
                            Text("列表来自当前 Codex 账户。可清空搜索，或点击右上角刷新。")
                                .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 10)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            ForEach(results) { model in
                                Button {
                                    highlightedID = model.id
                                    studio.choose(model: model, in: session)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "checkmark").font(.caption.bold())
                                            .opacity(model.id == session.modelID ? 1 : 0)
                                        Text(model.name).lineLimit(1).fontWeight(model.id == session.modelID ? .medium : .regular)
                                        Spacer()
                                        if model.isDefault { Text("默认").font(.caption).foregroundStyle(.secondary) }
                                    }.padding(.horizontal, 10).frame(height: 30).contentShape(Rectangle())
                                }
                                .buttonStyle(ComposerButtonStyle(selected: model.id == (highlightedID ?? session.modelID)))
                                .help(model.summary.isEmpty ? model.id : model.summary)
                                .disabled(session.busy).id(model.id)
                            }
                            if !query.isEmpty, results.count <= 2,
                               let item = results.first(where: { $0.id == highlightedID }) ?? results.first {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(item.id).font(.caption.monospaced())
                                    if !item.summary.isEmpty { Text(item.summary).font(.callout).lineLimit(3) }
                                    if item.acceptsImages { Label("支持图片输入", systemImage: "photo").font(.caption) }
                                }.foregroundStyle(.secondary).padding(.horizontal, 10).padding(.top, 11)
                            }
                        }
                    }
                }
                // Keep the popover anchored when a search narrows the list.
                .frame(height: CGFloat(max(3, min(6, studio.models.count))) * 30).scrollBounceBehavior(.basedOnSize)
                .onAppear { proxy.scrollTo(session.modelID) }
                .onChange(of: highlightedID) { _, id in proxy.scrollTo(id ?? session.modelID) }
            }
            if let model = studio.model(for: session), !model.efforts.isEmpty {
                Divider()
                Text("推理强度").font(.callout.weight(.medium)).padding(.horizontal, 8)
                Picker("推理强度", selection: Binding(get: { session.effort }, set: { value in
                    session.effort = value
                    studio.preferences.set(value, forKey: "effort.\(model.id)")
                })) {
                    ForEach(model.efforts, id: \.self) { Text(effortLabel($0)).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().disabled(session.busy).padding(.horizontal, 5)
            }
            if let model = studio.model(for: session), !model.tiers.isEmpty {
                Divider()
                HStack {
                    Text("下一条消息").font(.callout.weight(.medium))
                    Spacer()
                    Picker("速度", selection: Binding(get: { session.tierForTurn ?? "" }, set: {
                        session.tierForTurn = $0.isEmpty ? nil : $0
                    })) {
                        Text("沿用设置").tag("")
                        Text("标准").tag("default")
                        ForEach(model.tiers) { tier in Text(tier.name).tag(tier.id) }
                    }.labelsHidden().disabled(session.busy).frame(width: 134)
                }.padding(.horizontal, 8)
                Text("加速可能消耗更多额度，仅对下一次发送生效。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            }
            if let error = studio.modelError {
                Text(error).font(.callout).foregroundStyle(.orange).lineLimit(3).padding(.horizontal, 8)
            }
            HStack {
                if session.busy { Text("任务结束后可切换") }
                else if let refreshed = studio.lastModelRefresh {
                    Text("更新于 \(refreshed.formatted(date: .omitted, time: .standard))")
                }
                Spacer()
                Button("完成") { session.popover = nil }.keyboardShortcut(.defaultAction)
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 7).padding(.top, 3)
        }.padding(10).frame(width: 282)
            .task { await studio.refreshModels(ifOlderThan: 60) }
    }
}

extension AccessMode {
    var symbol: String {
        switch self {
        case .workspace: "checkmark.shield"
        case .readOnly: "lock"
        case .fullAccess: "exclamationmark.triangle"
        }
    }
    var description: String {
        switch self {
        case .workspace: "允许修改项目，按需确认命令"
        case .readOnly: "查看项目内容，不直接写入"
        case .fullAccess: "关闭沙箱和命令审批，仅限此会话"
        }
    }
}

struct AccessMenu: View {
    @Environment(StudioStore.self) private var studio
    let session: ChatSession

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("操作范围").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 6)
            ForEach(AccessMode.allCases, id: \.self) { mode in
                let forbidden = mode == .fullAccess && !studio.features.fullAccess
                if mode == .fullAccess { Divider().padding(.vertical, 4) }
                Button {
                    session.popover = nil
                    Task { @MainActor in
                        await Task.yield()
                        studio.selectAccess(mode, in: session)
                    }
                } label: {
                    HStack(spacing: 11) {
                        Image(systemName: mode.symbol).frame(width: 18)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(mode.title).fontWeight(.medium)
                            Text(forbidden ? "需本机 Codex 明确允许" : mode.description)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        if session.access == mode { Image(systemName: "checkmark").font(.caption.bold()) }
                    }
                    .foregroundStyle(mode == .fullAccess ? Color.red : .primary)
                    .padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                }.buttonStyle(ComposerButtonStyle(selected: session.access == mode))
                    .disabled(forbidden || session.busy || session.loading)
            }
            if session.busy {
                Text("任务结束后可更改权限").font(.caption).foregroundStyle(.secondary).padding(8)
            }
        }.padding(7).frame(width: 282)
    }
}
