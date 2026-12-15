import Darwin
import Foundation

/// Read, drain, and write on independent queues. A blocked stdin must never stall stderr or SwiftUI.
final class StdioChannel: @unchecked Sendable {
    enum Event: Sendable {
        case message(JSON)
        case failure(StudioError)
        case stderrBytes(Int)
        case exited(Int32)
    }

    let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private let process = Process()
    private let stdinPipe = Pipe()
    private let writer = DispatchQueue(label: "studio.codex.stdin", qos: .userInitiated)
    private let closed = DispatchGroup()
    private let replies = FinalReplies()

    /// The AppKit termination run loop can be nested inside a MainActor task.
    /// Wait for final RPC replies on the reader/writer queues, never on that actor.
    private final class FinalReplies: @unchecked Sendable {
        private let lock = NSCondition()
        private var ids = Set<Int>()
        func expect(_ values: Set<Int>) {
            lock.lock(); defer { lock.unlock() }
            ids = values
        }
        func received(_ frame: JSON) {
            guard frame["method"] == .null, let id = frame["id"].int else { return }
            lock.lock(); defer { lock.unlock() }
            if ids.remove(id) != nil && ids.isEmpty { lock.broadcast() }
        }
        func wait() {
            lock.lock(); defer { lock.unlock() }
            let deadline = Date(timeIntervalSinceNow: 1.4)
            while !ids.isEmpty && lock.wait(until: deadline) {}
        }
    }

    init(installation: CodexInstallation, workingDirectory: URL, arguments: [String] = ["app-server", "--listen", "stdio://"]) throws {
        (events, continuation) = AsyncStream.makeStream(of: Event.self)
        let output = Pipe(), errors = Pipe()
        process.executableURL = installation.executable
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = installation.searchPath
        env["PWD"] = workingDirectory.path
        process.environment = env
        process.standardInput = stdinPipe
        process.standardOutput = output
        process.standardError = errors
        // Receive EPIPE locally if the process disappears between the state check and write.
        _ = fcntl(stdinPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        // Foundation normally gives this child its own process group on macOS.
        // If it did not, never send signals to a shared or inherited group.
        let child = process.processIdentifier
        let ownGroup: pid_t? = child > 1 && getpgid(child) == child && getpgrp() != child ? child : nil
        closed.enter()
        let stream = continuation
        DispatchQueue.global(qos: .utility).async { [process] in
            Self.drain(errors.fileHandleForReading, process: process) { chunk in
                stream.yield(.stderrBytes(chunk.count))
            }
        }
        DispatchQueue.global(qos: .userInitiated).async { [process, closed, replies] in
            var lines = JSONLines()
            var failed = false
            var batch = StreamBatch()
            func deliver(_ frame: JSON) { stream.yield(.message(frame)) }
            Self.drain(output.fileHandleForReading, process: process,
                       wait: { batch.waitMilliseconds() }, timedOut: { batch.flush(emit: deliver) }) { chunk in
                guard !failed else { return }
                do {
                    try lines.append(chunk) { frame in
                        replies.received(frame)
                        batch.receive(frame, emit: deliver)
                    }
                } catch {
                    failed = true
                    batch.flush(emit: deliver)
                    stream.yield(.failure(StudioError("无法解析 Codex 的 JSONL 输出，连接已关闭。")))
                }
            }
            batch.flush(emit: deliver)
            if !failed && !lines.isEmpty {
                stream.yield(.failure(StudioError("Codex 进程中断，最后一条消息不完整。")))
            }
            // EOF can precede normal termination by a few milliseconds. A child that
            // keeps running without stdout can no longer service any pending RPC.
            if process.isRunning {
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(250)) {
                    if process.isRunning { stream.yield(.failure(StudioError("Codex 已关闭输出通道，请重新连接。"))) }
                }
            }
            process.waitUntilExit()
            if let ownGroup { Self.finishDescendants(in: ownGroup) }
            stream.yield(.exited(process.terminationStatus))
            stream.finish()
            closed.leave()
        }
    }

    /// The local CLI can start Git helpers which outlive its EOF handler. Once the
    /// leader has been reaped, only clean up its original, private process group.
    private static func finishDescendants(in group: pid_t) {
        func stillOwned() -> Bool {
            guard group > 1, group != getpgrp(), getpgid(group) == -1, errno == ESRCH else { return false }
            return Darwin.kill(-group, 0) == 0
        }
        guard stillOwned() else { return }
        // Once the process group empties, launchd can still be reaping an orphan.
        // Remember numeric IDs only for waiting. Never signal individual reused PIDs.
        var members = [pid_t](repeating: 0, count: 512)
        let count = members.withUnsafeMutableBytes {
            proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(group), $0.baseAddress, Int32($0.count))
        }
        let watched = members.prefix(max(0, Int(count)) / MemoryLayout<pid_t>.stride).filter { $0 > 1 }
        guard stillOwned(), Darwin.kill(-group, SIGTERM) == 0 else { return }
        for _ in 0..<20 {
            if !stillOwned() { break }
            usleep(20_000)
        }
        if stillOwned() { _ = Darwin.kill(-group, SIGKILL) }
        for _ in 0..<75 {
            if !stillOwned() && !watched.contains(where: { Darwin.kill($0, 0) == 0 }) { return }
            usleep(20_000)
        }
    }

    private static func drain(_ handle: FileHandle, process: Process, wait: () -> Int32 = { 1000 },
                              timedOut: () -> Void = {}, consume: (Data) -> Void) {
        var bytes = [UInt8](repeating: 0, count: 64 * 1024)
        var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
        while true {
            // A grandchild may inherit a pipe after the server exits. Drain buffered
            // data but do not block on that descriptor for the grandchild's lifetime.
            let ready = Darwin.poll(&descriptor, 1, wait())
            if ready < 0 && errno == EINTR { continue }
            if ready == 0 && process.isRunning { timedOut(); continue }
            guard ready > 0 else { break }
            let count = bytes.withUnsafeMutableBytes { Darwin.read(handle.fileDescriptor, $0.baseAddress, $0.count) }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { break }
            consume(Data(bytes.prefix(count)))
        }
        try? handle.close()
    }

    func write(_ frame: JSON) {
        writer.async { [stdinPipe, continuation] in
            do {
                var data = try JSONEncoder().encode(frame)
                data.append(0x0a)
                try stdinPipe.fileHandleForWriting.write(contentsOf: data)
            } catch {
                continuation.yield(.failure(StudioError("无法写入 Codex 进程。")))
            }
        }
    }

    /// Finish queued replies and send EOF before escalating against this child.
    func sendBeforeExit(_ frames: [JSON]) {
        replies.expect(Set(frames.compactMap { $0["id"].int }))
        for frame in frames { write(frame) }
    }

    func close() {
        writer.async { [stdinPipe, replies] in
            replies.wait()
            try? stdinPipe.fileHandleForWriting.close()
        }
        DispatchQueue.global(qos: .utility).async { [process, closed] in
            if closed.wait(timeout: .now() + 2) == .timedOut && process.isRunning {
                process.terminate()
                if closed.wait(timeout: .now() + 1) == .timedOut && process.isRunning {
                    _ = Darwin.kill(process.processIdentifier, SIGKILL)
                }
            }
        }
    }

    func afterExit(_ complete: @Sendable @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [closed] in
            _ = closed.wait(timeout: .now() + 7)
            complete()
        }
    }

    func waitForExit() async {
        await withCheckedContinuation { done in
            afterExit { done.resume() }
        }
    }

    var processIdentifier: Int32 { process.processIdentifier }
}
