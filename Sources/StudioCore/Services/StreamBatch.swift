import Foundation

/// Runs on the single stdout reader. Deliver the first fragment immediately and
/// combine only consecutive fragments from exactly the same stream for up to 25 ms.
/// A reply, lifecycle event, approval or new stream is a strict ordering boundary.
struct StreamBatch {
    private struct Key: Equatable {
        let method: String, thread: String, turn: String, item: String
        init?(_ frame: JSON) {
            guard frame.object["id"] == nil, let method = frame["method"].string else { return nil }
            switch method {
            case "item/agentMessage/delta", "item/plan/delta",
                 "item/commandExecution/outputDelta", "item/fileChange/outputDelta": break
            default: return nil
            }
            let params = frame["params"]
            guard let thread = params["threadId"].string, let turn = params["turnId"].string,
                  let item = params["itemId"].string else { return nil }
            self.method = method
            self.thread = thread
            self.turn = turn
            self.item = item
        }
    }

    private var key: Key?
    private var pending: JSON?
    private var text = ""
    private var next = ContinuousClock.now
    var hasPending: Bool { pending != nil }

    func waitMilliseconds(now: ContinuousClock.Instant = .now) -> Int32 {
        guard hasPending else { return 1000 }
        let remaining = now.duration(to: next)
        guard remaining > .zero else { return 0 }
        return max(1, Int32(remaining.components.attoseconds / 1_000_000_000_000_000))
    }

    mutating func receive(_ frame: JSON, now: ContinuousClock.Instant = .now, emit: (JSON) -> Void) {
        guard let incoming = Key(frame), let delta = frame["params"]["delta"].string else {
            flush(emit: emit)
            key = nil
            emit(frame)
            return
        }
        guard key == incoming && (now < next || hasPending) else {
            flush(emit: emit)
            key = incoming
            next = now + .milliseconds(25)
            emit(frame)
            return
        }
        if pending == nil { pending = frame }
        text.append(delta)
        if now >= next || text.utf8.count >= 32 * 1024 {
            flush(emit: emit)
            next = now + .milliseconds(25)
        }
    }

    mutating func flush(emit: (JSON) -> Void) {
        guard let pending else { return }
        var result = pending.object
        var params = pending["params"].object
        params["delta"] = .string(text)
        result["params"] = .object(params)
        self.pending = nil
        text = ""
        emit(.object(result))
    }
}
