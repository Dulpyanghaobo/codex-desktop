import Foundation
import XCTest
@testable import StudioCore

/// Opt in explicitly. Uses only a newly created directory, no project settings or stored credentials.
@MainActor final class LiveCodexTests: XCTestCase {
    func testRealTurnResumeAndInterrupt() async throws {
        guard ProcessInfo.processInfo.environment["SOMNIS_LIVE_TESTS"] == "1" else {
            throw XCTSkip("Set SOMNIS_LIVE_TESTS=1 to run real Codex turns")
        }
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("SomnisStudio-Live-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = String(UUID().uuidString.prefix(10))
        try marker.write(to: folder.appendingPathComponent("note.txt"), atomically: true, encoding: .utf8)
        var client = CodexClient()
        do {
            try await client.connect(workingDirectory: folder)
            let initial = client
            async let models = initial.models()
            async let auth = initial.account()
            let (catalog, account) = try await (models, auth)
            XCTAssertFalse(account.needsLogin)
            let model = try XCTUnwrap(catalog.first(where: \.isDefault) ?? catalog.first)
            let summary = try await client.openThread(in: folder, model: model.id, access: .workspace)
            let thread = summary.id
            print("Live test · \(model.id) · \(folder.lastPathComponent)")
            let initialGoal = try await client.goal(thread: thread)
            XCTAssertNil(initialGoal)
            var completions = [String: String]()
            var delta = "", commands = 0, approvals = 0
            let handleEvent: (CodexEvent) -> Void = { event in
                if let approval = Approval(event) {
                    let command = approval.params["command"].string
                    // Only this read of a generated marker is pre-authorized in this test process.
                    let safe = event.threadID == thread && approval.method == "item/commandExecution/requestApproval"
                        && approval.params["kind"] == "command" && ProjectScope.matches(approval.params["cwd"].string, folder)
                        && approval.params["additionalPermissions"] == .null && approval.params["networkApprovalContext"] == .null
                        && ["cat note.txt", "/bin/zsh -c 'cat note.txt'", "/bin/zsh -lc 'cat note.txt'", "/bin/bash -lc 'cat note.txt'"].contains(command ?? "")
                    do {
                        try client.respond(approval, with: safe ? .allowOnce : .cancel)
                        if safe { approvals += 1 }
                    } catch { XCTFail(error.localizedDescription) }
                }
                guard event.threadID == thread else { return }
                if event.method == "item/agentMessage/delta" { delta += event.params["delta"].string ?? "" }
                if event.method == "item/completed", event.params["item"]["type"] == "commandExecution",
                   event.params["item"]["exitCode"] == 0 { commands += 1 }
                if event.method == "turn/completed", let id = event.turnID {
                    completions[id] = event.params["turn"]["status"].string
                }
            }
            client.onEvent = handleEvent
            func wait(_ id: String) async throws -> String {
                for _ in 0..<2400 {
                    if let status = completions[id] { return status }
                    try await Task.sleep(for: .milliseconds(100))
                }
                throw StudioError("Live turn did not complete within 240 seconds")
            }

            let first = try await client.send(thread: thread, input: [.textInput(
                "在当前临时测试目录中仅运行一次精确命令 cat note.txt ，只回复文件中的内容。不要联网、修改文件、启动代理或运行任何其他命令。"
            )], model: model, effort: "low", access: .workspace)
            let result = try await wait(first)
            XCTAssertEqual(result, "completed")
            XCTAssertTrue(delta.contains(marker))
            XCTAssertGreaterThan(commands, 0)
            print("Live first turn · \(result) · streamed marker \(delta.contains(marker)) · commands \(commands) · reviews \(approvals)")
            client.onEvent = nil
            await client.disconnect()
            // Simulate relaunch: neither the transport nor its private permission IDs are reused.
            let previousID = client.permissions.id(for: .workspace)
            client = CodexClient()
            XCTAssertNotEqual(client.permissions.id(for: .workspace), previousID)
            client.onEvent = handleEvent
            try await client.connect(workingDirectory: folder)
            let page = try await client.threads(in: folder)
            XCTAssertTrue(page.data.contains(where: { $0.id == thread }))
            let filtered = try await client.threads(in: folder, only: thread)
            XCTAssertEqual(filtered.data.map(\.id), [thread])
            try await client.openThread(in: folder, model: model.id, access: .workspace, resume: thread)
            let history = try await client.history(thread: thread)
            XCTAssertTrue(history.turns.flatMap { $0["items"].array }.contains { $0["text"].string?.contains(marker) == true })
            print("Live resume · \(history.turns.count) turns")
            let second = try await client.send(thread: thread, input: [.textInput(
                "这是停止测试。只用中文解释时间格式，不要使用任何工具、代理或文件。"
            )], model: model, effort: "low", access: .workspace)
            try await client.interrupt(thread: thread, turn: second)
            let interrupted = try await wait(second)
            XCTAssertEqual(interrupted, "interrupted")
            print("Live interrupt · \(interrupted)")
            try await client.configureGoal(thread: thread, model: model, effort: "low", access: .readOnly)
            let paused = try await client.setGoal(thread: thread, objective: "仅验证已暂停的目标，不执行命令", status: "paused")
            XCTAssertEqual(paused.status, "paused")
            let goal = try await client.goal(thread: thread)
            XCTAssertEqual(goal?.objective, paused.objective)
            try await client.clearGoal(thread: thread)
            let cleared = try await client.goal(thread: thread)
            XCTAssertNil(cleared)
            print("Live goal · pause / read / clear")
            let fresh = client
            async let skills = fresh.skills(in: folder)
            async let servers = fresh.mcpServers(thread: thread)
            let counts = try await (skills.count, servers.count)
            print("Live discovery · \(counts.0) skills · \(counts.1) MCP servers")
            client.onEvent = nil
            await client.disconnect()
        } catch {
            client.onEvent = nil
            await client.disconnect()
            throw error
        }
    }
}
