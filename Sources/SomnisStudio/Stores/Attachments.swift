import AppKit
import StudioCore

extension StudioStore {
    func pasteImage(_ session: ChatSession, from pasteboard: NSPasteboard = .general) {
        guard !session.starting, !session.preparingImage, selected === session else { return }
        guard session.attachments.count < 12 else { session.error = "每次最多添加 12 个附件。"; return }
        let types: [NSPasteboard.PasteboardType] = [.png, .init("public.jpeg"), .init("org.webmproject.webp"), .tiff]
        guard let type = pasteboard.availableType(from: types), let bytes = pasteboard.data(forType: type) else {
            session.error = "剪贴板里没有图片。可以复制截图，或选择「添加图片或文件」。"
            return
        }
        session.preparingImage = true
        Task {
            defer { session.preparingImage = false }
            do {
                let image = try await GeneratedImage.pastedPreview(bytes)
                session.error = nil
                session.referenceImage = image
                if selected === session { focusRequest += 1 }
            } catch { session.error = error.localizedDescription }
        }
    }

    func preview(_ link: URL) {
        guard let session = selected else { return }
        do {
            let target = try ProjectFiles.linkedFile(link, in: session.root)
            session.previewFile = ProjectEntry(url: target, directory: false)
            inspectorSection = .files
            inspectorOpen = true
            refreshRequest += 1
        } catch { banner = error.localizedDescription }
    }

    func pickFiles(_ session: ChatSession) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = session.root
        panel.prompt = "添加附件"
        if panel.runModal() == .OK { attach(panel.urls, to: session) }
    }

    func attach(_ urls: [URL], to session: ChatSession) {
        guard !session.starting else { return }
        var outside: [URL] = []
        for url in urls where url.isFileURL {
            do {
                let file = try ProjectScope.canonical(url)
                let components = file.pathComponents
                guard !components.contains(where: ProjectScope.isPrivate) else { throw StudioError("已跳过私有文件。") }
                let props = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard props.isRegularFile == true else { throw StudioError("请拖入普通文件，或按 ⌘O 添加项目。") }
                guard session.attachments.count + outside.count + (session.referenceImage == nil ? 0 : 1) < 12 else {
                    throw StudioError("每次最多添加 12 个附件。")
                }
                if ProjectEntry.kind(file) == .image && (props.fileSize ?? Int.max) > ProjectFiles.imageInputLimit {
                    throw StudioError("图片超过 20 MiB，请先缩小后再添加。")
                }
                if file.path.hasPrefix(session.root.path + "/") {
                    let allowed = try ProjectFiles.validate(file, in: session.root)
                    if !session.attachments.contains(allowed) { session.attachments.append(allowed) }
                } else {
                    guard (props.fileSize ?? Int.max) < 50 * 1024 * 1024 else { throw StudioError("外部附件过大，未复制。") }
                    outside.append(file)
                }
            } catch { session.error = error.localizedDescription }
        }
        if !outside.isEmpty {
            let confirm = NSAlert()
            confirm.messageText = "将外部附件复制到当前项目？"
            confirm.informativeText = "确认这些文件不包含凭证或其他敏感信息。副本会保存在项目的 StudioAttachments 文件夹，可能出现在 Git 中。发送时图片将作为模型输入，其他文件会以相对路径引用。\n\n" + outside.map(\.path).joined(separator: "\n")
            confirm.addButton(withTitle: "取消")
            confirm.addButton(withTitle: "复制并添加")
            if confirm.runModal() == .alertSecondButtonReturn {
                do {
                    let folder = session.root.appendingPathComponent("StudioAttachments", isDirectory: true)
                    guard try ProjectScope.directory(session.root).path == session.root.path else {
                        throw StudioError("项目目录已改变。")
                    }
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    guard try ProjectScope.directory(folder).path == folder.path else { throw StudioError("附件目录不是项目内的普通目录。") }
                    for original in outside {
                        guard try ProjectScope.canonical(original).path == original.path else {
                            throw StudioError("文件位置已改变，请重新添加。")
                        }
                        var destination = folder.appendingPathComponent(original.lastPathComponent)
                        if FileManager.default.fileExists(atPath: destination.path) {
                            destination = folder.appendingPathComponent(UUID().uuidString.prefix(6) + "-" + original.lastPathComponent)
                        }
                        try FileManager.default.copyItem(at: original, to: destination)
                        session.attachments.append(try ProjectFiles.validate(destination, in: session.root))
                    }
                } catch { session.error = error.localizedDescription }
            }
        }
        focusRequest += 1
    }
}
