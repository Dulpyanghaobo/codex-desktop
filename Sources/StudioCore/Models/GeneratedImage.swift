import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The two Codex versions can return inline bytes, a saved image, or only an opaque file ID.
/// Never interpret a file ID as a path or fetch a remote URL from a transcript.
public struct GeneratedImage: Sendable, Equatable {
    private let result: String?
    private let savedPath: String?
    public let fileID: String?
    public let revisedPrompt: String?
    private static let maxBytes = 32 * 1024 * 1024

    init(_ raw: JSON) {
        result = raw["result"].string
        savedPath = raw["savedPath"].string
        fileID = raw["fileId"].string
        revisedPrompt = raw["revisedPrompt"].string
    }

    public struct Preview: Sendable {
        public let data: Data
        public let type: UTType
        public let thumbnail: CGImage
        public let width: Int
        public let height: Int

        public func referenceInput() async throws -> JSON {
            guard data.count <= ProjectFiles.imageInputLimit, let mime = type.preferredMIMEType else {
                throw StudioError("此图片超过 20 MiB 或不支持作为参考图。")
            }
            return await Task.detached(priority: .userInitiated) { [data] in
                .object(["type": "image", "url": .string("data:" + mime + ";base64," + data.base64EncodedString())])
            }.value
        }
    }

    public func preview(in root: URL, thread: String, size: Int = 960) async throws -> Preview {
        let task = Task.detached(priority: .userInitiated) {
            let bytes = try bytes(in: root, thread: thread)
            try Task.checkCancellation()
            return try Self.decode(bytes, size: size)
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    /// AppKit screenshots can be TIFF. Encode those as PNG in memory and leave
    /// the project and system clipboard unchanged.
    public static func pastedPreview(_ data: Data) async throws -> Preview {
        try await Task.detached(priority: .userInitiated) {
            guard data.count <= 80 * 1024 * 1024,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let id = CGImageSourceGetType(source) as String?, let type = UTType(id) else {
                throw StudioError("剪贴板图片过大或无法读取。")
            }
            if type != .tiff {
                guard data.count <= ProjectFiles.imageInputLimit else { throw StudioError("参考图不能超过 20 MiB。") }
                return try decode(data, size: 128)
            }
            let png = NSMutableData()
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int, (1...16384).contains(width),
                  let height = properties[kCGImagePropertyPixelHeight] as? Int, (1...16384).contains(height),
                  width * height <= 24_000_000,
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let target = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else {
                throw StudioError("无法转换剪贴板图片，请先缩小图片后重试。")
            }
            CGImageDestinationAddImage(target, image, nil)
            guard CGImageDestinationFinalize(target), png.length <= ProjectFiles.imageInputLimit else {
                throw StudioError("转换后参考图超过 20 MiB，请先缩小图片。")
            }
            return try decode(png as Data, size: 128)
        }.value
    }

    static func decode(_ data: Data, size: Int) throws -> Preview {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceCreateThumbnailWithTransform: true,
                                       kCGImageSourceThumbnailMaxPixelSize: max(1, min(size, 4096)),
                                       kCGImageSourceShouldCacheImmediately: true]
        guard data.count <= maxBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source) as String?, let type = UTType(identifier),
              [UTType.png, .jpeg, .webP].contains(type),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? Int, w > 0, w <= 16_384,
              let h = properties[kCGImagePropertyPixelHeight] as? Int, h > 0, h <= 16_384, w * h <= 64_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw StudioError("Codex 的图片数据损坏、格式不受支持或超出预览上限。")
        }
        return Preview(data: data, type: type, thumbnail: image, width: w, height: h)
    }

    private func bytes(in root: URL, thread: String) throws -> Data {
        if let result, !result.isEmpty, result.utf8.count <= (Self.maxBytes + 2) / 3 * 4,
           let data = Data(base64Encoded: result), !data.isEmpty, data.count <= Self.maxBytes { return data }
        guard let savedPath, savedPath.hasPrefix("/"), !savedPath.utf8.contains(0) else {
            throw StudioError(fileID == nil ? "Codex 没有返回可预览的图片。" : "Codex 只返回图片编号，暂时无法读取原图。")
        }
        let url = URL(fileURLWithPath: savedPath)
        let home = FileManager.default.homeDirectoryForCurrentUser
        let imageDirectory = home.appendingPathComponent(".codex/generated_images", isDirectory: true)
        let file = try Self.checkedURL(url, in: root, imageDirectory: imageDirectory, thread: thread)
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let bytes = try handle.read(upToCount: Self.maxBytes + 1) ?? Data()
        guard bytes.count <= Self.maxBytes else { throw StudioError("图片超过 32 MiB，无法预览。") }
        return bytes
    }

    static func checkedURL(_ url: URL, in root: URL, imageDirectory: URL, thread: String) throws -> URL {
        guard ProjectEntry.kind(url) == .image, !ProjectScope.isPrivate(url.lastPathComponent),
              !url.pathComponents.contains("..") else { throw StudioError("无效的图片路径。") }
        if url.path.hasPrefix(root.path + "/") { return try ProjectFiles.validate(url, in: root) }
        guard !thread.isEmpty, thread.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) }),
              url.deletingLastPathComponent().path == imageDirectory.appendingPathComponent(thread).path,
              try ProjectScope.canonical(url).path == url.path,
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw StudioError("已阻止读取当前项目与本会话生成目录之外的图片。")
        }
        return url
    }
}
