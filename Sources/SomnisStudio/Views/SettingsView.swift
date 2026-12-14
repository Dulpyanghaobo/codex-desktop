import SwiftUI
import StudioCore

struct SettingsView: View {
    @Environment(StudioStore.self) private var studio
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("codexPath") private var path = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("设置").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(20)
            Divider()
            Form {
                Section("通用") {
                    Picker("外观", selection: $appearance) {
                        Text("跟随系统").tag("system")
                        Text("浅色").tag("light")
                        Text("深色").tag("dark")
                    }.pickerStyle(.segmented)
                    Toggle("任务完成通知", isOn: Binding(get: { studio.notificationsEnabled },
                        set: { value in Task { await studio.enableNotifications(value) } }))
                }
                Section("Codex App Server") {
                    LabeledContent("账户", value: studio.auth?.type == "chatgpt" ? "ChatGPT" : studio.auth?.type ?? "未登录")
                    LabeledContent("可见模型", value: "\(studio.models.count)")
                    LabeledContent("进程", value: studio.connected ? studio.client.userAgent.components(separatedBy: " ").first ?? "已连接" : "未连接")
                    LabeledContent("可执行文件") {
                        Text(studio.client.executable).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                    }
                    HStack {
                        TextField("指定路径", text: $path, prompt: Text("自动查找"))
                        Button("选择…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = false
                            if panel.runModal() == .OK, let url = panel.url { path = url.path }
                        }
                    }
                    Button("应用并重新连接") { Task { await studio.connect() } }
                        .disabled(studio.connecting || !studio.running.isEmpty)
                    if !studio.disabledMCP.isEmpty {
                        Button("移除 Studio 的 MCP 停用设置并重连") {
                            studio.disabledMCP = []
                            Task { await studio.connect() }
                        }.disabled(studio.connecting || !studio.running.isEmpty)
                    }
                }
                Section("权限") {
                    Text("沿用本机 Codex 登录。新任务默认允许项目内编辑，其他来源的会话默认只读。命令只可访问项目和必要的开发工具。额外授权需逐次确认。Studio 不会写入 Codex 配置或保存登录凭证。")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }.formStyle(.grouped)
        }.frame(width: 525, height: 560)
    }
}
