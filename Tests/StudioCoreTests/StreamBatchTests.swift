import Foundation
import XCTest
@testable import StudioCore

final class StreamBatchTests: XCTestCase {
    private func delta(_ value: String, thread: String = "chat", turn: String = "first",
                       item: String = "A", method: String = "item/agentMessage/delta") -> JSON {
        ["method": .string(method), "params": ["threadId": .string(thread), "turnId": .string(turn),
                                             "itemId": .string(item), "delta": .string(value)]]
    }

    func testFirstIsImmediateTailHasDeadlineAndPreservesUnicode() {
        var batch = StreamBatch()
        var delivered = [JSON]()
        let now = ContinuousClock.now
        batch.receive(delta("月"), now: now) { delivered.append($0) }
        XCTAssertEqual(delivered, [delta("月")])
        XCTAssertFalse(batch.hasPending)
        for text in ["光", "🌖", "\n**文", "字**"] {
            batch.receive(delta(text), now: now) { delivered.append($0) }
        }
        XCTAssertTrue(batch.hasPending)
        XCTAssertEqual(delivered.count, 1)
        XCTAssertEqual(batch.waitMilliseconds(now: now), 25)
        XCTAssertEqual(batch.waitMilliseconds(now: now + .milliseconds(27)), 0)
        batch.flush { delivered.append($0) }
        batch.flush { delivered.append($0) }
        XCTAssertEqual(delivered, [delta("月"), delta("光🌖\n**文字**")])
    }

    func testStrictBoundariesBetweenTurnsMethodsApprovalsAndReplies() {
        let request: JSON = ["id": "a", "method": "item/commandExecution/requestApproval", "params": ["threadId": "chat"]]
        let reply: JSON = ["id": 13, "result": [:]]
        let snapshots: [JSON] = [
            delta("x", thread: "b"), delta("x", turn: "b"), delta("x", item: "b"),
            delta("x", method: "item/plan/delta"), delta("x", method: "item/fileChange/outputDelta"),
            delta("x", method: "item/commandExecution/outputDelta"), request, reply,
            ["method": "item/completed", "params": [:]], ["method": "turn/completed", "params": [:]]
        ]
        for other in snapshots {
            var batch = StreamBatch(), frames = [JSON]()
            let now = ContinuousClock.now
            for f in [delta("a"), delta("b"), delta("c"), other] {
                batch.receive(f, now: now) { frames.append($0) }
            }
            XCTAssertEqual(frames, [delta("a"), delta("bc"), other])
            XCTAssertFalse(batch.hasPending)
        }
    }

    func testContinuousOutputHasBoundedLatencyAndPreservesFinalState() {
        var batch = StreamBatch(), transcript = Transcript()
        let now = ContinuousClock.now
        var updates = 0
        func apply(_ value: JSON) {
            updates += 1
            transcript.receive(CodexEvent(value["method"].string!, params: value["params"]))
        }
        for i in 0..<4096 {
            batch.receive(delta("👩‍💻"), now: now + .microseconds(i * 250), emit: apply)
        }
        batch.flush(emit: apply)
        XCTAssertEqual(updates, 42)
        XCTAssertEqual(transcript.items.first?.text, String(repeating: "👩‍💻", count: 4096))
        transcript.receive(.init("item/completed", params: [
            "turnId": "first", "item": ["type": "agentMessage", "id": "A", "text": "已完成"]
        ]))
        XCTAssertEqual(transcript.items.count, 1)
        XCTAssertEqual(transcript.items.first?.text, "已完成")
    }

    func testLargeBatchesAreEmittedBeforeDeadline() {
        let now = ContinuousClock.now
        var batch = StreamBatch(), deliveries = 0
        for message in ["x", String(repeating: "y", count: 32 * 1024)] {
            batch.receive(delta(message), now: now) { _ in deliveries += 1 }
        }
        XCTAssertFalse(batch.hasPending)
        XCTAssertEqual(deliveries, 2)
    }
}
