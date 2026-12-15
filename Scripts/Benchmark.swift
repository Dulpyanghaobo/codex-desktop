import Foundation

// Deterministic local workloads, never used to populate the app.
@main struct StudioBenchmark {
    @inline(never) static func sample(_ name: String, _ work: () -> Int) {
        let clock = ContinuousClock()
        var checksum = 0
        var results = [Double]()
        for run in 0...5 {
            let begin = clock.now
            let count = work()
            let elapsed = begin.duration(to: clock.now).components
            if run > 0 { results.append(Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15) }
            precondition(run == 0 || count == checksum)
            checksum = count
        }
        let numbers = results.map { String(format: "%.2f", $0) }.joined(separator: ", ")
        print("\(name) [\(numbers)] ms · median \(String(format: "%.2f", results.sorted()[2])) ms · checksum \(checksum)")
    }

    static func main() throws {
        let command = CodexEvent("item/commandExecution/outputDelta",
            params: ["threadId": "thread", "turnId": "turn", "itemId": "cmd", "delta": .string(String(repeating: "α", count: 64))])
        sample("Command · 8192 × 128 B") {
            var transcript = Transcript()
            for _ in 0..<8192 { transcript.receive(command) }
            return transcript.items.first!.detail.utf8.count
        }
        let text = CodexEvent("item/agentMessage/delta",
            params: ["threadId": "thread", "turnId": "turn", "itemId": "assistant", "delta": "输入片段 **Studio** "])
        sample("Message · 4096 deltas") {
            var transcript = Transcript()
            for _ in 0..<4096 { transcript.receive(text) }
            return transcript.items.first!.text.utf8.count
        }
        let frameDelta: JSON = ["method": .string(text.method), "params": text.params]
        var updates = 0
        sample("Burst · coalesced 4096 deltas") {
            var transcript = Transcript(), batch = StreamBatch()
            let start = ContinuousClock.now
            updates = 0
            func apply(_ value: JSON) {
                transcript.receive(CodexEvent(value["method"].string!, params: value["params"]))
                updates += 1
            }
            for step in 0..<4096 {
                batch.receive(frameDelta, now: start + .microseconds(step * 250), emit: apply)
            }
            batch.flush(emit: apply)
            return transcript.items.first!.text.utf8.count
        }
        print("Burst · 4096 fragments in 1024 ms (simulated time) → \(updates) delivered updates")
        let turns: [JSON] = (0..<20).map { turn in
            var values = [JSON]()
            for index in 0..<50 {
                let item: JSON = ["type": "commandExecution", "id": .string(String(index)), "status": "completed",
                                  "command": "echo OK", "aggregatedOutput": .string(String(repeating: "line\n", count: 40))]
                values.append(item)
            }
            return ["id": .string(String(turn)), "items": .array(values), "status": "completed"]
        }
        let frame = try JSONEncoder().encode(JSON.object(["data": .array(turns)])) + Data([10])
        sample("History · JSONL to 1,000 items") {
            var transcript = Transcript(), lines = JSONLines()
            do { try lines.append(frame) { transcript.prepend($0["data"].array) } }
            catch { fatalError("In-memory test data failed to decode") }
            return transcript.items.count
        }
    }
}
