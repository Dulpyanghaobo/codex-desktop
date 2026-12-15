import Foundation

public enum ComposerAction: String, CaseIterable, Identifiable, Sendable {
    case image, goal, plan, attach, paste, files, skills, mcp, prompts, model, permissions, diff, status, usage
    public var id: String { rawValue }
    public var shortcut: String { "/" + rawValue }

    public var title: String {
        switch self {
        case .image: "生成图片"
        case .goal: "创建目标"
        case .plan: "制定计划"
        case .attach: "添加图片或文件"
        case .paste: "粘贴图片"
        case .files: "引用项目文件"
        case .skills: "选择 Skill"
        case .mcp: "MCP 服务"
        case .prompts: "常用提示词"
        case .model: "模型与推理强度"
        case .permissions: "操作范围"
        case .diff: "查看 Git 差异"
        case .status: "任务状态"
        case .usage: "用量与额度"
        }
    }

    public var symbol: String {
        switch self {
        case .image: TaskMode.image.symbol
        case .goal: "target"
        case .plan: TaskMode.plan.symbol
        case .attach: "paperclip"
        case .paste: "doc.on.clipboard"
        case .files: "folder"
        case .skills: "wand.and.stars"
        case .mcp: "point.3.connected.trianglepath.dotted"
        case .prompts: "text.quote"
        case .model: "cpu"
        case .permissions: "checkmark.shield"
        case .diff: "plus.forwardslash.minus"
        case .status: "waveform.path.ecg"
        case .usage: "gauge.with.dots.needle.67percent"
        }
    }

    /// Only match a complete first word. Absolute paths, code and unknown commands
    /// must always remain available as ordinary user text.
    public static func parse(_ draft: String) -> (action: Self, remainder: String)? {
        guard draft.first == "/" else { return nil }
        let name = draft.dropFirst().prefix(while: { !$0.isWhitespace })
        guard let action = Self(rawValue: name.lowercased()) else { return nil }
        let body = draft.dropFirst(name.count + 1).drop(while: \.isWhitespace)
        return (action, String(body))
    }

    public static func suggestions(for draft: String) -> [Self] {
        guard draft.first == "/", draft.utf8.count <= 30, !draft.contains(where: \.isWhitespace) else { return [] }
        return allCases.filter { $0.shortcut.hasPrefix(draft.lowercased()) }
    }
}
