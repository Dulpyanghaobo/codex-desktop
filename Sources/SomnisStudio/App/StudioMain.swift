import AppKit
import SwiftUI
import UserNotifications
import StudioCore

@main @MainActor struct StudioMain: App {
    @NSApplicationDelegateAdaptor(ApplicationDelegate.self) private var delegate
    @State private var studio = StudioStore()
    @Environment(\.openWindow) private var openWindow
    @AppStorage("appearance") private var appearance = "system"

    var body: some Scene {
        Window("SOMNIS Studio", id: "studio") {
            StudioWindow()
                .environment(studio)
                .onOpenURL { folder in
                    guard folder.isFileURL, (folder.host ?? "").isEmpty else { return }
                    studio.addProject(folder)
                }
                .preferredColorScheme(appearance == "system" ? nil : appearance == "dark" ? .dark : .light)
                .frame(minWidth: 820, minHeight: 560)
                .task {
                    delegate.studio = studio
                    delegate.reopen = { openWindow(id: "studio") }
                    await studio.start()
                    #if STUDIO_UI_TESTING
                    WindowTestDriver.attach(studio)
                    #endif
                }
        }
        .defaultSize(width: 1230, height: 805)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新建任务") { studio.newTask() }.keyboardShortcut("n")
                Button("添加项目…") { studio.pickProject() }.keyboardShortcut("o")
            }
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { studio.openSettings(studio.settingsPage) }.keyboardShortcut(",")
                Button("账户用量与额度") { studio.openSettings() }
                    .keyboardShortcut("u", modifiers: [.command, .shift])
            }
            CommandMenu("任务") {
                Button("聚焦输入框") { studio.closeSettings() }.keyboardShortcut("l")
                    .disabled(studio.selected == nil)
                Button("搜索会话") { studio.settingsOpen = false; studio.searchRequest += 1 }.keyboardShortcut("f", modifiers: [.command, .shift])
                    .disabled(studio.projects.isEmpty)
                Button("停止当前任务") {
                    if let session = studio.selected { studio.stop(session) }
                }.keyboardShortcut(".").disabled(studio.selected?.busy != true)
                Divider()
                ForEach([ComposerAction.image, .goal, .plan]) { action in
                    Button(action.title) {
                        if let session = studio.selected { studio.perform(action, in: session) }
                    }.disabled(studio.selected == nil || studio.selected?.starting == true)
                }
                Divider()
                Button("添加图片或文件…") {
                    if let session = studio.selected { studio.perform(.attach, in: session) }
                }.keyboardShortcut("o", modifiers: [.command, .shift]).disabled(studio.selected == nil)
                Button("粘贴图片") {
                    if let session = studio.selected { studio.perform(.paste, in: session) }
                }.keyboardShortcut("v", modifiers: [.command, .option]).disabled(studio.selected == nil)
                Button("引用项目文件…") {
                    if let session = studio.selected { studio.perform(.files, in: session) }
                }.keyboardShortcut("p", modifiers: [.command, .shift]).disabled(studio.selected == nil)
                Button("Skills、MCP 和常用提示词…") { studio.library = .skills }
                    .keyboardShortcut("k").disabled(studio.selected == nil)
                Divider()
                Button("分支与 Worktree…") { studio.gitOpen = true }
                    .keyboardShortcut("b", modifiers: [.command, .option])
                    .disabled(studio.selected.map { !studio.canIsolate($0) } ?? true)
                Button("显示或隐藏开发详情") { studio.settingsOpen = false; studio.inspectorOpen.toggle() }
                    .keyboardShortcut("i", modifiers: [.command, .option]).disabled(studio.selected == nil)
                if studio.settingsOpen {
                    Button("刷新账户用量") { studio.refreshUsage(activity: true) }
                        .keyboardShortcut("r").disabled(!studio.canReadAccount)
                } else {
                    Button("刷新项目") {
                        if let space = studio.project { Task { await studio.refresh(space) } }
                        studio.refreshRequest += 1
                    }.keyboardShortcut("r").disabled(studio.project == nil)
                }
            }
            SidebarCommands()
        }
    }
}

@MainActor final class ApplicationDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    weak var studio: StudioStore?
    var reopen: (() -> Void)?
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        NSApp.setActivationPolicy(.regular)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if studio?.settingsOpen == false { studio?.selected?.unread = false }
        studio?.refreshBadge()
        if let studio {
            studio.refreshUsage(ifOlderThan: 120, activity: studio.settingsOpen && studio.settingsPage == .usage)
            Task { await studio.refreshModels(ifOlderThan: 300) }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let thread = response.notification.request.content.userInfo["thread"] as? String
        await MainActor.run {
            if let thread, let session = studio?.sessions.first(where: { $0.threadID == thread }) {
                studio?.settingsOpen = false
                studio?.select(session)
            }
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let studio else { return .terminateNow }
        if studio.closing { return .terminateLater }
        if !studio.running.isEmpty {
            let confirm = NSAlert()
            confirm.messageText = "停止正在运行的任务并退出？"
            confirm.informativeText = "将中断 \(studio.running.count) 个任务，保留已有文件修改和本地对话历史。"
            confirm.addButton(withTitle: "继续使用")
            confirm.addButton(withTitle: "停止并退出")
            guard confirm.runModal() == .alertSecondButtonReturn else {
                if let window = sender.windows.first(where: { $0.canBecomeMain }) { window.makeKeyAndOrderFront(nil) }
                else { DispatchQueue.main.async { [weak self] in self?.reopen?() } }
                return .terminateCancel
            }
        }
        studio.shutdown {
            RunLoop.main.perform(inModes: [.modalPanel, .common, .default]) {
                MainActor.assumeIsolated { NSApp.reply(toApplicationShouldTerminate: true) }
            }
        }
        return .terminateLater
    }
}
