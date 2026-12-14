import Darwin
import Foundation

/// Never use a bare string prefix for a project boundary, nor follow a link outside it.
public enum ProjectScope {
    public static func canonical(_ url: URL) throws -> URL {
        guard url.isFileURL, !url.path.utf8.contains(0), let resolved = realpath(url.path, nil) else {
            throw StudioError("路径不存在或无法访问。")
        }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved))
    }

    public static func matches(_ path: String?, _ url: URL) -> Bool {
        guard let path, path.hasPrefix("/"), !path.utf8.contains(0),
              let root = try? canonical(url), let other = try? canonical(URL(fileURLWithPath: path)) else { return false }
        return root.path == other.path
    }

    public static func directory(_ url: URL) throws -> URL {
        let directory = try canonical(url)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard directory.path != "/", directory.path != home,
              (try directory.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true else {
            throw StudioError("请选择具体项目文件夹，不能使用整块磁盘或个人主目录。")
        }
        guard !directory.pathComponents.contains(where: isPrivate),
              !directory.path.hasPrefix(home + "/Library/Keychains"),
              !directory.path.hasPrefix(home + "/Library/Mail/") else {
            throw StudioError("该路径包含凭证或私有配置目录，请选择其他项目。")
        }
        return directory
    }

    public static func relative(_ item: URL, in root: URL) throws -> String {
        let base = try canonical(root).path + "/"
        let file = try canonical(item).path
        guard file.hasPrefix(base) else { throw StudioError("仅可访问当前项目内的文件。") }
        let relative = String(file.dropFirst(base.count))
        guard !relative.split(separator: "/").contains(where: { isPrivate(String($0)) }) else {
            throw StudioError("已跳过凭证或私有配置文件。")
        }
        return relative
    }

    public static func isPrivate(_ name: String) -> Bool {
        let lower = name.lowercased()
        return [".git", ".ssh", ".gnupg", ".aws", ".azure", ".codex", ".kube", ".npmrc",
                ".netrc", ".docker", "auth.json", "credentials", "credentials.json", "id_rsa",
                "id_ed25519", ".env"].contains(lower)
            || lower.hasPrefix(".env.") || [".key", ".p12", ".pfx", ".pem", ".mobileprovision"].contains(where: lower.hasSuffix)
    }
}
