import Foundation
import Observation
import StudioCore

@MainActor @Observable final class ProjectSpace: Identifiable {
    let root: URL
    nonisolated var id: String { root.path }
    var name: String { root.lastPathComponent }
    var sessions: [ChatSession] = []
    var expanded = true
    var nextCursor: String?
    var refreshing = false
    var error: String?

    init(_ root: URL) { self.root = root }
}

@MainActor @Observable final class ChatSession: Identifiable {
    let id = UUID()
    let root: URL
    var threadID: String?
    var title = "新任务"
    var displayTitle: String {
        let first = title.components(separatedBy: CharacterSet(charactersIn: "。！？\n")).first ?? title
        let compact = first.count >= 4 ? first : title
        return compact.count > 38 ? String(compact.prefix(37)) + "…" : compact
    }
    var updated = Date()
    var modelID: String = ""
    var effort = ""
    var access = AccessMode.workspace
    var draft = ""
    var transcript = Transcript()
    var starting = false
    var loading = false
    var loaded = false
    var resumed = false
    var nextCursor: String?
    var turnID: String?
    var stopRequested = false
    var activeSince: Date?
    var error: String?
    var approvals: [Approval] = []
    var goal: Goal?
    var supportsGoals = false
    var unread = false
    var pendingText = ""
    var attachments: [URL] = []
    var skill: JSON?
    var previewFile: ProjectEntry?
    var lastResult = ""
    var active: Bool { starting || turnID != nil || stopRequested }
    var busy: Bool { active || (resumed && goal?.active == true) }
    var status: String {
        if !approvals.isEmpty { return "等待确认" }
        if stopRequested { return "正在停止" }
        if loading { return "载入会话" }
        if starting && turnID == nil { return "准备任务" }
        if turnID != nil { return "运行中" }
        if goal?.active == true { return "目标进行中" }
        if error != nil { return "需要检查" }
        return lastResult.isEmpty ? "就绪" : lastResult
    }

    init(root: URL, summary: ThreadSummary? = nil) {
        self.root = root
        if let summary {
            // Imported threads do not disclose their original access mode in thread/list.
            access = .readOnly
            threadID = summary.id
            title = summary.title
            updated = summary.updated
            modelID = summary.model ?? ""
            effort = summary.effort ?? ""
        } else { loaded = true }
    }

    func resetConnection() {
        if busy { error = "连接已断开，请刷新历史记录以确认任务结果。" }
        transcript.disconnected()
        turnID = nil
        starting = false
        pendingText = ""
        stopRequested = false
        activeSince = nil
        resumed = false
        approvals.removeAll()
        supportsGoals = false
        goal = nil
        if threadID != nil { loaded = false }
    }
}

enum InspectorSection: String, CaseIterable, Identifiable {
    case files = "文件", changes = "差异", console = "终端", activity = "状态"
    var id: Self { self }
    var icon: String {
        switch self {
        case .files: "folder"
        case .changes: "plus.forwardslash.minus"
        case .console: "terminal"
        case .activity: "waveform.path.ecg"
        }
    }
}
