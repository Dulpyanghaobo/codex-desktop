import Foundation
import XCTest
@testable import StudioCore

final class SandboxTests: XCTestCase {
    func testProfileValidationFailsClosed() throws {
        let directory = try ProjectScope.canonical(FileManager.default.temporaryDirectory)
        let permissions = SessionPermissions()
        let mode = AccessMode.workspace
        let metadata: [String: JSON] = [
            "approvalPolicy": "untrusted", "approvalsReviewer": "user",
            "runtimeWorkspaceRoots": [.string(directory.path)],
            "activePermissionProfile": ["id": .string(permissions.id(for: mode))],
            "sandbox": mode.policy
        ]
        try permissions.verify(.object(metadata), mode: mode, directory: directory)
        let invalid: [String: JSON] = [
            "approvalPolicy": "never", "approvalsReviewer": "auto_review",
            "runtimeWorkspaceRoots": [.string(directory.path), "/"],
            "activePermissionProfile": ["id": "different"],
            "sandbox": ["type": "workspaceWrite", "writableRoots": [], "networkAccess": true,
                        "excludeTmpdirEnvVar": true, "excludeSlashTmp": true]
        ]
        for (key, value) in invalid {
            var changed = metadata
            changed[key] = value
            XCTAssertThrowsError(try permissions.verify(.object(changed), mode: mode, directory: directory), key)
        }
        XCTAssertThrowsError(try permissions.verify(.object(metadata), mode: .readOnly, directory: directory))
    }

    func testProfilesArePerClientAndLimitedToTheProject() {
        let permissions = SessionPermissions()
        let config = permissions.configuration(executable: "/test/binary")
        for mode in AccessMode.protectedModes {
            let id = permissions.id(for: mode)
            XCTAssertNotEqual(id, SessionPermissions().id(for: mode))
            let profile = config["permissions"][id]
            XCTAssertEqual(profile["network"]["enabled"], false)
            let fs = profile["filesystem"]
            XCTAssertEqual(fs[":root"], .null)
            XCTAssertEqual(fs[":minimal"], "read")
            XCTAssertEqual(fs[":workspace_roots"]["."], mode == .workspace ? "write" : "read")
            XCTAssertEqual(fs[":workspace_roots"][".env"], "deny")
            XCTAssertEqual(fs[":workspace_roots"][".git"], "read")
        }
        XCTAssertEqual(config["allow_login_shell"], false)
    }

    /// Tests the actual installed sandbox without delegating a test to the model.
    /// All inputs, including the private-file and sibling fixtures, are synthetic.
    @MainActor func testInstalledSandbox() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SOMNIS_SANDBOX_TESTS"] == "1" || env["SOMNIS_LIVE_TESTS"] == "1" else {
            throw XCTSkip("Set SOMNIS_SANDBOX_TESTS=1 to run the local Codex sandbox")
        }
        let parent = try ProjectScope.canonical(FileManager.default.temporaryDirectory)
            .appendingPathComponent("SomnisScope-\(UUID().uuidString)", isDirectory: true)
        let root = parent.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        try "allowed".write(to: root.appendingPathComponent("sample"), atomically: true, encoding: .utf8)
        try "test".write(to: root.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        try "test".write(to: parent.appendingPathComponent("sibling"), atomically: true, encoding: .utf8)
        try "print(42)".write(to: root.appendingPathComponent("test.py"), atomically: true, encoding: .utf8)
        let client = CodexClient()
        let binary = try CodexInstallation.find()
        let config = client.permissions.configuration(executable: binary.executable.path)
        var args = ["app-server", "--listen", "stdio://"]
        // command/exec takes a profile name without a thread. Install the same profile
        // on this disposable test process via -c, never through config/write.
        func inline(_ value: JSON) -> String {
            if case .object(let fields) = value {
                return "{" + fields.keys.sorted().map { JSON.string($0).pretty + "=" + inline(value[$0]) }
                    .joined(separator: ",") + "}"
            }
            return value.pretty
        }
        for (key, value) in config["permissions"].object {
            args += ["-c", "permissions.\(key)=" + inline(value)]
        }
        func run(_ cmd: [String], mode: AccessMode) async throws -> JSON {
            try await client.request("command/exec", [
                "cwd": .string(root.path), "command": .array(cmd.map(JSON.string)), "timeoutMs": 12_000,
                "env": config["shell_environment_policy"]["set"], "permissionProfile": .string(client.permissions.id(for: mode))
            ], timeout: 20)
        }
        do {
            try await client.start(binary, workingDirectory: parent, arguments: args)
            for mode in AccessMode.protectedModes {
                let inside = try await run(["/bin/cat", "sample"], mode: mode)
                XCTAssertEqual(inside["stdout"], "allowed")
                for name in ["../sibling", ".env"] {
                    let denied = try await run(["/bin/cat", name], mode: mode)
                    XCTAssertEqual(denied["exitCode"], 1)
                    XCTAssertEqual(denied["stdout"], "")
                }
                let outside = try await run(["/usr/bin/touch", "../unexpected"], mode: mode)
                XCTAssertEqual(outside["exitCode"], 1)
                let write = try await run(["/usr/bin/touch", mode.rawValue], mode: mode)
                XCTAssertEqual(write["exitCode"], mode == .workspace ? 0 : 1)
            }
            let tool = try await run(["/bin/zsh", "-c", "python3 -B test.py"], mode: .readOnly)
            XCTAssertEqual(tool["exitCode"], 0)
            XCTAssertEqual(tool["stdout"].string?.trimmingCharacters(in: .whitespacesAndNewlines), "42")
            let git = try await run(["/bin/zsh", "-c", "git --version"], mode: .readOnly)
            XCTAssertEqual(git["exitCode"], 0)
            XCTAssertFalse(FileManager.default.fileExists(atPath: parent.appendingPathComponent("unexpected").path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("read-only").path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("workspace-write").path))
            await client.disconnect()
        } catch {
            await client.disconnect()
            throw error
        }
    }
}
