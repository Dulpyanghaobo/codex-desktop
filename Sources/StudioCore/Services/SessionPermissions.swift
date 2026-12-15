import Foundation

/// Named, in-memory profiles are sent only to thread/start or thread/resume.
/// Every client uses new IDs so an existing config layer cannot extend a Studio profile.
struct SessionPermissions: Sendable {
    private let prefix = "somnis-" + UUID().uuidString.lowercased()

    func id(for mode: AccessMode) -> String {
        mode == .fullAccess ? ":danger-full-access" : prefix + "-" + mode.rawValue
    }

    func configuration(executable: String) -> JSON {
        // Avoid the /usr/bin/xcrun shims, which need a writable cache outside the project.
        // Only allow developer-tool installs, not ~/Library/Developer or the user's home.
        let developer = ["/Applications/Xcode.app/Contents/Developer", "/Library/Developer/CommandLineTools"]
            .first { FileManager.default.isExecutableFile(atPath: $0 + "/usr/bin/git") }
        var paths = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        if let developer { paths.insert(developer + "/usr/bin", at: 0) }
        var shell: [String: JSON] = [
            "PATH": .string(paths.joined(separator: ":")),
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_TERMINAL_PROMPT": "0"
        ]
        if let developer { shell["DEVELOPER_DIR"] = .string(developer) }
        var profiles: [String: JSON] = [:]
        for mode in AccessMode.protectedModes {
            var fs: [String: JSON] = [
                ":minimal": "read",
                ":workspace_roots": [
                    ".": mode == .workspace ? "write" : "read",
                    ".git": "read", ".agents": "read", ".codex": "deny", ".aws": "deny",
                    ".ssh": "deny", ".env": "deny", "**/.env": "deny", "**/.env.*": "deny",
                    "**/.npmrc": "deny", "**/auth.json": "deny", "**/credentials.json": "deny",
                    "**/*.pem": "deny", "**/*.p12": "deny", "**/*.key": "deny"
                ]
            ]
            if let developer {
                fs[developer.hasSuffix("/Contents/Developer") ? "/Applications/Xcode.app/Contents" : developer] = "read"
            }
            // App Server runs its own sandboxed helper when reading AGENTS.md.
            if executable.hasPrefix("/") { fs[executable] = "read" }
            profiles[id(for: mode)] = ["filesystem": .object(fs), "network": ["enabled": false]]
        }
        return [
            "permissions": .object(profiles), "allow_login_shell": false,
            "shell_environment_policy": ["inherit": "core", "set": .object(shell)]
        ]
    }

    func verify(_ result: JSON, mode: AccessMode, directory: URL) throws {
        let roots = result["runtimeWorkspaceRoots"].array
        guard roots.count == 1, ProjectScope.matches(roots.first?.string, directory),
              result["approvalPolicy"] == mode.approvalPolicy, result["approvalsReviewer"] == "user",
              result["activePermissionProfile"]["id"].string == id(for: mode),
              result["sandbox"] == mode.policy else {
            throw StudioError("Codex 未确认当前项目和所选权限，任务未发送。请检查 CLI 版本与本机权限策略。")
        }
    }
}
