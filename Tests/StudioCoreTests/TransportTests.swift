import Foundation
import XCTest
@testable import StudioCore

/// Deliberately tiny shell fixtures exercise process failure and wire ordering only.
@MainActor final class TransportTests: XCTestCase {
    private func launch(_ script: String) async throws -> CodexClient {
        let c = CodexClient()
        let sh = try CodexInstallation.find(override: "/bin/sh")
        let handshake = #"""
        read -r initialize
        printf '%s\n' '{"id":1,"result":{"userAgent":"transport-test"}}'
        read -r initialized
        """#
        try await c.start(sh, workingDirectory: FileManager.default.temporaryDirectory, arguments: ["-c", handshake + "\n" + script])
        return c
    }

    func testUsageReadRetriesOneTemporaryErrorAndDoesNotConsumeResets() async throws {
        let client = try await launch(#"""
        read -r line
        printf '{"method":"observed","params":%s}\n' "$line"
        printf '%s\n' '{"id":2,"error":{"code":-32603,"message":"temporary network timeout"}}'
        read -r line
        printf '{"method":"observed","params":%s}\n' "$line"
        printf '%s\n' '{"id":3,"result":{"rateLimits":{"primary":{"usedPercent":35}}}}'
        cat >/dev/null
        """#)
        var frames: [JSON] = []
        client.onEvent = { event in if event.method == "observed" { frames.append(event.params) } }
        let quota = try await client.quota()
        await client.disconnect()
        XCTAssertEqual(quota.main?.windows.first?.remaining, 65)
        XCTAssertEqual(frames.map { $0["method"] }, ["account/rateLimits/read", "account/rateLimits/read"])
        XCTAssertTrue(frames.allSatisfy { $0["params"] == ["excludeResetCreditDetails": true] })
    }

    func testReverseResponsesWithStderrPressure() async throws {
        let client = try await launch(#"""
        read -r a
        read -r b
        /bin/dd if=/dev/zero bs=1024 count=256 >&2
        printf '%s\n' '{"id":3,"result":"second"}' '{"id":2,"result":"first"}'
        cat >/dev/null
        """#)
        let first = Task { try await client.request("first") }
        await Task.yield()
        let second = Task { try await client.request("second") }
        let one = try await first.value, two = try await second.value
        XCTAssertEqual(one, "first")
        XCTAssertEqual(two, "second")
        XCTAssertGreaterThanOrEqual(client.stderrBytes, 256 * 1024)
        await client.disconnect()
        XCTAssertNil(client.pid)
    }

    func testPlanAndExplicitFullAccessAreScopedToOneThreadOnWire() async throws {
        // Inspect two serialized RPCs. The subprocess only echoes JSON and cannot run a Codex task.
        let client = try await launch(#"""
        for id in 2 3; do
          read -r line
          printf '{"method":"observed","params":%s}\n' "$line"
          printf '{"id":%d,"result":{"turn":{"id":"ack"}}}\n' "$id"
        done
        cat >/dev/null
        """#)
        var frames: [JSON] = []
        client.onEvent = { event in if event.method == "observed" { frames.append(event.params) } }
        let model = try XCTUnwrap(CodexModel(["model": "chosen", "serviceTiers": [["name": "Custom", "id": "test-tier"]]]))
        _ = try await client.send(thread: "one", input: [.textInput("test")], model: model,
                                  effort: nil, access: .fullAccess, mode: .plan, tierForTurn: "test-tier")
        _ = try await client.send(thread: "two", input: [.textInput("test")], model: model,
                                  effort: nil, access: .workspace, mode: .standard)
        await client.disconnect()
        XCTAssertEqual(frames.map { $0["method"] }, ["turn/start", "turn/start"])
        let one = try XCTUnwrap(frames.first)["params"]
        XCTAssertEqual(one["permissions"], ":danger-full-access")
        XCTAssertEqual(one["approvalPolicy"], "never")
        XCTAssertEqual(one["approvalsReviewer"], "user")
        XCTAssertNil(one.object["sandboxPolicy"])
        XCTAssertEqual(one["collaborationMode"]["mode"], "plan")
        XCTAssertEqual(one["serviceTierForTurn"], "test-tier")
        XCTAssertNil(one.object["serviceTier"])
        let two = try XCTUnwrap(frames.last)["params"]
        XCTAssertEqual(two["permissions"].string, client.permissions.id(for: .workspace))
        XCTAssertEqual(two["approvalPolicy"], "untrusted")
        XCTAssertEqual(two["collaborationMode"]["mode"], "default")
        XCTAssertNil(two.object["serviceTierForTurn"])
    }

    func testReaderFlushesQuietDeltaBeforeAnyResponse() async throws {
        let client = try await launch(#"""
        read -r line
        for value in a b c; do
          printf '{"method":"item/plan/delta","params":{"threadId":"t","turnId":"turn","itemId":"p","delta":"%s"}}\n' "$value"
        done
        read -r line
        printf '%s\n' '{"id":2,"result":{}}' '{"id":3,"result":{}}'
        cat >/dev/null
        """#)
        var text = ""
        client.onEvent = { event in text.append(event.params["delta"].string ?? "") }
        let pending = Task { try await client.request("start", timeout: 4) }
        for _ in 0..<100 where text != "abc" { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(text, "abc")
        _ = try await client.request("release")
        _ = try await pending.value
        await client.disconnect()
    }

    func testReapsChildThatIgnoresTerminationAfterServerEOF() async throws {
        let client = try await launch(#"""
        read -r request
        /bin/sh -c 'trap "" TERM; printf "{\"id\":2,\"result\":%d}\n" "$$"; exec /bin/sleep 20 >/dev/null' </dev/null 2>/dev/null &
        cat >/dev/null
        """#)
        let parent = try XCTUnwrap(client.pid)
        let value = try await client.request("startChild")
        let child = try XCTUnwrap(value.int.flatMap(Int32.init(exactly:)))
        XCTAssertGreaterThan(child, 1)
        XCTAssertEqual(getpgid(child), parent)
        XCTAssertNotEqual(getpgrp(), parent)
        await client.disconnect()
        let status = Darwin.kill(child, 0)
        let code = errno
        XCTAssertEqual(status, -1)
        XCTAssertEqual(code, ESRCH)
        XCTAssertEqual(Darwin.kill(-parent, 0), -1)
    }

    func testUnexpectedExitFailsPendingRequest() async throws {
        let client = try await launch("read -r a\nexit 7")
        do { _ = try await client.request("lost", timeout: 5); XCTFail() }
        catch { XCTAssertTrue(error.localizedDescription.contains("7")) }
        if case .failed = client.state {} else { XCTFail() }
        await client.disconnect()
    }

    func testTimeoutDoesNotConsumeNextResponse() async throws {
        let client = try await launch(#"""
        read -r a
        read -r b
        printf '%s\n' '{"id":2,"result":"late"}' '{"id":3,"result":"current"}'
        cat >/dev/null
        """#)
        do { _ = try await client.request("slow", timeout: 0.05); XCTFail() }
        catch { XCTAssertTrue(error.localizedDescription.contains("超时")) }
        let next = try await client.request("next")
        XCTAssertEqual(next, "current")
        await client.disconnect()
    }

    func testClosedOutputPipeFailsWithoutRequestTimeout() async throws {
        let client = try await launch("read -r a\nexec 1>&-\nread -r b")
        do { _ = try await client.request("lost", timeout: 5); XCTFail() }
        catch { XCTAssertTrue(error.localizedDescription.contains("输出通道")) }
        if case .failed = client.state {} else { XCTFail() }
        await client.disconnect()
    }

    func testCancellationIgnoresLateResponse() async throws {
        let client = try await launch(#"""
        read -r a
        printf '%s\n' '{"method":"testing/ready","params":{}}'
        read -r b
        printf '%s\n' '{"id":2,"result":"late"}' '{"id":3,"result":"fresh"}'
        cat >/dev/null
        """#)
        let (signal, continuation) = AsyncStream.makeStream(of: Bool.self)
        client.onEvent = { event in
            if event.method == "testing/ready" { continuation.yield(true); continuation.finish() }
        }
        let old = Task { try await client.request("slow", timeout: 5) }
        for await _ in signal { break }
        old.cancel()
        do { _ = try await old.value; XCTFail() } catch is CancellationError {}
        let fresh = try await client.request("next", timeout: 5)
        XCTAssertEqual(fresh, "fresh")
        await client.disconnect()
    }

    func testInvalidFrameClosesConnection() async throws {
        let client = try await launch("read -r a\nprintf 'invalid\\n'\nread -r idle")
        do { _ = try await client.request("malformed", timeout: 5); XCTFail() }
        catch { XCTAssertTrue(error.localizedDescription.contains("JSONL")) }
        XCTAssertNil(client.pid)
        await client.disconnect()
    }

    func testApprovalCannotCreateRulesOrOutliveResponse() async throws {
        let client = try await launch(#"""
        read -r a
        printf '%s\n' '{"method":"item/commandExecution/requestApproval","id":"7","params":{"kind":"humanCommand","command":"pwd","availableDecisions":["accept","cancel"]}}'
        read -r reply
        printf '{"id":2,"result":%s}\n' "$reply"
        cat >/dev/null
        """#)
        client.onEvent = { [weak client] event in
            guard let a = Approval(event), let client else { return XCTFail() }
            XCTAssertTrue(a.isHumanCommand)
            XCTAssertFalse(a.canDecline)
            do { try client.respond(a, with: .decline); XCTFail() } catch {}
            do { try client.respond(a, with: .allowOnce) } catch { XCTFail(error.localizedDescription) }
            do { try client.respond(a, with: .allowOnce); XCTFail() } catch {}
        }
        let reply = try await client.request("test", timeout: 5)
        XCTAssertEqual(reply, ["id": "7", "result": ["decision": "accept"]])
        await client.disconnect()
    }
}
