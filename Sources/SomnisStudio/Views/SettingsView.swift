import SwiftUI
import StudioCore

enum SettingsGroup: String, CaseIterable {
    case profile = "个人资料", account = "账户", app = "应用", privacy = "数据与隐私", integrations = "集成", coding = "编程"
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case profile, security, account, parental, safety, usage, billing
    case general, appearance, notifications, voice, personalization, pets, keyboard
    case archived, storage, data, plugins, passwords, browser, cloud, connections
    var id: String { rawValue }

    var info: (group: SettingsGroup, title: String, icon: String, keywords: String) {
        switch self {
        case .profile: (.profile, "个人资料", "person.crop.circle", "profile email 邮箱 身份")
        case .security: (.account, "安全与登录", "lock.shield", "security and login MFA 认证 验证")
        case .account: (.account, "账户", "person.crop.circle", "account 账号 计划 套餐 workspace")
        case .parental: (.account, "家长控制", "figure.and.child.holdinghands", "parental controls")
        case .safety: (.account, "安全与健康", "shield", "safety & wellbeing 内容")
        case .usage: (.account, "用量", "gauge.with.dots.needle.67percent", "usage limits quota 额度 限额 token 余额 周 重置 用量 积分 credits 剩余")
        case .billing: (.account, "账单", "creditcard", "billing 发票 付款 订阅 积分")
        case .general: (.app, "通用", "gearshape", "general 模型 启动 连接 进程 路径 CLI App Server 权限 YOLO")
        case .appearance: (.app, "外观", "circle.lefthalf.filled", "appearance theme 主题 深色 浅色")
        case .notifications: (.app, "通知", "bell", "notifications 任务 提醒 声音")
        case .voice: (.app, "语音", "waveform", "voice 音色 声音")
        case .personalization: (.app, "个性化", "slider.horizontal.3", "personalization 记忆 memory 常用提示词 prompts Skills")
        case .pets: (.app, "宠物", "pawprint", "pets 桌面")
        case .keyboard: (.app, "键盘", "keyboard", "keyboard 快捷键 发送 回车")
        case .archived: (.privacy, "已归档的会话", "archivebox", "archived chats 还原 聊天 历史")
        case .storage: (.privacy, "ChatGPT 存储", "internaldrive", "storage 本地 数据")
        case .data: (.privacy, "数据控制", "hand.raised", "data controls privacy 隐私")
        case .plugins: (.integrations, "插件", "puzzlepiece.extension", "plugins skills 已安装")
        case .passwords: (.integrations, "密码", "key", "passwords 密钥")
        case .browser: (.integrations, "浏览器", "globe", "browser 网页")
        case .cloud: (.integrations, "云端计算机", "cloud", "cloud computer 云电脑")
        case .connections: (.coding, "连接", "point.3.connected.trianglepath.dotted", "connections MCP apps 应用 连接器")
        }
    }

    func matches(_ text: String) -> Bool {
        let terms = text.split(whereSeparator: \.isWhitespace)
        let item = info
        let keywords = "\(item.group.rawValue) \(item.title) \(item.keywords)"
        return terms.allSatisfy { keywords.localizedCaseInsensitiveContains(String($0)) }
    }
}

struct SettingsView: View {
    @Environment(StudioStore.self) private var studio
    @State private var query = ""
    @FocusState private var searching: Bool

    private var results: [SettingsPage] { SettingsPage.allCases.filter { $0.matches(query) } }

    var body: some View {
        GeometryReader { geometry in
            split(maxSidebar: min(310, max(220, geometry.size.width * 0.25)))
        }
        .navigationTitle("SOMNIS Studio · 设置")
        .onChange(of: studio.settingsPage) { _, page in if !page.matches(query) { query = "" } }
    }

    private func split(maxSidebar: CGFloat) -> some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 13) {
                Button(action: studio.closeSettings) {
                    Label("返回工作区", systemImage: "arrow.left")
                        .font(.body.weight(.medium)).frame(height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.leading, 19).padding(.top, 14)
                .keyboardShortcut(.cancelAction).help("返回工作区  Esc")
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索设置", text: $query).textFieldStyle(.plain).focused($searching)
                        .onSubmit { if let page = results.first { studio.settingsPage = page; searching = false } }
                        .onExitCommand { if query.isEmpty { studio.closeSettings() } else { query = "" } }
                    if !query.isEmpty {
                        IconAction(icon: "xmark.circle.fill", title: "清除搜索", size: 16) { query = "" }
                    }
                }
                .padding(.horizontal, 10).frame(height: 30)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
                .padding(.horizontal, 12)
                navigation
                if let first = studio.waiting.first {
                    Button("查看等待审批的任务", systemImage: "hand.raised.fill") {
                        studio.closeSettings()
                        studio.select(first)
                    }.buttonStyle(.plain).foregroundStyle(.orange).padding(.leading, 18).padding(.bottom, 14)
                }
            }
            .frame(minWidth: 201, idealWidth: min(246, maxSidebar), maxWidth: maxSidebar, maxHeight: .infinity, alignment: .top)
            .background(Color(nsColor: .windowBackgroundColor))

            detail
                .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor))
        }
    }

    private var navigation: some View {
        let pages = results
        return ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if pages.isEmpty {
                        Text("没有匹配的设置").foregroundStyle(.secondary).padding(.horizontal, 10)
                    }
                    ForEach(SettingsGroup.allCases, id: \.self) { group in
                        let groupPages = pages.filter { $0.info.group == group }
                        if !groupPages.isEmpty {
                            Text(group.rawValue)
                                .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                                .padding(.leading, 10).padding(.top, group == pages.first?.info.group ? 1 : 15)
                                .padding(.bottom, 5)
                            ForEach(groupPages) { page in
                                SettingsLink(page: page).id(page)
                            }
                        }
                    }
                }.padding(.horizontal, 10).padding(.bottom, 18)
            }
            .onChange(of: studio.settingsPage, initial: true) { old, page in
                if old != page || page != .usage { reader.scrollTo(page) }
            }
            .onChange(of: query) { _, text in
                if let first = pages.first, !text.isEmpty { reader.scrollTo(first, anchor: .top) }
            }
        }
    }

    private var detail: some View {
        let page = studio.settingsPage
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 12) {
                    Text(page.info.title).font(.system(size: 24, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if page == .usage { UsageActions() }
                }
                if page == .usage { AccountUsageView() }
                else {
                    SettingsContent(page: page)
                        .labeledContentStyle(SettingsRowStyle())
                }
            }
            .frame(maxWidth: 755, alignment: .leading)
            .padding(.horizontal, 36).padding(.top, 30).padding(.bottom, 42)
            .frame(maxWidth: .infinity)
        }
        .id(page)
    }
}

private struct SettingsRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            configuration.label.fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 10)
            configuration.content
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.secondary)
        }.frame(minHeight: 21)
    }
}

private struct SettingsLink: View {
    @Environment(StudioStore.self) private var studio
    let page: SettingsPage
    @State private var hovering = false

    var body: some View {
        let item = page.info
        let selected = page == studio.settingsPage
        Button { studio.settingsPage = page } label: {
            HStack(spacing: 9) {
                if page == .profile {
                    Image(systemName: "person.crop.circle.fill").font(.title2).foregroundStyle(.secondary)
                    Text(studio.accountTitle)
                    if let plan = studio.planName {
                        Text(plan).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }
                } else {
                    Image(systemName: item.icon).frame(width: 19)
                    Text(item.title).fontWeight(selected ? .medium : .regular)
                }
                Spacer(minLength: 0)
            }
            .lineLimit(1).padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
            .background(.primary.opacity(selected ? 0.095 : hovering ? 0.055 : 0), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityLabel(item.title).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !title.isEmpty {
                Text(title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            }
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.callout).lineSpacing(3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
