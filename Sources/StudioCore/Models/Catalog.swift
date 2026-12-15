import Foundation

public struct ServiceTier: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let description: String

    init?(_ raw: JSON) {
        guard let id = raw["id"].string, !id.isEmpty, id != "default",
              let name = raw["name"].string, !name.isEmpty else { return nil }
        self.id = id
        self.name = name
        description = raw["description"].string ?? ""
    }
}

public struct CodexModel: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let isDefault: Bool
    public let efforts: [String]
    public let defaultEffort: String?
    public let acceptsImages: Bool
    public let summary: String
    public let tiers: [ServiceTier]
    public let defaultTier: String?
    public init?(_ json: JSON) {
        guard let value = json["model"].string, !value.isEmpty, json["hidden"].bool != true else { return nil }
        id = value
        name = json["displayName"].string ?? value
        summary = json["description"].string ?? ""
        isDefault = json["isDefault"].bool == true
        var known = Set<String>()
        let supported = json["supportedReasoningEfforts"].array.compactMap { $0["reasoningEffort"].string }
            .filter { !$0.isEmpty && known.insert($0).inserted }
        efforts = supported
        defaultEffort = json["defaultReasoningEffort"].string.flatMap { supported.contains($0) ? $0 : nil } ?? supported.first
        acceptsImages = json["inputModalities"].array.contains("image")
        known.removeAll()
        tiers = json["serviceTiers"].array.compactMap(ServiceTier.init).filter { known.insert($0.id).inserted }
        defaultTier = json["defaultServiceTier"].string
    }

    public func effort(_ preference: String?) -> String? {
        if let preference, efforts.contains(preference) { return preference }
        return defaultEffort
    }

    public func matches(query: String) -> Bool {
        let value = (name + " " + id).lowercased()
        return query.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "-" })
            .allSatisfy { value.contains($0) }
    }

    public func validateTier(_ selected: String?) throws -> JSON? {
        guard let selected else { return nil }
        guard selected == "default" || tiers.contains(where: { $0.id == selected }) else {
            throw StudioError("当前模型不再提供所选速度，请重新选择。")
        }
        return .string(selected)
    }
}

public struct AccountStatus: Sendable {
    public let type: String?
    public let needsLogin: Bool
    public let plan: String?
    public let workspace: String?
    public let email: String?
    init(_ json: JSON) {
        type = json["account"]["type"].string
        needsLogin = type == nil && json["requiresOpenaiAuth"].bool != false
        plan = json["account"]["planType"].nonEmpty
        workspace = json["account"]["workspaceName"].nonEmpty
        email = json["account"]["email"].nonEmpty
    }
}

public enum AccessMode: String, CaseIterable, Codable, Sendable {
    case workspace = "workspace-write"
    case readOnly = "read-only"
    case fullAccess = "danger-full-access"
    public static let protectedModes: [AccessMode] = [.workspace, .readOnly]
    /// Full access is an explicit, in-memory grant for a single conversation.
    public var restored: AccessMode { self == .fullAccess ? .readOnly : self }
    public var approvalPolicy: JSON { self == .fullAccess ? "never" : "untrusted" }
    public var title: String {
        switch self {
        case .workspace: "项目内编辑"
        case .readOnly: "只读"
        case .fullAccess: "YOLO · 完全访问"
        }
    }
    public var policy: JSON {
        if self == .fullAccess { return ["type": "dangerFullAccess"] }
        if self == .readOnly { return ["type": "readOnly", "networkAccess": false] }
        return ["type": "workspaceWrite", "writableRoots": [], "networkAccess": false,
                "excludeTmpdirEnvVar": true, "excludeSlashTmp": true]
    }
}

public enum TaskMode: String, Sendable, CaseIterable {
    case standard, plan, image
    public var title: String {
        switch self {
        case .standard: "对话"
        case .plan: "制定计划"
        case .image: "生成图片"
        }
    }
    public var symbol: String {
        switch self {
        case .standard: "bubble.left"
        case .plan: "list.bullet.clipboard"
        case .image: "photo.badge.plus"
        }
    }
    public var placeholder: String {
        switch self {
        case .standard: "描述任务，输入 / 选择操作，或拖入文件"
        case .plan: "说明要解决的问题，让 Codex 先制定计划"
        case .image: "描述想生成的画面、风格和比例，也可以添加参考图"
        }
    }

    public func collaboration(model: String, effort: String?) -> JSON {
        ["mode": self == .plan ? "plan" : "default",
         "settings": ["model": .string(model), "reasoning_effort": effort.map(JSON.string) ?? .null,
                      "developer_instructions": .null]]
    }

    public static let imageInstruction = "请直接使用 Codex 内置 image_gen 图片生成工具生成并返回图片。不要用脚本、网页或文字说明代替图片。如工具不可用，请说明原因。用户的画面要求如下。\n\n"
    public func inputText(_ text: String) -> String {
        self == .image ? Self.imageInstruction + text : text
    }

    public static func displayText(_ value: String) -> String {
        guard value.hasPrefix(imageInstruction) else { return value }
        return "生成图片 · " + value.dropFirst(imageInstruction.count)
    }
}

public struct ServerFeatures: Sendable, Equatable {
    public var plans: Bool
    public var goals: Bool
    public var images: Bool
    public var fullAccess: Bool
    public init(plans: Bool = false, goals: Bool = false, images: Bool = false, fullAccess: Bool = false) {
        self.plans = plans
        self.goals = goals
        self.images = images
        self.fullAccess = fullAccess
    }
}

public struct ThreadSummary: Identifiable, Hashable, Sendable {
    public let id: String
    public let cwd: String
    public let title: String
    public let updated: Date
    public let model: String?
    public let effort: String?
    public let active: Bool
    public init?(_ json: JSON) {
        guard let id = json["id"].string, let cwd = json["cwd"].string else { return nil }
        self.id = id
        self.cwd = cwd
        let text = [json["name"], json["preview"]].compactMap(\.string)
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? "新任务"
        title = String(TaskMode.displayText(text).prefix(120)).replacingOccurrences(of: "\n", with: " ")
        updated = Date(timeIntervalSince1970: Double(json["updatedAt"].int ?? 0))
        model = json["model"].string
        effort = json["reasoningEffort"].string
        active = json["status"]["type"].string == "active"
    }
}

public struct Goal: Equatable, Sendable {
    public let objective: String
    public let status: String
    public let used: Int
    public let budget: Int?
    public init?(_ json: JSON) {
        guard let objective = json["objective"].string, let status = json["status"].string else { return nil }
        self.objective = objective
        self.status = status
        used = json["tokensUsed"].int ?? 0
        budget = json["tokenBudget"].int
    }
    public var active: Bool { status == "active" }
}
