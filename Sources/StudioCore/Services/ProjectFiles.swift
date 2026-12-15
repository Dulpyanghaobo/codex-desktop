import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct ProjectEntry: Hashable, Identifiable, Sendable {
    public let url: URL
    public let directory: Bool
    public var id: String { url.path }
    public var name: String { url.lastPathComponent }
    public init(url: URL, directory: Bool) { self.url = url; self.directory = directory }
    public var kind: Kind { Self.kind(url) }
    public enum Kind: Sendable { case image, video, html, code }
    public static func kind(_ url: URL) -> Kind {
        switch url.pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "webp", "heic", "gif", "tif", "tiff", "avif", "bmp": .image
        case "mp4", "m4v", "mov": .video
        case "html", "htm": .html
        default: .code
        }
    }
}

public enum ProjectFiles {
    public static let imageInputLimit = 20 * 1024 * 1024

    static func matches(_ results: [JSON], in root: URL) -> [ProjectEntry] {
        var visited = Set<String>()
        return results.prefix(100).compactMap { row -> ProjectEntry? in
            guard row["match_type"] == "file", row["root"].string == root.path,
                  let path = row["path"].string, !path.isEmpty, !path.hasPrefix("/"), !path.utf8.contains(0),
                  !path.split(separator: "/").contains(where: { $0 == ".." || ProjectScope.isPrivate(String($0)) }),
                  visited.insert(path).inserted else { return nil }
            let url = root.appendingPathComponent(path)
            guard let file = try? validate(url, in: root), file.path == url.path else { return nil }
            return ProjectEntry(url: file, directory: false)
        }
    }

    /// Recheck the original selection at submission. A draft can outlive an edit,
    /// a symlink change, a model change or even a branch switch.
    public static func attachmentInput(_ url: URL, in root: URL, acceptsImages: Bool) throws -> JSON {
        let file = try validate(url, in: root)
        guard file.path == url.path else { throw StudioError("附件路径已改变，请重新添加。") }
        let allowed: [String: UTType] = ["png": .png, "jpg": .jpeg, "jpeg": .jpeg, "webp": .webP, "gif": .gif]
        guard let expected = allowed[file.pathExtension.lowercased()] else {
            let name = try ProjectScope.relative(file, in: root)
            return .textInput("项目文件引用（相对路径） " + JSON.string(name).pretty)
        }
        guard acceptsImages else { throw StudioError("所选模型未声明图片输入能力，请更换模型或移除图片。") }
        guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= imageInputLimit else {
            throw StudioError("图片超过 20 MiB，请先缩小后再添加。")
        }
        guard let image = CGImageSourceCreateWithURL(file as CFURL, nil),
              let identifier = CGImageSourceGetType(image) as String?,
              UTType(identifier)?.conforms(to: expected) == true, CGImageSourceGetCount(image) > 0 else {
            throw StudioError("图片格式与扩展名不符或文件已损坏，未发送。")
        }
        return ["type": "localImage", "path": .string(file.path)]
    }

    /// Allow links from the transcript to use relative paths, file URLs, #L42 or :42:1.
    /// Reject network shares, other schemes and traversal before touching the target.
    public static func linkedFile(_ link: URL, in root: URL) throws -> URL {
        guard link.isFileURL || link.scheme == nil, (link.host ?? "").isEmpty,
              let path = URLComponents(url: link, resolvingAgainstBaseURL: false)?.path,
              !path.isEmpty, !path.utf8.contains(0), !path.split(separator: "/").contains("..") else {
            throw StudioError("仅支持当前项目中的文件链接。")
        }
        var name = path
        for _ in 0..<2 {
            guard let colon = name.lastIndex(of: ":"), Int(name[name.index(after: colon)...]) != nil else { break }
            name = String(name[..<colon])
        }
        let absolute = name.hasPrefix("/") ? name : root.appendingPathComponent(name).path
        guard absolute.hasPrefix(root.path + "/") else { throw StudioError("文件链接不在当前项目中。") }
        return try validate(URL(fileURLWithPath: absolute), in: root)
    }

    public static func contents(_ directory: URL, in root: URL, hidden: Bool = false) async throws -> [ProjectEntry] {
        try await Task.detached(priority: .userInitiated) {
            if directory.path != root.path { _ = try ProjectScope.relative(directory, in: root) }
            guard try ProjectScope.directory(root).path == root.path else { throw StudioError("请重新选择项目路径。") }
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
            let contents = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys),
                options: hidden ? [] : .skipsHiddenFiles)
            return contents.compactMap { url -> ProjectEntry? in
                guard !ProjectScope.isPrivate(url.lastPathComponent), let values = try? url.resourceValues(forKeys: keys),
                      values.isSymbolicLink == false, values.isDirectory == true || values.isRegularFile == true else { return nil }
                return ProjectEntry(url: url, directory: values.isDirectory == true)
            }.sorted { a, b in
                if a.directory != b.directory { return a.directory }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }.value
    }

    public static func validate(_ url: URL, in root: URL) throws -> URL {
        guard try ProjectScope.directory(root).path == root.path else { throw StudioError("项目路径已改变。") }
        _ = try ProjectScope.relative(url, in: root)
        let file = try ProjectScope.canonical(url)
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true && values.isSymbolicLink != true else { throw StudioError("请选择普通文件。") }
        return file
    }

    public static func data(_ url: URL, in root: URL, limit: Int) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let file = try validate(url, in: root)
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: limit + 1) ?? Data()
            guard data.count <= limit else { throw StudioError("文件过大，无法在面板中预览。") }
            return data
        }.value
    }

    public static func text(_ url: URL, in root: URL) async throws -> String {
        let data = try await data(url, in: root, limit: 1_048_576)
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
            throw StudioError("该文件无法作为 UTF-8 文本预览。")
        }
        return text
    }
}
