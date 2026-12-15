import Foundation

public enum ConnectionState: Equatable, Sendable {
    case offline, connecting, ready, failed(String)
}

public struct CodexEvent: Sendable {
    public let method: String
    public let params: JSON
    public let requestID: JSON?
    public var threadID: String? { params["threadId"].string ?? params["thread"]["id"].string }
    public var turnID: String? { params["turnId"].string ?? params["turn"]["id"].string }

    public init(_ method: String, params: JSON, requestID: JSON? = nil) {
        self.method = method
        self.params = params
        self.requestID = requestID
    }
}

/// One app-server per app, many simultaneous threads. Routing is serialized on MainActor;
/// encoding, decoding, and all blocking I/O stay off the main thread.
@MainActor public final class CodexClient {
    public private(set) var state: ConnectionState = .offline {
        didSet { onState?(state) }
    }
    public var onState: ((ConnectionState) -> Void)?
    public var onEvent: ((CodexEvent) -> Void)?
    public private(set) var stderrBytes = 0
    public private(set) var userAgent = ""
    public private(set) var executable = ""
    public var pid: Int32? { channel?.processIdentifier }
    private var channel: StdioChannel?
    private var eventLoop: Task<Void, Never>?
    private var nextID = 1
    private(set) var lastCompletion: [String: String] = [:]
    let permissions = SessionPermissions()
    private var pending: [Int: Pending] = [:]
    private var inbound: [JSON: CodexEvent] = [:]

    private struct Pending {
        let result: CheckedContinuation<JSON, Error>
        let timer: Task<Void, Never>
    }

    public init() {}

    public nonisolated static func supportsMCPOverride(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 128 && name.allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-")
        }
    }

    public func connect(path: String = "", workingDirectory: URL, disabledMCP: Set<String> = []) async throws {
        let installation = try await Task.detached(priority: .userInitiated) {
            try CodexInstallation.find(override: path)
        }.value
        try Task.checkCancellation()
        var args = ["app-server", "--listen", "stdio://"]
        for name in disabledMCP.sorted() where Self.supportsMCPOverride(name) {
            args += ["-c", "mcp_servers.\(name).enabled=false"]
        }
        try await start(installation, workingDirectory: workingDirectory, arguments: args)
    }

    func start(_ installation: CodexInstallation, workingDirectory: URL, arguments: [String]) async throws {
        if channel != nil { await disconnect() }
        state = .connecting
        stderrBytes = 0
        executable = installation.executable.path
        let pipe: StdioChannel
        do {
            pipe = try StdioChannel(installation: installation, workingDirectory: workingDirectory, arguments: arguments)
        } catch {
            state = .failed(error.localizedDescription)
            throw error
        }
        channel = pipe
        eventLoop = Task { [weak self, weak pipe, events = pipe.events] in
            for await event in events {
                guard let self, let pipe, self.channel === pipe else { break }
                switch event {
                case .message(let json): self.receive(json)
                case .stderrBytes(let size): self.stderrBytes += size
                case .failure(let error): self.fail(error)
                case .exited(let status): self.fail(StudioError("Codex 进程已退出（\(status)），请重新连接。"))
                }
            }
        }
        do {
            let reply = try await request("initialize", [
                "clientInfo": ["name": "somnis_studio", "title": "SOMNIS Studio", "version": "1.1.0"],
                "capabilities": ["experimentalApi": true, "requiredHumanApproval": true,
                                 "requestAttestation": false, "explicitGatewayOauth": true]
            ], timeout: 30)
            guard channel === pipe, let agent = reply["userAgent"].string else {
                throw StudioError("App Server 握手无效。")
            }
            userAgent = agent
            pipe.write(["method": "initialized", "params": [:]])
            state = .ready
        } catch {
            if channel === pipe { fail(error) }
            throw error
        }
    }

    func request(_ method: String, _ params: JSON = [:], timeout: Double = 45) async throws -> JSON {
        guard let channel, state == .ready || method == "initialize" else { throw StudioError("Codex 尚未连接。") }
        try Task.checkCancellation()
        let id = nextID
        nextID += 1
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { result in
                let timer = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
                    self?.finish(id, .failure(StudioError("\(method) 超时，请检查连接或重新载入会话。")))
                }
                pending[id] = Pending(result: result, timer: timer)
                channel.write(["id": .int(id), "method": .string(method), "params": params])
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(id, .failure(CancellationError())) }
        }
    }

    private func receive(_ frame: JSON) {
        if let method = frame["method"].string {
            let event = CodexEvent(method, params: frame["params"], requestID: frame.object["id"])
            if let id = event.requestID {
                guard id.string != nil || id.int != nil else { return }
                guard Approval.supports(method), onEvent != nil else {
                    channel?.write(["id": id, "error": ["code": -32601, "message": "Unsupported server request"]])
                    return
                }
                inbound[id] = event
            } else if method == "serverRequest/resolved" {
                inbound.removeValue(forKey: event.params["requestId"])
            } else if method == "turn/completed" {
                if let thread = event.threadID, let turn = event.turnID { lastCompletion[thread] = turn }
                inbound = inbound.filter { $0.value.threadID != event.threadID || $0.value.turnID != event.turnID }
            }
            onEvent?(event)
            return
        }
        guard let id = frame["id"].int else { return }
        if let error = frame.object["error"] {
            finish(id, .failure(StudioError(error["message"].string ?? "Codex 返回错误。", code: error["code"].int)))
        } else if let result = frame.object["result"] {
            finish(id, .success(result))
        } else {
            finish(id, .failure(StudioError("无效的 JSON-RPC 响应。")))
        }
    }

    /// Answers are only valid for a live, unresolved request on this connection.
    public func respond(_ approval: Approval, with answer: Approval.Answer) throws {
        guard let channel, let original = inbound[approval.id], original.method == approval.method,
              original.params == approval.params else { throw StudioError("这项请求已经结束。") }
        let result = try approval.result(for: answer)
        inbound.removeValue(forKey: approval.id)
        channel.write(["id": approval.id, "result": result])
    }

    private func finish(_ id: Int, _ result: Result<JSON, Error>) {
        guard let call = pending.removeValue(forKey: id) else { return }
        call.timer.cancel()
        call.result.resume(with: result)
    }

    private func detach(_ error: Error) -> StdioChannel? {
        let old = channel
        channel = nil
        eventLoop?.cancel()
        eventLoop = nil
        for id in Array(pending.keys) { finish(id, .failure(error)) }
        inbound.removeAll()
        lastCompletion.removeAll()
        old?.close()
        return old
    }

    private func fail(_ error: Error) {
        _ = detach(error)
        state = .failed(error.localizedDescription)
    }

    public func terminate(turns: [String: String], pauseGoals: [String], completion: @escaping @Sendable () -> Void) {
        var frames: [JSON] = []
        func append(_ name: String, _ params: JSON) {
            frames.append(["id": .int(nextID), "method": .string(name), "params": params])
            nextID += 1
        }
        for thread in pauseGoals {
            append("thread/goal/set", ["threadId": .string(thread), "origin": "user", "status": "paused"])
        }
        for (thread, turn) in turns {
            append("turn/interrupt", ["threadId": .string(thread), "turnId": .string(turn)])
        }
        for event in Array(inbound.values) {
            if let approval = Approval(event) { try? respond(approval, with: .cancel) }
        }
        channel?.sendBeforeExit(frames)
        let old = detach(StudioError("应用正在退出。"))
        state = .offline
        if let old { old.afterExit(completion) } else { completion() }
    }

    public func disconnect() async {
        for event in Array(inbound.values) {
            if let approval = Approval(event) { try? respond(approval, with: .cancel) }
        }
        let old = detach(StudioError("Codex 已断开。"))
        state = .offline
        await old?.waitForExit()
    }

    deinit { eventLoop?.cancel(); channel?.close() }
}
