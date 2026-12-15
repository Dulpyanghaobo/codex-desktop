#if STUDIO_UI_TESTING
import AppKit
import ScreenCaptureKit
import StudioCore

/// Only compiled into the separate QA bundle. Reads explicit local commands on stdin.
/// There is no socket, fake transcript, recorded response, or implicit approval.
@MainActor enum WindowTestDriver {
    private static var installed = false

    static func attach(_ studio: StudioStore) {
        guard !installed, ProcessInfo.processInfo.environment["SOMNIS_QA_SHOTS"] != nil else { return }
        installed = true
        print("QA ready · \(studio.state) · models \(studio.models.count) · pid \(ProcessInfo.processInfo.processIdentifier)")
        fflush(stdout)
        DispatchQueue.global(qos: .utility).async {
            while let line = readLine() {
                Task { @MainActor in
                    do { try await execute(line, studio: studio) }
                    catch { print("QA error · \(error.localizedDescription)") }
                    fflush(stdout)
                }
            }
        }
    }

    static func execute(_ line: String, studio: StudioStore) async throws {
        let fields = line.split(separator: " ", maxSplits: 1).map(String.init)
        let argument = fields.count > 1 ? fields[1] : ""
        guard let cmd = fields.first else { return }
        if cmd == "quit" { NSApp.terminate(nil); return }
        if cmd == "windows" {
            for w in NSApp.windows {
                print("QA window", type(of: w), w.frame.size, w.isVisible, w.canBecomeMain, w.isMiniaturized, w.attachedSheet != nil)
            }
            return
        }
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain || $0.attachedSheet != nil })
            ?? NSApp.windows.first(where: { $0.contentView != nil && $0.frame.width > 800 && $0.styleMask.contains(.titled) }) else {
            throw StudioError("没有测试窗口")
        }
        let session = studio.selected
        switch cmd {
        case "shot", "retina":
            try await Task.sleep(for: .milliseconds(350))
            guard let base = ProcessInfo.processInfo.environment["SOMNIS_QA_SHOTS"],
                  !argument.isEmpty, argument.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { return }
            let output = URL(fileURLWithPath: base).appendingPathComponent(argument + ".png")
            try await snapshot(window, file: output, scale: cmd == "retina" ? 2 : 1)
        case "add", "check-panel":
            let folder = try ProjectScope.directory(URL(fileURLWithPath: argument))
            let temp = try ProjectScope.canonical(FileManager.default.temporaryDirectory)
            guard folder.path.hasPrefix(temp.path + "/Somnis") else { throw StudioError("QA 仅使用独立临时项目") }
            if cmd == "check-panel" {
                guard !window.isMiniaturized, window.isVisible, window.attachedSheet == nil,
                      session == nil || (session?.draft.isEmpty == true && session?.attachments.isEmpty == true),
                      studio.running.isEmpty else { throw StudioError("请先恢复窗口并结束测试任务") }
                let panel = NSOpenPanel()
                panel.directoryURL = folder
                studio.showProjectPanel(panel)
                try await Task.sleep(for: .milliseconds(1700))
                guard ProjectScope.matches(panel.directoryURL?.path, folder),
                      panel.urls.allSatisfy({ ProjectScope.matches($0.path, folder) }) else {
                    panel.cancel(nil)
                    throw StudioError("目录选择未匹配测试项目")
                }
                // NSOpenPanel is a remote system view. Leave confirmation to the user.
                let shown = panel.isVisible && panel.canChooseDirectories && !panel.canChooseFiles
                panel.cancel(nil)
                guard shown else { throw StudioError("系统选择面板未显示") }
                print("QA native panel shown at fixture, then cancelled")
            } else { studio.addProject(folder) }
        case "new": studio.newTask()
        case "features":
            print("QA features", studio.features, "models", studio.models.map(\.id),
                  "model", session?.modelID ?? "-", "mode", session?.mode.rawValue ?? "-",
                  "access", session?.access.rawValue ?? "-", "account", studio.auth?.type ?? "-",
                  studio.client.userAgent.components(separatedBy: " ").first ?? "-")
        case "images":
            guard let session, let thread = session.threadID else { return }
            for item in session.transcript.items where item.kind == .image {
                if let image = item.image {
                    let value = try await image.preview(in: session.root, thread: thread)
                    print("QA generated image", item.status, value.width, value.height, value.type, value.data.count)
                }
            }
        case "select":
            if let i = Int(argument), studio.sessions.indices.contains(i) { studio.select(studio.sessions[i]) }
        case "model":
            if let session, let i = Int(argument), studio.models.indices.contains(i) {
                studio.choose(model: studio.models[i], in: session)
            }
        case "effort":
            if let session, studio.model(for: session)?.efforts.contains(argument) == true { session.effort = argument }
        case "draft": session?.draft = argument
        case "type":
            let popover = window.childWindows?.first { $0.isVisible && $0.firstResponder is NSTextView }
            guard let editor = (window.attachedSheet ?? popover ?? NSApp.keyWindow ?? window).firstResponder as? NSTextView else {
                throw StudioError("请先选择输入区域")
            }
            editor.insertText(argument, replacementRange: editor.selectedRange())
        case "send": studio.submit()
        case "stop": if let session { studio.stop(session) }
        case "panel":
            if let section = InspectorSection(rawValue: argument) {
                studio.inspectorSection = section
                studio.inspectorOpen = true
            } else { studio.inspectorOpen = false }
        case "style": studio.preferences.set(argument, forKey: "appearance")
        case "settings":
            if let page = SettingsPage(rawValue: argument) { studio.openSettings(page) }
            else if studio.settingsOpen { studio.closeSettings() }
            else { studio.openSettings() }
        case "privacy": studio.preferences.set(argument == "on", forKey: "hideUsage")
        case "archive-fixture":
            // Restricted to explicitly designated, isolated test projects.
            guard let session, let expected = ProcessInfo.processInfo.environment["SOMNIS_QA_ARCHIVE_ROOT"],
                  let id = session.threadID, studio.canArchive(session),
                  try ProjectScope.canonical(URL(fileURLWithPath: expected)) == session.root,
                  session.root.path.hasPrefix(try ProjectScope.canonical(FileManager.default.temporaryDirectory).path + "/Somnis")
            else { throw StudioError("请选择独立测试会话") }
            await studio.archive(session)
            print("QA archived", studio.sessionsByThread[id] == nil)
        case "shortcut":
            let key: (UInt16, String, NSEvent.ModifierFlags)
            switch argument {
            case "usage": key = (32, "u", [.command, .shift])
            case "settings": key = (43, ",", .command)
            case "refresh": key = (15, "r", .command)
            case "escape": key = (53, "\u{1b}", [])
            default: throw StudioError("未知快捷键")
            }
            sendKey(to: window, modifiers: key.2, text: key.1, code: key.0)
        case "usage-info":
            let usage = studio.usage
            print("QA usage", studio.settingsOpen ? studio.settingsPage.rawValue : "closed",
                  "pools", usage.quota.value?.pools.count ?? -1, "windows", usage.quota.value?.main?.windows.count ?? -1,
                  "credits", usage.quota.value?.balance != nil, "days", usage.activity.value?.days.count ?? -1,
                  "failed", usage.quota.failed, usage.activity.failed, "loading", usage.quota.loading, usage.activity.loading)
        case "activate":
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        case "library": studio.library = LibraryTab(rawValue: argument)
        case "repo": studio.gitOpen.toggle()
        case "attach":
            if let session {
                let file = try ProjectFiles.validate(session.root.appendingPathComponent(argument), in: session.root)
                studio.attach([file], to: session)
            }
        case "rename":
            if let session { await studio.rename(session, to: argument) }
        case "readonly": session?.access = .readOnly
        case "workspace": session?.access = .workspace
        case "goal-info":
            print("QA goal", session?.goal?.status ?? "none", session?.goal?.budget ?? -1, session?.access.title ?? "")
        case "draft-info":
            print("QA input", session?.draft.count ?? 0, "lines", session?.draft.components(separatedBy: "\n").count ?? 0)
        case "scroll-info":
            @MainActor func visit(_ view: NSView) {
                if let scroll = view as? NSScrollView, let doc = scroll.documentView {
                    print("QA scroll", scroll.frame.size, doc.frame, scroll.documentVisibleRect, doc.isFlipped)
                }
                for child in view.subviews { visit(child) }
            }
            if let view = window.contentView { visit(view) }
        case "reconnect": await studio.connect()
        case "quit-confirm", "close-cancel":
            let choice = cmd == "close-cancel" ? "继续使用" : "停止并退出"
            let timer = Timer(timeInterval: 0.5, repeats: false) { _ in
                MainActor.assumeIsolated {
                    guard let modal = NSApp.modalWindow, let view = modal.contentView else { return }
                    @MainActor func press(_ node: NSView) {
                        if let button = node as? NSButton, button.title == choice {
                            button.performClick(nil)
                            return
                        }
                        for child in node.subviews { press(child) }
                    }
                    press(view)
                }
            }
            RunLoop.main.add(timer, forMode: .modalPanel)
            if cmd == "close-cancel" { window.performClose(nil) }
            else { NSApp.terminate(nil) }
        case "size":
            let parts = argument.split(separator: " ").compactMap { Double($0) }
            if parts.count == 2 {
                window.setFrame(NSRect(x: 50, y: 75, width: parts[0], height: parts[1]), display: true)
                window.center()
            }
        case "click", "popover":
            let parts = argument.split(separator: " ").compactMap { Double($0) }
            guard parts.count == 2 else { return }
            let target: NSWindow
            if cmd == "popover" {
                guard let child = window.childWindows?.first(where: { $0.isVisible && $0.frame.width > 160 }) else {
                    throw StudioError("未找到弹出窗口")
                }
                target = child
            } else { target = window.attachedSheet ?? window }
            let pos = CGPoint(x: parts[0], y: target.frame.height - parts[1])
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: pos, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: target.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
        case "enter":
            let modifiers: NSEvent.ModifierFlags = argument == "shift" ? .shift : argument == "cmd" ? .command : []
            let popover = window.childWindows?.first { $0.isVisible && $0.firstResponder is NSTextView }
            sendKey(to: window.attachedSheet ?? popover ?? window, modifiers: modifiers, text: "\r", code: 36)
        case "info":
            print("QA window \(window.frame.size) · \(studio.state) · PID \(studio.client.pid ?? -1) · \(studio.sessions.count) sessions · \(studio.running.count) active")
            print("QA controls", "promptCount", studio.prompts.count, "sheet", window.attachedSheet?.frame.size ?? .zero, "disabled", studio.disabledMCP.count)
            for child in window.childWindows ?? [] where child.isVisible { print("child", child.frame.size) }
            for (i, s) in studio.sessions.enumerated() {
                print(i, s === session ? "*" : "-", s.root.lastPathComponent, s.modelID, s.effort, s.status, "items", s.transcript.items.count, "draft", s.draft.count, "approvals", s.approvals.count, "goals", s.supportsGoals, "attachments", s.attachments.count, "skill", s.skill != nil, s.error ?? "")
                if let pending = s.approvals.first {
                    print(pending.title, pending.details)
                    if pending.isPatch { print(s.transcript.items.last(where: { $0.itemID == pending.itemID })?.detail ?? "") }
                }
            }
        default: throw StudioError("未知命令")
        }
        print("QA · \(cmd) done")
    }

    private static func sendKey(to window: NSWindow, modifiers: NSEvent.ModifierFlags, text: String, code: UInt16) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let key = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                         context: nil, characters: text, charactersIgnoringModifiers: text,
                                         isARepeat: false, keyCode: code) { NSApp.postEvent(key, atStart: false) }
        }
    }

    static func snapshot(_ window: NSWindow, file: URL, scale: Int) async throws {
        window.displayIfNeeded()
        if #available(macOS 14.4, *) {
            do {
                let content = try await SCShareableContent.currentProcess
                if let own = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) &&
                    $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier }) {
                    let filter = SCContentFilter(desktopIndependentWindow: own)
                    let config = SCStreamConfiguration()
                    config.showsCursor = false
                    config.ignoreShadowsSingleWindow = true
                    config.includeChildWindows = true
                    let factor = min(scale, max(1, Int(filter.pointPixelScale)))
                    config.width = Int(window.frame.width) * factor
                    config.height = Int(window.frame.height) * factor
                    let cg = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    let rep = NSBitmapImageRep(cgImage: cg)
                    try rep.representation(using: .png, properties: [:])?.write(to: file)
                    print("Window capture \(file.lastPathComponent) \(cg.width) × \(cg.height)")
                    return
                }
            } catch { print("Window capture unavailable, using view cache") }
        }
        guard let view = window.contentView?.superview ?? window.contentView,
              let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw StudioError("无法截取窗口") }
        view.cacheDisplay(in: view.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(to: file)
        print("View cache \(file.lastPathComponent)")
    }
}
#endif
