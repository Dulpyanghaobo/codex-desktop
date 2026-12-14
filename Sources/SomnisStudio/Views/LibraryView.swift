import SwiftUI
import StudioCore

enum LibraryTab: String, CaseIterable, Identifiable {
    case skills = "Skills", mcp = "MCP", prompts = "常用提示词"
    var id: Self { self }
}

struct LibraryView: View {
    @Environment(StudioStore.self) private var studio
    @Environment(\.dismiss) private var dismiss
    let session: ChatSession
    @State private var tab: LibraryTab
    @State private var search = ""
    @State private var results = [JSON]()
    @State private var busy = false
    @State private var error: String?
    @State private var reloadID = 0
    @State private var pinsOnly = false
    @State private var pendingMCP: String?

    init(session: ChatSession, initial: LibraryTab) {
        self.session = session
        _tab = State(initialValue: initial)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("工具和提示词", selection: $tab) {
                    ForEach(LibraryTab.allCases) { tab in Text(tab.rawValue).tag(tab) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 310)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            Divider()
            if tab == .prompts {
                PromptLibrary(session: session)
            } else {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(tab == .skills ? "搜索技能名称和说明" : "搜索服务和工具", text: $search).textFieldStyle(.plain)
                    if tab == .skills {
                        Button { pinsOnly.toggle() } label: {
                            Image(systemName: pinsOnly ? "star.fill" : "star")
                        }.help(pinsOnly ? "查看全部" : "仅查看收藏")
                            .accessibilityLabel("仅查看收藏").buttonStyle(.plain)
                    }
                    if busy { ProgressView().controlSize(.mini) }
                    Button { reloadID += 1 } label: { Label("刷新", systemImage: "arrow.clockwise") }
                        .disabled(busy)
                }.padding(.horizontal, 18).padding(.vertical, 12)
                Divider()
                if let error { ProblemBanner(message: error, action: "重试") { reloadID += 1 } }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if tab == .skills { skillRows } else { mcpRows }
                    }.padding(17)
                }
                Divider()
                HStack {
                    if tab == .mcp {
                        Text("停用仅作用于 Studio 子进程，恢复时沿用 Codex 配置。")
                        Spacer(minLength: 6)
                        Button("重载 MCP 配置") { Task { await reloadMCP() } }
                            .disabled(busy || !studio.running.isEmpty)
                    } else {
                        Text("收藏保存在本机。选择一项后，下一条消息将通过 Codex 的 skill 输入发送。")
                        Spacer()
                        Text("\(results.count) 项").monospacedDigit()
                    }
                }.font(.callout).foregroundStyle(.secondary).padding(14)
            }
        }
        .frame(width: 650, height: 510)
        .onChange(of: tab) { _, _ in search = ""; results = []; error = nil }
        .task(id: "\(tab.rawValue)-\(reloadID)") { await load() }
        .alert("更改 Studio 的 MCP 服务并重连？", isPresented: Binding(get: { pendingMCP != nil },
            set: { if !$0 { pendingMCP = nil } }), presenting: pendingMCP) { name in
            Button("取消", role: .cancel) {}
            Button("应用并重新连接") {
                guard studio.running.isEmpty else { return }
                if studio.disabledMCP.contains(name) { studio.disabledMCP.remove(name) }
                else { studio.disabledMCP.insert(name) }
                dismiss()
                Task { await studio.connect() }
            }
        } message: { name in
            Text("\(name) 将\(studio.disabledMCP.contains(name) ? "恢复使用 Codex 默认设置" : "在 Studio 中停用")。不会修改 config.toml。")
        }
    }

    private func load() async {
        guard tab != .prompts else { return }
        busy = true
        defer { if !Task.isCancelled { busy = false } }
        do {
            let rows: [JSON]
            if tab == .skills { rows = try await studio.client.skills(in: session.root, reload: reloadID > 0) }
            else { rows = try await studio.client.mcpServers(thread: session.resumed ? session.threadID : nil) }
            try Task.checkCancellation()
            results = rows
            error = nil
        } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }

    private func reloadMCP() async {
        busy = true
        do { try await studio.client.reloadMCP(); reloadID += 1 }
        catch { self.error = error.localizedDescription; busy = false }
    }

    @ViewBuilder private var skillRows: some View {
        let rows = results.filter { skill in
            let name = skill["name"].string ?? ""
            let desc = skill["description"].string ?? ""
            let pin = studio.pinned.contains(skill["path"].string ?? "")
            return (!pinsOnly || pin) && (search.isEmpty || (name + " " + desc).localizedCaseInsensitiveContains(search))
        }.sorted { a, b in
            let left = studio.pinned.contains(a["path"].string ?? "")
            let right = studio.pinned.contains(b["path"].string ?? "")
            if left != right { return left }
            return (a["name"].string ?? "").localizedStandardCompare(b["name"].string ?? "") == .orderedAscending
        }
        if rows.isEmpty && !busy { Text(pinsOnly ? "没有匹配的收藏。" : "没有匹配的技能。").foregroundStyle(.secondary) }
        ForEach(rows.indices, id: \.self) { i in
            let skill = rows[i]
            let path = skill["path"].string ?? ""
            let pin = studio.pinned.contains(path)
            let enabled = skill["enabled"].bool == true
            HStack(alignment: .top, spacing: 10) {
                IconAction(icon: pin ? "star.fill" : "star", title: pin ? "取消收藏" : "收藏") {
                    if pin { studio.pinned.remove(path) } else { studio.pinned.insert(path) }
                }.foregroundStyle(pin ? Color.orange : .secondary)
                VStack(alignment: .leading, spacing: 5) {
                    Text(skill["name"].string ?? "").fontWeight(.medium).textSelection(.enabled)
                    Text(skill["shortDescription"].string ?? skill["description"].string ?? "")
                        .lineLimit(3).font(.callout).foregroundStyle(.secondary)
                        .help(skill["description"].string ?? "")
                    Text(skill["scope"].string ?? "").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button(enabled ? "使用" : "已停用") {
                    session.skill = skill
                    dismiss()
                    studio.focusRequest += 1
                }.disabled(!enabled || path.isEmpty || session.starting)
            }
            if i != rows.indices.last { Divider() }
        }
    }

    @ViewBuilder private var mcpRows: some View {
        let names = Set(results.compactMap { $0["name"].string })
        let missing = studio.disabledMCP.subtracting(names).sorted()
        let rows = results + missing.map { JSON.object(["name": .string($0), "runtimeStatus": "disabled"]) }
        if rows.isEmpty && !busy { Text("没有可显示的 MCP 服务。").foregroundStyle(.secondary) }
        ForEach(rows.indices, id: \.self) { index in
            let server = rows[index]
            let name = server["name"].string ?? ""
            let tools = server["tools"].object.keys.sorted()
            let matches = tools.filter { $0.localizedCaseInsensitiveContains(search) }
            let showAll = search.isEmpty || name.localizedCaseInsensitiveContains(search)
            let disabled = studio.disabledMCP.contains(name)
            if showAll || !matches.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(name).font(.headline).textSelection(.enabled)
                        Text(disabled ? "Studio 已停用" : serverStatus(server))
                            .font(.callout).foregroundStyle(.secondary)
                        if !tools.isEmpty {
                            DisclosureGroup("工具 · \(tools.count)") {
                                VStack(alignment: .leading, spacing: 5) {
                                    ForEach(showAll ? tools : matches, id: \.self) { name in
                                        Text(name).font(.callout.monospaced()).textSelection(.enabled)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 7)
                            }
                        }
                    }
                    Spacer()
                    if disabled || (server["pluginId"] == .null && server["environmentId"] == .null &&
                                    CodexClient.supportsMCPOverride(name) && server["runtimeStatus"] != "disabled") {
                        Button(disabled ? "恢复默认…" : "仅在 Studio 停用…") { pendingMCP = name }
                            .disabled(!studio.running.isEmpty || studio.connecting)
                    }
                }
                Divider()
            }
        }
    }

    private func serverStatus(_ server: JSON) -> String {
        let status = server["runtimeStatus"].string ?? ""
        let label = ["notStarted": "未启动", "starting": "启动中", "connected": "已连接",
                     "authenticationRequired": "需要认证", "failed": "连接失败", "cancelled": "已取消", "disabled": "已停用"]
        let auth = ["oAuth": "OAuth", "bearerToken": "令牌认证", "notLoggedIn": "未登录",
                    "unsupported": "无内置认证", "unknown": "认证状态未知"]
        return [label[status] ?? "已配置 · 暂无运行状态", auth[server["authStatus"].string ?? ""]].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct PromptLibrary: View {
    @Environment(StudioStore.self) private var studio
    @Environment(\.dismiss) private var dismiss
    let session: ChatSession
    @State private var draft = SavedPrompt()
    @State private var deleting = false
    private var exists: Bool { studio.prompts.contains { $0.id == draft.id } }
    private var valid: Bool { !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading) {
                Button("新建提示词", systemImage: "plus") { draft = SavedPrompt() }.padding(12)
                List(studio.prompts) { item in
                    Button { draft = item } label: {
                        Text(item.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(5).background(.primary.opacity(item.id == draft.id ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.listStyle(.sidebar)
            }.frame(width: 188)
            Divider()
            VStack(alignment: .leading, spacing: 11) {
                TextField("名称", text: $draft.name)
                Text("提示词内容").font(.callout).foregroundStyle(.secondary)
                TextEditor(text: $draft.body).font(.body).padding(8)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).stroke(.separator) }
                HStack {
                    if exists { Button("删除…", role: .destructive) { deleting = true } }
                    Spacer()
                    Button("保存") { save() }.disabled(!valid)
                    Button("保存并插入") {
                        save()
                        session.draft += (session.draft.isEmpty ? "" : "\n") + draft.body
                        dismiss()
                        studio.focusRequest += 1
                    }.buttonStyle(.borderedProminent).disabled(!valid || session.starting)
                }
            }.padding(17)
        }.onAppear { if let first = studio.prompts.first { draft = first } }
        .alert("删除这条常用提示词？", isPresented: $deleting) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                studio.prompts.removeAll { $0.id == draft.id }
                studio.save()
                draft = studio.prompts.first ?? SavedPrompt()
            }
        }
    }

    private func save() {
        if let index = studio.prompts.firstIndex(where: { $0.id == draft.id }) { studio.prompts[index] = draft }
        else { studio.prompts.append(draft) }
        studio.save()
    }
}
