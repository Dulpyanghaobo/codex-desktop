import Foundation

public struct TranscriptItem: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case user, assistant, command, patch, tool, plan, image, notice }
    public let turnID: String
    public let itemID: String
    public var id: String { turnID + "/" + itemID }
    public var kind: Kind
    public var text: String
    public var detail: String
    public var status: String
    public var paths: [String]
    public var duration: Int?
    public var exitCode: Int?
    public var isCommentary = false
    public private(set) var repeatedInFinal = false
    public var summary: String?
    public var image: GeneratedImage?

    public init(turn: String, item: String, kind: Kind, text: String = "", detail: String = "",
                status: String = "", paths: [String] = [], duration: Int? = nil, exitCode: Int? = nil) {
        turnID = turn
        itemID = item
        self.kind = kind
        self.text = text
        self.detail = detail
        self.status = status
        self.paths = paths
        self.duration = duration
        self.exitCode = exitCode
    }

    public var running: Bool { status == "inProgress" || status == "running" || status == "in_progress" || status == "generating" }
    public var failed: Bool { ["declined", "failed", "error", "interrupted", "cancelled", "disconnected"].contains(status) || (exitCode ?? 0) != 0 }

    fileprivate mutating func checkRepetition(in final: TranscriptItem) {
        guard isCommentary, !text.isEmpty, turnID == final.turnID, final.kind == .assistant,
              !final.isCommentary, !final.running, !final.failed else { return }
        repeatedInFinal = final.text == text || final.text.hasPrefix(text + "\n")
    }

    static func bounded(_ value: String) -> String {
        guard value.utf8.count > 256 * 1024 else { return value }
        return "… 较早的输出已折叠 …\n" + String(decoding: value.utf8.suffix(240 * 1024), as: UTF8.self)
    }

    mutating func patch(_ changes: [JSON]) {
        paths = changes.compactMap { $0["path"].string }
        text = paths.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: "、")
        detail = Self.bounded(changes.map { change in
            let path = change["path"].string ?? ""
            let move = change["kind"]["move_path"].string.map { " → " + $0 } ?? ""
            return (change["kind"]["type"].string ?? "") + "  " + path + move + "\n" + (change["diff"].string ?? "")
        }.joined(separator: "\n"))
    }

    init?(turn: String, raw: JSON, completed: Bool) {
        guard let id = raw["id"].string, let type = raw["type"].string else { return nil }
        self.init(turn: turn, item: id, kind: .tool, status: raw["status"].string ?? (completed ? "completed" : "inProgress"),
                  duration: raw["durationMs"].int, exitCode: raw["exitCode"].int)
        switch type {
        case "userMessage":
            kind = .user
            text = raw["content"].array.compactMap { part -> String? in
                switch part["type"] {
                case "text": return part["text"].string.map(TaskMode.displayText)
                case "localImage", "localAudio": return part["path"].string.map { "附件 · " + URL(fileURLWithPath: $0).lastPathComponent }
                case "image": return "图片附件"
                case "skill", "mention": return part["name"].string.map { "@" + $0 }
                default: return nil
                }
            }.joined(separator: "\n")
        case "agentMessage", "plan":
            kind = type == "agentMessage" ? .assistant : .plan
            text = raw["text"].string ?? ""
            isCommentary = raw["phase"] == "commentary"
        case "commandExecution":
            kind = .command
            text = raw["command"].string ?? ""
            let actions = raw["commandActions"].array
            if !actions.isEmpty && actions.allSatisfy({ $0["type"] == "read" }) {
                let files = actions.compactMap { $0["name"].string }
                if !files.isEmpty { summary = "读取  " + files.joined(separator: "、") }
            } else if actions.count == 1, let action = actions.first {
                switch action["type"] {
                case "listFiles": summary = "浏览目录  " + (action["path"].string ?? ".")
                case "search": summary = "搜索  " + (action["query"].string ?? action["command"].string ?? "")
                default: break
                }
            }
            detail = Self.bounded(raw["aggregatedOutput"].string ?? "")
        case "fileChange":
            kind = .patch
            patch(raw["changes"].array)
        case "mcpToolCall", "dynamicToolCall", "collabAgentToolCall":
            text = [raw["server"].string ?? raw["namespace"].string, raw["tool"].string].compactMap { $0 }.joined(separator: " · ")
            let failure = raw["error"]["message"].string
            let output = (raw["result"]["content"].array + raw["contentItems"].array).compactMap { $0["text"].string }
            detail = Self.bounded(failure ?? output.joined(separator: "\n"))
        case "webSearch": text = "搜索 · " + (raw["query"].string ?? "")
        case "imageView": text = "查看图片"; detail = raw["path"].string ?? ""
        case "imageGeneration":
            kind = .image
            text = "生成图片"
            image = GeneratedImage(raw)
            if let failure = raw["failure"]["type"].string {
                status = "failed"
                detail = failure == "usageLimitExceeded" ? "图片生成额度已用尽。" : "图片生成失败（\(failure)）。"
            }
        case "contextCompaction": text = "压缩上下文"
        case "enteredReviewMode", "exitedReviewMode": text = raw["review"].string ?? "代码审查"
        default: return nil // Do not display or persist hidden reasoning or raw model frames.
        }
    }
}

/// Values are snapshots from the server. Streaming text length is not a token count.
public struct TokenUsage: Equatable, Sendable {
    public let total: Int
    public let last: Int
    public let window: Int?

    init?(_ payload: JSON) {
        guard let total = payload["total"]["totalTokens"].int, total >= 0,
              let last = payload["last"]["totalTokens"].int, last >= 0 else { return nil }
        self.total = total
        self.last = last
        window = payload["modelContextWindow"].int.flatMap { $0 > 0 ? $0 : nil }
    }
}

/// The same reducer hydrates paged official history and consumes live events.
/// A final snapshot replaces the streamed body instead of appending it twice.
public struct Transcript: Sendable {
    public private(set) var items: [TranscriptItem] = []
    public private(set) var diff: String = ""
    public private(set) var plan: [JSON] = []
    public private(set) var usage: TokenUsage?
    public private(set) var routedModel: String?
    public private(set) var revision = 0
    private var latestTurn: String?
    private var index: [String: Int] = [:]

    public init() {}

    public mutating func disconnected() {
        for i in items.indices where items[i].running { items[i].status = "disconnected" }
        revision += 1
    }

    public mutating func prepend(_ turns: [JSON]) {
        var older = Transcript()
        for turn in turns {
            guard let id = turn["id"].string else { continue }
            for raw in turn["items"].array {
                guard let item = TranscriptItem(turn: id, raw: raw, completed: true) else { continue }
                older.upsert(item)
            }
            if turn["status"] == "interrupted" || turn["status"] == "failed" {
                older.finish(turn)
            }
        }
        if items.isEmpty {
            items = older.items
            index = older.index
            revision += 1
            return
        }
        let existing = Set(items.map(\.id))
        items.insert(contentsOf: older.items.filter { !existing.contains($0.id) }, at: 0)
        index = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($0.element.id, $0.offset) })
        revision += 1
    }

    private mutating func upsert(_ item: TranscriptItem) {
        if let i = index[item.id] {
            var updated = item
            if updated.text.isEmpty { updated.text = items[i].text }
            if updated.detail.isEmpty { updated.detail = items[i].detail }
            if updated.paths.isEmpty { updated.paths = items[i].paths }
            if updated.summary == nil { updated.summary = items[i].summary }
            items[i] = updated
        } else {
            index[item.id] = items.count
            items.append(item)
        }
        if item.kind == .assistant, !item.running, !item.isCommentary,
           let i = index[item.id], i > 0, items[i - 1].isCommentary {
            let final = items[i]
            items[i - 1].checkRepetition(in: final)
        }
        revision += 1
    }

    private mutating func finish(_ turn: JSON) {
        guard let id = turn["id"].string, let status = turn["status"].string else { return }
        for i in items.indices where items[i].turnID == id && items[i].running { items[i].status = status }
        if status == "interrupted" || status == "failed" {
            let reason = status == "interrupted" ? "任务已停止" : turn["error"]["message"].string ?? "本轮任务失败"
            upsert(TranscriptItem(turn: id, item: "studio-status", kind: .notice, text: reason, status: status))
        }
        revision += 1
    }

    public mutating func receive(_ event: CodexEvent) {
        let p = event.params
        guard let turn = event.turnID else { return }
        switch event.method {
        case "turn/started":
            latestTurn = turn
            routedModel = nil
            diff = ""
            plan = []
            revision += 1
        case "thread/tokenUsage/updated":
            if (latestTurn == nil || turn == latestTurn), let value = TokenUsage(p["tokenUsage"]) { usage = value }
        case "model/rerouted":
            guard latestTurn == turn, let model = p["toModel"].string, !model.isEmpty else { return }
            routedModel = model
            upsert(TranscriptItem(turn: turn, item: "studio-reroute", kind: .notice,
                                  text: "Codex 已将本轮切换到 " + model, status: "rerouted"))
        case "turn/completed": finish(p["turn"])
        case "turn/diff/updated": diff = TranscriptItem.bounded(p["diff"].string ?? ""); revision += 1
        case "turn/plan/updated": plan = p["plan"].array; revision += 1
        case "item/started", "item/completed":
            if let item = TranscriptItem(turn: turn, raw: p["item"], completed: event.method == "item/completed") {
                upsert(item)
            }
        case "item/fileChange/patchUpdated", "item/fileChange/outputDelta", "item/commandExecution/outputDelta",
             "item/agentMessage/delta", "item/plan/delta", "item/mcpToolCall/progress":
            guard let item = p["itemId"].string else { return }
            let key = turn + "/" + item
            if index[key] == nil {
                let kind: TranscriptItem.Kind
                switch event.method {
                case "item/agentMessage/delta": kind = .assistant
                case "item/plan/delta": kind = .plan
                case "item/commandExecution/outputDelta": kind = .command
                case "item/mcpToolCall/progress": kind = .tool
                default: kind = .patch
                }
                upsert(.init(turn: turn, item: item, kind: kind, status: "inProgress"))
            }
            guard let i = index[key] else { return }
            let delta = p["delta"].string ?? p["message"].string ?? ""
            if event.method == "item/fileChange/patchUpdated" {
                items[i].patch(p["changes"].array)
            } else if items[i].kind == .assistant || items[i].kind == .plan {
                items[i].text.append(delta)
            } else {
                items[i].detail.append(delta)
                if items[i].detail.utf8.count > 256 * 1024 {
                    items[i].detail = TranscriptItem.bounded(items[i].detail)
                }
            }
            revision += 1
        default: break
        }
    }
}
