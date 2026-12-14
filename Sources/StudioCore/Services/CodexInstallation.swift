import Foundation

/// Resolve a real binary without running login shell files or executing anything in a project.
public struct CodexInstallation: Sendable {
    public let executable: URL
    public let searchPath: String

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
        let paths = custom.isEmpty ? candidates.map { $0 + "/codex" } : [custom]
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
