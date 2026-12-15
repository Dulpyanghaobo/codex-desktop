import Foundation
import Security

/// Resolve a real binary without running login shell files or executing anything in a project.
public struct CodexInstallation: Sendable {
    public let executable: URL
    public let searchPath: String

    /// Only the active package is considered. Never enumerate or run arbitrary downloads.
    static func managedRuntime(home: URL) -> URL? {
        let root = home.appendingPathComponent(".codex/packages/app-server-daemon")
        let file = root.appendingPathComponent("current/bin/codex").resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.appendingPathComponent("releases").resolvingSymlinksInPath().path + "/"),
              file.lastPathComponent == "codex", FileManager.default.isExecutableFile(atPath: file.path) else { return nil }
        var binary: SecStaticCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags(rawValue: 0)
        let rule = #"anchor apple generic and identifier "codex" and certificate leaf[subject.OU] = "2DC432GLL2""#
        guard SecStaticCodeCreateWithPath(file as CFURL, flags, &binary) == errSecSuccess, let binary,
              SecRequirementCreateWithString(rule as CFString, flags, &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCheckValidity(binary, flags, requirement) == errSecSuccess else { return nil }
        return file
    }

    static func version(of path: URL) -> [Int]? {
        let component = path.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
        let pieces = component.prefix { $0.isNumber || $0 == "." }.split(separator: ".").compactMap { Int($0) }
        return pieces.count == 3 ? pieces : nil
    }

    public static func find(override: String = "", home: URL = FileManager.default.homeDirectoryForCurrentUser,
                            path: String = ProcessInfo.processInfo.environment["PATH"] ?? "") throws -> Self {
        let fm = FileManager.default
        let nvm = home.appendingPathComponent(".nvm/versions/node")
        let nodeDirs = ((try? fm.contentsOfDirectory(at: nvm, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("v") }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending }
            .map { $0.appendingPathComponent("bin").path }
        let preferred = ["/opt/homebrew/bin", "/usr/local/bin", home.path + "/.local/bin",
                         home.path + "/.volta/bin", home.path + "/.bun/bin", "/opt/local/bin",
                         "/Applications/Codex.app/Contents/Resources"]
        let inherited = path.split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        let candidates = preferred + nodeDirs + inherited + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let custom = (override.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        var paths = custom.isEmpty ? candidates.map { $0 + "/codex" } : [custom]
        if custom.isEmpty, let package = managedRuntime(home: home), let packaged = version(of: package) {
            let first = paths.first(where: { fm.isExecutableFile(atPath: $0) })
            let installed = first.flatMap { version(of: URL(fileURLWithPath: $0).resolvingSymlinksInPath()) }
            if installed.map({ $0.lexicographicallyPrecedes(packaged) }) ?? true {
                paths.insert(package.path, at: 0)
            }
        }
        for file in paths where file.hasPrefix("/") && fm.isExecutableFile(atPath: file) {
            var directory: ObjCBool = false
            guard fm.fileExists(atPath: file, isDirectory: &directory), !directory.boolValue else { continue }
            let launcher = URL(fileURLWithPath: file)
            let resolved = launcher.resolvingSymlinksInPath()
            var binary = resolved
            // npm's JS launcher otherwise leaves a second child to manage on forced termination.
            if resolved.lastPathComponent == "codex.js" {
                #if arch(arm64)
                let variant = "arm64", triple = "aarch64"
                #else
                let variant = "x64", triple = "x86_64"
                #endif
                let root = resolved.deletingLastPathComponent().deletingLastPathComponent()
                let native = root.appendingPathComponent("node_modules/@openai/codex-darwin-\(variant)/vendor/\(triple)-apple-darwin/bin/codex")
                if fm.isExecutableFile(atPath: native.path) { binary = native }
            }
            var seen = Set<String>()
            let dirs = [launcher.deletingLastPathComponent().path, binary.deletingLastPathComponent().path]
                + candidates
            return Self(executable: binary, searchPath: dirs.filter { !$0.contains(":") && seen.insert($0).inserted }.joined(separator: ":"))
        }
        throw StudioError(custom.isEmpty ? "找不到 Codex CLI，请在设置中选择已安装的 codex。" : "指定的 Codex 路径无效或不可执行。")
    }
}
