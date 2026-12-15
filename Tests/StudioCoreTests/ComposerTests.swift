import Foundation
import XCTest
@testable import StudioCore

final class ComposerTests: XCTestCase {
    func testActionsAndSlashCommandsKeepUserInputIntact() {
        for action in ComposerAction.allCases {
            let option = ComposerAction.parse(action.shortcut + "   使用示例\n下一行")
            XCTAssertEqual(option?.action, action)
            XCTAssertEqual(option?.remainder, "使用示例\n下一行")
        }
        XCTAssertEqual(ComposerAction.parse("/GOAL")?.action, .goal)
        XCTAssertEqual(ComposerAction.suggestions(for: "/im"), [.image])
        XCTAssertEqual(ComposerAction.suggestions(for: "/"), ComposerAction.allCases)
        XCTAssertTrue(ComposerAction.suggestions(for: "/plan hello").isEmpty)
        for text in ["/image/foo.png", "/Users/test", "注意 /plan", "/unknown", "/", "/plan-b", "/tmp"] {
            XCTAssertNil(ComposerAction.parse(text), text)
        }
    }

    func testModePayloadUsesSelectedModelAndResetsPlanWhenExecuting() {
        for mode in TaskMode.allCases {
            let payload = mode.collaboration(model: "from-catalog", effort: "medium")
            XCTAssertEqual(payload["mode"], mode == .plan ? "plan" : "default")
            XCTAssertEqual(payload["settings"]["model"], "from-catalog")
            XCTAssertEqual(payload["settings"]["reasoning_effort"], "medium")
            XCTAssertEqual(payload["settings"].object["developer_instructions"], JSON.null)
        }
        XCTAssertEqual(TaskMode.plan.inputText("计划原文"), "计划原文")
        XCTAssertEqual(TaskMode.standard.inputText("原文"), "原文")
        let prompt = TaskMode.image.inputText("湖月")
        XCTAssertEqual(TaskMode.displayText(prompt), "生成图片 · 湖月")
        XCTAssertEqual(TaskMode.displayText("原文" + prompt), "原文" + prompt)
        let summary = ThreadSummary(["id": "test", "cwd": "/tmp", "preview": .string(prompt)])
        XCTAssertEqual(summary?.title, "生成图片 · 湖月")
    }

    func testModelSearchAndTemporarySpeedComeFromVisibleCatalog() throws {
        let model = try XCTUnwrap(CodexModel([
            "model": "sample-2.1-fast", "displayName": "Sample-2.1-Fast",
            "supportedReasoningEfforts": [["reasoningEffort": "low"], ["reasoningEffort": "low"]],
            "defaultServiceTier": "dynamic", "serviceTiers": [
                ["name": "Custom", "id": "dynamic", "description": "Catalog description"],
                ["name": "Duplicate", "id": "dynamic"], ["name": "Invalid"], ["name": "Hidden", "id": "default"]
            ]
        ]))
        XCTAssertEqual(model.tiers.map(\.id), ["dynamic"])
        XCTAssertEqual(model.defaultTier, "dynamic")
        XCTAssertEqual(model.efforts, ["low"])
        XCTAssertTrue(model.matches(query: " 2.1 fast "))
        XCTAssertTrue(model.matches(query: "SAMPLE-2.1"))
        XCTAssertFalse(model.matches(query: "other"))
        XCTAssertNil(try model.validateTier(nil))
        XCTAssertEqual(try model.validateTier("dynamic"), "dynamic")
        XCTAssertEqual(try model.validateTier("default"), "default")
        XCTAssertThrowsError(try model.validateTier("invented"))
    }

    func testFullAccessUsesBuiltInProfileAndCannotBeRestored() throws {
        let mode = AccessMode.fullAccess
        let config = SessionPermissions()
        let root = try ProjectScope.canonical(FileManager.default.temporaryDirectory)
        XCTAssertEqual(mode.restored, .readOnly)
        XCTAssertFalse(AccessMode.protectedModes.contains(mode))
        XCTAssertEqual(config.id(for: mode), ":danger-full-access")
        XCTAssertEqual(mode.approvalPolicy, "never")
        XCTAssertEqual(mode.policy, ["type": "dangerFullAccess"])
        XCTAssertNil(config.configuration(executable: "/cli")["permissions"].object[config.id(for: mode)])
        var confirmed: [String: JSON] = [
            "approvalPolicy": "never", "approvalsReviewer": "user", "runtimeWorkspaceRoots": [.string(root.path)],
            "sandbox": ["type": "dangerFullAccess"], "activePermissionProfile": ["id": ":danger-full-access"]
        ]
        XCTAssertNoThrow(try config.verify(.object(confirmed), mode: mode, directory: root))
        for limited in AccessMode.protectedModes {
            XCTAssertEqual(limited.restored, limited)
            XCTAssertThrowsError(try config.verify(.object(confirmed), mode: limited, directory: root))
        }
        confirmed["approvalPolicy"] = "untrusted"
        XCTAssertThrowsError(try config.verify(.object(confirmed), mode: mode, directory: root))
    }

    func testFileSearchChecksRootPrivateFilesAndTraversal() throws {
        let base = try ProjectScope.canonical(FileManager.default.temporaryDirectory)
            .appendingPathComponent("Somnis-Search-\(UUID().uuidString)")
        let root = base.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        for file in ["名.swift", ".env", "secret.key", "x", "../out.txt"] {
            try Data().write(to: root.appendingPathComponent(file))
        }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("alias"), withDestinationURL: base.appendingPathComponent("out.txt"))
        let matches: [JSON] = ["名.swift", "名.swift", "../out.txt", "secret.key", ".env", "alias", "missing", "/tmp"].map { name in
            ["root": .string(root.path), "path": .string(name), "match_type": "file"]
        }
        let other: [JSON] = [
            ["root": .string(base.path), "path": "x", "match_type": "file"],
            ["root": .string(root.path), "path": "x", "match_type": "directory"]
        ]
        XCTAssertEqual(ProjectFiles.matches(matches + other, in: root).map(\.name), ["名.swift"])
    }

    func testModelRuntimeVersionResolution() {
        let preferred = URL(fileURLWithPath: "/packages/releases/1.10.11-aarch64-apple-darwin/bin/codex")
        XCTAssertEqual(CodexInstallation.version(of: preferred), [1, 10, 11])
        XCTAssertEqual(CodexInstallation.version(of: URL(fileURLWithPath: "/usr/1.0.2/bin/codex")), [1, 0, 2])
        XCTAssertNil(CodexInstallation.version(of: URL(fileURLWithPath: "/usr/local/bin/codex")))
    }
}
