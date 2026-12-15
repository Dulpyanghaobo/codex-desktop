import Foundation
import XCTest
@testable import StudioCore

final class ModelTests: XCTestCase {
    func testReportedUsageAndRerouteBelongToTheRightTurn() {
        var transcript = Transcript()
        XCTAssertNil(transcript.usage)
        transcript.receive(CodexEvent("turn/started", params: ["turn": ["id": "a"]]))
        let usage: JSON = ["turnId": "a", "tokenUsage": ["last": ["totalTokens": 30],
                                   "total": ["totalTokens": 105], "modelContextWindow": 1280]]
        transcript.receive(CodexEvent("thread/tokenUsage/updated", params: usage))
        transcript.receive(CodexEvent("thread/tokenUsage/updated", params: usage))
        XCTAssertEqual(transcript.usage?.total, 105)
        XCTAssertEqual(transcript.usage?.last, 30)
        XCTAssertEqual(transcript.usage?.window, 1280)
        let route = CodexEvent("model/rerouted", params: ["turnId": "a", "fromModel": "one", "toModel": "two"])
        transcript.receive(route)
        transcript.receive(route)
        XCTAssertEqual(transcript.routedModel, "two")
        XCTAssertEqual(transcript.items.count, 1)
        transcript.receive(CodexEvent("turn/started", params: ["turn": ["id": "b"]]))
        transcript.receive(route)
        XCTAssertNil(transcript.routedModel)
        transcript.receive(CodexEvent("thread/tokenUsage/updated", params: ["turnId": "b",
                                      "tokenUsage": ["last": ["totalTokens": 5], "total": ["totalTokens": 110]]]))
        transcript.receive(CodexEvent("thread/tokenUsage/updated", params: usage))
        XCTAssertEqual(transcript.usage?.total, 110)
        XCTAssertNil(transcript.usage?.window)
        XCTAssertNil(TokenUsage(["total": ["totalTokens": -2], "last": ["totalTokens": 0]]))
    }

    func testModelCapabilitiesFromServer() throws {
        let metadata: JSON = ["model": "catalog-id", "displayName": "From server", "isDefault": true,
            "defaultReasoningEffort": "novel", "inputModalities": ["text", "image"],
            "supportedReasoningEfforts": [["reasoningEffort": "other"], ["reasoningEffort": "novel"]]]
        let model = try XCTUnwrap(CodexModel(metadata))
        XCTAssertTrue(model.acceptsImages && model.isDefault)
        XCTAssertEqual(model.effort("unavailable"), "novel")
        XCTAssertEqual(model.effort("other"), "other")
        XCTAssertNil(CodexModel(["model": "unlisted", "hidden": true]))
        XCTAssertNil(CodexModel(["displayName": "missing ID"]))
    }

    func testReadOnlyAndProjectPolicyAreRestricted() {
        XCTAssertEqual(AccessMode.readOnly.policy["type"], "readOnly")
        XCTAssertEqual(AccessMode.workspace.policy["type"], "workspaceWrite")
        for mode in AccessMode.protectedModes {
            XCTAssertEqual(mode.policy["networkAccess"], false)
            XCTAssertEqual(mode.policy["writableRoots"].array.count, 0)
        }
        XCTAssertTrue(CodexClient.supportsMCPOverride("my-local_server2"))
        for key in ["", "some.server", "x=1", "space name", "\n", "z\u{0}", "a\"b", "x]"] {
            XCTAssertFalse(CodexClient.supportsMCPOverride(key))
        }
    }

    func testPermissionDecisionExpiresAndCannotExpand() throws {
        let event = CodexEvent("item/permissions/requestApproval", params: [
            "permissions": ["network": ["enabled": true], "fileSystem": .null, "extra": "untrusted"]
        ], requestID: 0)
        let a = try XCTUnwrap(Approval(event))
        XCTAssertEqual(try a.result(for: .allowOnce), ["permissions": ["network": ["enabled": true]], "scope": "turn"])
        XCTAssertEqual(try a.result(for: .decline), ["permissions": [:], "scope": "turn"])
        XCTAssertThrowsError(try a.result(for: .input(["token": "test"])))
    }

    func testPromptAndUnsupportedAuthFailClosed() throws {
        XCTAssertNil(Approval(.init("account/chatgptAuthTokens/refresh", params: [:], requestID: 1)))
        let secret = try XCTUnwrap(Approval(.init("item/tool/requestUserInput", params: [
            "questions": [["id": "q", "isSecret": true]]
        ], requestID: "7")))
        XCTAssertFalse(secret.canAllow)
        XCTAssertThrowsError(try secret.result(for: .input(["q": "sample"])))
        let input = try XCTUnwrap(Approval(.init("item/tool/requestUserInput", params: [
            "questions": [["id": "q", "question": "Which?"]]
        ], requestID: 1)))
        XCTAssertThrowsError(try input.result(for: .input([:])))
        XCTAssertEqual(try input.result(for: .input(["q": "choice"])), ["answers": ["q": ["answers": ["choice"]]]])
        let link = try XCTUnwrap(Approval(.init("mcpServer/elicitation/request",
            params: ["mode": "url", "message": "Sign in"], requestID: 2)))
        XCTAssertThrowsError(try link.result(for: .allowOnce))
        XCTAssertEqual(try link.result(for: .cancel)["action"], "cancel")
    }

    func testFileAndCommandOptions() throws {
        let patch = try XCTUnwrap(Approval(.init("item/fileChange/requestApproval", params: ["itemId": "a"], requestID: "abc")))
        XCTAssertEqual(try patch.result(for: .allowOnce), ["decision": "accept"])
        let extended = try XCTUnwrap(Approval(.init("item/fileChange/requestApproval",
            params: ["grantRoot": "/"], requestID: 1)))
        XCTAssertThrowsError(try extended.result(for: .allowOnce))
        let limited = try XCTUnwrap(Approval(.init("item/commandExecution/requestApproval",
            params: ["command": "pwd", "availableDecisions": ["decline", "cancel"]], requestID: 2)))
        XCTAssertFalse(limited.canAllow)
        XCTAssertEqual(try limited.result(for: .decline)["decision"], "decline")
        let network = try XCTUnwrap(Approval(.init("item/commandExecution/requestApproval",
            params: ["networkApprovalContext": ["host": "example.invalid", "protocol": "https"]], requestID: 3)))
        XCTAssertTrue(network.title.contains("example.invalid"))
        XCTAssertTrue(network.details.contains("https"))
    }

    func testStreamingSnapshotNotDuplicatedAndCommandsKeepOutput() {
        var log = Transcript()
        func event(_ method: String, _ fields: [String: JSON]) -> CodexEvent {
            var p = fields
            p["turnId"] = "t"
            return .init(method, params: .object(p))
        }
        log.receive(event("item/started", ["item": ["id": "u", "type": "userMessage",
                                                   "content": [.textInput("Hello")]]]))
        for text in ["partial ", "result"] {
            log.receive(event("item/agentMessage/delta", ["itemId": "a", "delta": .string(text)]))
        }
        XCTAssertEqual(log.items.last?.text, "partial result")
        log.receive(event("item/completed", ["item": ["type": "agentMessage", "id": "a", "text": "partial result"]]))
        log.receive(event("item/started", ["item": ["type": "commandExecution", "id": "c", "command": "pwd"]]))
        log.receive(event("item/commandExecution/outputDelta", ["itemId": "c", "delta": "directory"]))
        log.receive(event("item/completed", ["item": ["type": "commandExecution", "id": "c",
                                                    "status": "completed", "exitCode": 0, "aggregatedOutput": .null]]))
        log.receive(event("item/started", ["item": ["type": "reasoning", "id": "private"]]))
        XCTAssertEqual(log.items.map(\.text), ["Hello", "partial result", "pwd"])
        XCTAssertEqual(log.items.last?.detail, "directory")
        XCTAssertEqual(log.items.last?.exitCode, 0)
    }

    func testPagesAndInterruptsAreIdempotent() {
        var transcript = Transcript()
        let history: [JSON] = [
            ["id": "t0", "items": [["id": "1", "type": "agentMessage", "text": "earlier"]]],
            ["id": "t1", "status": "interrupted", "items": [["id": "1", "type": "fileChange", "status": "completed",
                "changes": [["path": "Feature.swift", "kind": ["type": "add"], "diff": "+line"]]]]]
        ]
        transcript.prepend(history)
        transcript.prepend(history)
        XCTAssertEqual(transcript.items.count, 3)
        XCTAssertEqual(transcript.items[1].paths, ["Feature.swift"])
        XCTAssertEqual(transcript.items[2].kind, .notice)
        XCTAssertEqual(transcript.items[2].status, "interrupted")
        transcript.receive(.init("turn/diff/updated", params: ["turnId": "t2", "diff": "+two"]))
        XCTAssertEqual(transcript.diff, "+two")
        transcript.receive(.init("turn/started", params: ["turn": ["id": "t3"]]))
        XCTAssertTrue(transcript.diff.isEmpty)
    }

    func testMarkdownFencesWhileStreaming() {
        let fence = String(repeating: "\u{60}", count: 3)
        XCTAssertEqual(MarkdownBlock.parse("## Heading\n- Item\n\n\(fence)swift\nlet x = 1\n\(fence)\nEnd"), [
            .paragraph("Heading", 2), .paragraph("•  Item", 0), .code("swift", "let x = 1"), .paragraph("End", 0)])
        XCTAssertEqual(MarkdownBlock.parse("~~~json\n{\n"), [.code("json", "{\n")])
    }

    func testDiffDoesNotHideHunkContentWhichLooksLikeAHeader() {
        let raw = "diff --git a/file b/file\nindex 123..456\n--- a/file\n+++ b/file\n@@ -8,2 +9,2 @@\n context\n--- removed\n+++ inserted\n"
        let patch = UnifiedDiff(raw, fileAlreadyNamed: true)
        XCTAssertEqual(patch.lines.count, 4)
        XCTAssertEqual(patch.additions, 1)
        XCTAssertEqual(patch.deletions, 1)
        XCTAssertEqual(patch.lines.map(\.number), [nil, 9, 9, 10])
        XCTAssertEqual(patch.lines.last?.text, "+++ inserted")
        XCTAssertTrue(UnifiedDiff("Binary files a and b differ").binary)
    }

    func testWorkspacePersistsOnlyItsIndex() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var saved = Workspace(paths: ["/sample"])
        try saved.save(at: root)
        saved.prompts.append(SavedPrompt(name: "检查", body: "检查运行结果"))
        try saved.save(at: root)
        XCTAssertEqual(try Workspace.read(at: root), saved)
        let file = root.appendingPathComponent("workspace.json")
        let raw = try JSONDecoder().decode(JSON.self, from: Data(contentsOf: file))
        XCTAssertEqual(Set(raw.object.keys), ["paths", "prompts"])
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }
}
