import SwiftUI
import StudioCore

/// Fixed destinations only. Never pass account IDs, tokens, project information or
/// a URL from a security reminder to a browser.
enum OfficialDestination {
    static let usage = URL(string: "https://chatgpt.com/codex/settings/usage")!
    static let account = URL(string: "https://chatgpt.com/#settings")!
    static let settings = "https://learn.chatgpt.com/docs/reference/settings"
    static let help = "https://help.openai.com/en/articles/"

    static func guide(for page: SettingsPage) -> URL {
        let address: String = switch page {
        case .security: help + "8304786-keeping-your-openai-account-secure"
        case .parental: help + "12315553-managing-parental-controls-in-chatgpt"
        case .safety: help + "12315645-reduce-sensitive-content-in-chatgpt"
        case .billing: help + "9038389-updating-billing-information-tax-id-and-vat-id"
        case .voice: help + "20001274-chatgpt-voice"
        case .personalization: settings + "#personalization"
        case .pets: settings + "#pets"
        case .archived: settings + "#archived-chats"
        case .data, .storage: help + "7730893-data-controls-in-chatgpt"
        case .passwords, .cloud: help + "20001280-using-cloud-browser-in-chatgpt"
        case .browser: settings + "#browser"
        case .connections: "https://learn.chatgpt.com/docs/remote-connections"
        default: settings
        }
        return URL(string: address)!
    }
}

struct SettingsContent: View {
    @Environment(StudioStore.self) private var studio
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("hideUsage") private var hideUsage = false
    @AppStorage("startInNewTask") private var startInNewTask = false
    @AppStorage("commandReturn") private var commandReturn = false
    let page: SettingsPage

    @ViewBuilder var body: some View {
        switch page {
        case .profile, .account:
            ProfileDetails().id(studio.usage.version)
            if page == .profile && !hideUsage && studio.canReadAccount {
                Divider()
                ActivityView()
                    .onAppear { studio.refreshUsage(ifOlderThan: 30, activity: true) }
            }
            official("修改个人资料、订阅或登录账户请在 ChatGPT 设置中操作。")
        case .security:
            AccountList(kind: .security, title: "账户提醒", empty: "Codex 未返回安全提醒。请在官方设置里核对登录设备与验证方式。")
            official("Studio 沿用本机 Codex 登录。多重验证、通行密钥和退出设备由 ChatGPT 管理。")
        case .parental:
            official("请在 ChatGPT 设置中选择「家长控制」，管理家庭成员关联和各项限制。Studio 无法读取家庭成员或更改这些规则。")
        case .safety:
            official("敏感内容和健康相关偏好由 ChatGPT 管理。请在官方设置中查看账户支持的选项。")
        case .usage: AccountUsageView()
        case .billing:
            SettingsSection("当前账户") {
                LabeledContent("套餐", value: studio.planName ?? "未提供")
                if let credit = studio.usage.quota.value?.balance { CreditSummary(credit: credit) }
                Button("查看剩余额度和重置时间") { studio.settingsPage = .usage }.buttonStyle(.link)
            }.onAppear { studio.refreshUsage(ifOlderThan: 30) }
            official("账单金额、付款方式、发票及订阅变更请在官方账户页核对。积分余额不能用来推算本月账单。")
        case .general:
            ServerSettings()
            Divider()
            Toggle("启动时打开新任务", isOn: $startInNewTask).toggleStyle(.switch)
            SettingsNote("关闭后会尝试恢复上次选中的项目和会话。启动时不会自动发送任务。")
        case .appearance:
            SettingsSection("窗口外观") {
                Picker("窗口外观", selection: $appearance) {
                    Text("跟随系统").tag("system")
                    Text("浅色").tag("light")
                    Text("深色").tag("dark")
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 345)
                SettingsNote("外观只应用于 SOMNIS Studio。")
            }
            Divider()
            privacy
        case .notifications:
            Toggle("任务完成通知", isOn: Binding(get: { studio.notificationsEnabled },
                set: { value in Task { await studio.enableNotifications(value) } })).toggleStyle(.switch)
            SettingsNote("允许后，已完成或失败的任务会发送 macOS 通知。点按通知可返回对应的会话。")
            if let message = studio.banner { SettingsNote(message) }
        case .voice:
            AccountList(kind: .voices, title: "账户可用语音", empty: "Codex 没有提供语音列表。")
            official("这里只显示账户提供的语音和当前选择。切换语音请使用 ChatGPT。")
        case .personalization:
            SettingsSection("项目偏好") {
                libraryButtons([.prompts, .skills])
                SettingsNote("常用提示词保存在本机。可在输入框的加号菜单中快速使用。")
            }
            Divider()
            AccountList(kind: .memory, title: "记忆状态", empty: "当前没有可用状态。")
            official("记忆状态来自 Codex。请在官方设置里管理记忆和自定义指令。")
        case .pets:
            official("桌面宠物属于官方桌面应用。请在官方客户端的「设置 → 宠物」中选择或创建宠物。", webSettings: false)
        case .keyboard:
            Toggle("仅用 ⌘ Return 发送消息", isOn: $commandReturn).toggleStyle(.switch)
            SettingsNote(commandReturn ? "按 Return 换行。使用斜杠菜单时可按 Return 选中命令。" : "按 Return 或 ⌘ Return 发送，按 ⇧ Return 换行。")
            Divider()
            SettingsSection("常用快捷键") {
                ForEach(Self.shortcuts, id: \.0) { name, keys in
                    LabeledContent(name) { Text(keys).monospaced() }
                }
            }
        case .archived:
            ArchivedChats().id(studio.usage.version)
            official("这里只列出已添加项目中由 Codex 管理的归档会话。其他 ChatGPT 聊天请在官方应用管理。")
        case .storage:
            StorageSummary()
            official("Studio 无法读取 ChatGPT 的云端存储空间。请在官方设置中打开「ChatGPT 存储」。")
        case .data:
            privacy
            SettingsNote("本机项目索引包含文件夹路径和常用提示词。沿用 Codex 历史，账户额度和用量仅在内存中显示。")
            official("模型改进偏好、数据导出以及账户数据删除由 ChatGPT 管理。")
        case .plugins:
            libraryButtons([.skills, .mcp])
            AccountList(kind: .plugins, title: "已安装插件", empty: "当前没有已安装的插件。")
            official("此页列出本机 Codex 提供的插件状态。插件安装和卸载请通过官方客户端管理。", webSettings: false)
        case .passwords:
            official("密码管理器的连接与授权由官方应用管理。Studio 不读取钥匙串或已保存的密码。")
        case .browser:
            official("浏览器扩展、站点权限和自动化授权请在官方客户端的浏览器设置中管理。Studio 的项目预览仅用于查看本地文件。", webSettings: false)
        case .cloud:
            official("Studio 仅使用本机 Codex App Server。要查看远端计算机和云端浏览器的设置，请打开官方应用。")
        case .connections:
            libraryButtons([.mcp])
            AccountList(kind: .connections, title: "已连接的应用", empty: "Codex 没有提供已安装的应用。")
            official("应用可调用状态由 Codex 返回。账户授权和远程连接请在官方客户端管理。")
        }
    }

    private var privacy: some View {
        Toggle("隐藏账户用量和积分", isOn: $hideUsage).toggleStyle(.switch)
    }

    private func libraryButtons(_ tabs: [LibraryTab]) -> some View {
        HStack {
            if studio.selected == nil {
                Button("添加本地项目…") { studio.pickProject() }
                SettingsNote("选择项目后即可管理项目工具。")
            } else {
                ForEach(tabs) { tab in
                    Button("管理 \(tab.rawValue)…") { studio.library = tab }
                }
            }
        }
    }

    @ViewBuilder private func official(_ note: String, webSettings: Bool = true) -> some View {
        Divider()
        SettingsSection("由官方应用管理") {
            SettingsNote(note)
            HStack(spacing: 17) {
                if webSettings { Link("打开 ChatGPT 设置 ↗", destination: OfficialDestination.account) }
                Link("查看官方说明 ↗", destination: OfficialDestination.guide(for: page))
            }
        }
    }

    private static let shortcuts: [(String, String)] = [
        ("打开设置", "⌘ ,"), ("用量与额度", "⇧ ⌘ U"), ("新建任务", "⌘ N"), ("添加项目", "⌘ O"),
        ("搜索会话", "⇧ ⌘ F"), ("聚焦输入框", "⌘ L"), ("选择项目文件", "⇧ ⌘ P"), ("添加附件", "⇧ ⌘ O"),
        ("粘贴图片", "⌥ ⌘ V"), ("技能与提示词", "⌘ K"), ("分支与 Worktree", "⌥ ⌘ B"),
        ("显示开发详情", "⌥ ⌘ I"), ("停止任务", "⌘ ."), ("刷新", "⌘ R")
    ]
}

private struct ProfileDetails: View {
    @Environment(StudioStore.self) private var studio
    @State private var revealIdentity = false
    var body: some View {
        if studio.canReadAccount {
            SettingsSection("") {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.fill").font(.system(size: 44)).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(studio.accountTitle).font(.title3.weight(.semibold))
                        Text(studio.planName ?? "未提供套餐名称").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("用量与额度") { studio.settingsPage = .usage }
                }
                if let email = studio.auth?.email {
                    LabeledContent("登录邮箱") {
                        Text(revealIdentity ? email : "••••••••").lineLimit(1).truncationMode(.middle)
                        IconAction(icon: revealIdentity ? "eye.slash" : "eye", title: revealIdentity ? "隐藏邮箱" : "显示邮箱") {
                            revealIdentity.toggle()
                        }
                    }
                }
                if let name = studio.auth?.workspace { LabeledContent("工作区", value: name) }
                if let message = studio.accountWarning { SettingsNote(message) }
                Button("刷新账户") { studio.refreshAccount() }.buttonStyle(.link)
            }
        } else { AccountReconnect() }
    }
}

private struct StorageSummary: View {
    @Environment(StudioStore.self) private var studio
    @State private var size: Int?
    var body: some View {
        SettingsSection("SOMNIS Studio · 本机") {
            LabeledContent("本地项目", value: studio.projects.count.formatted())
            LabeledContent("常用提示词", value: studio.prompts.count.formatted())
            if let size { LabeledContent("项目索引", value: ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
            SettingsNote("此处统计 Studio 自己的索引文件。Codex 历史、项目文件和生成资源分开存储。")
            Button("在 Finder 中查看") { NSWorkspace.shared.open(studio.dataDirectory) }
        }.task {
            let index = studio.dataDirectory.appendingPathComponent("workspace.json")
            size = await Task.detached { try? index.resourceValues(forKeys: [.fileSizeKey]).fileSize }.value
        }
    }
}

private struct ServerSettings: View {
    @Environment(StudioStore.self) private var studio
    @AppStorage("codexPath") private var path = ""
    var body: some View {
        SettingsSection("Codex App Server") {
            LabeledContent("状态", value: studio.connecting ? "正在连接…" : studio.connected ?
                studio.client.userAgent.components(separatedBy: " ").first ?? "已连接" : "未连接")
            LabeledContent("可见模型") {
                Text(studio.models.count.formatted())
                Button("刷新") { Task { await studio.refreshModels() } }
                    .disabled(studio.refreshingModels || !studio.connected)
            }
            if let error = studio.modelError { SettingsNote(error) }
            if case .failed(let message) = studio.state { SettingsNote(message) }
            if !studio.client.executable.isEmpty {
                LabeledContent("可执行文件") {
                    Text(studio.client.executable).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                }
            }
            HStack {
                TextField("指定路径", text: $path, prompt: Text("自动查找"))
                Button("选择…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = false
                    if panel.runModal() == .OK, let url = panel.url { path = url.path }
                }
                if !path.isEmpty { Button("自动查找") { path = "" } }
            }
            HStack {
                Button("应用并重新连接") { Task { await studio.connect() } }
                if !studio.disabledMCP.isEmpty {
                    Button("恢复已停用的 MCP 并重连") {
                        studio.disabledMCP = []
                        Task { await studio.connect() }
                    }
                }
            }.disabled(studio.connecting || !studio.running.isEmpty)
            SettingsNote("新任务默认使用项目沙箱。仅在会话内明确确认 YOLO 后才会跳过沙箱和命令审批。完全访问不会保存或传给其他会话。")
        }
    }
}
