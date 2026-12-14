import Foundation

/// Frame bytes before decoding so a split UTF-8 scalar is never lost or replaced.
struct JSONLines {
    private var fragment = Data()
    var maxBytes = 64 * 1024 * 1024

    mutating func append(_ chunk: Data, emit: (JSON) throws -> Void) throws {
        var offset = chunk.startIndex
        while offset < chunk.endIndex {
            let newline = chunk[offset...].firstIndex(of: 0x0a)
            let end = newline ?? chunk.endIndex
            guard end - offset <= maxBytes - fragment.count else {
                throw StudioError("Codex 单条消息超过安全上限，请重新连接。")
            }
            fragment.append(chunk[offset..<end])
            guard let newline else { return }
            if fragment.last == 0x0d { fragment.removeLast() }
            if !fragment.isEmpty {
                let message = try JSONDecoder().decode(JSON.self, from: fragment)
                guard case .object = message else { throw StudioError("收到无效的 JSON-RPC 消息。") }
                try emit(message)
            }
            fragment.removeAll(keepingCapacity: fragment.count < 256 * 1024)
            offset = chunk.index(after: newline)
        }
    }

    var isEmpty: Bool { fragment.isEmpty }
}
