import Foundation

public struct CodexModel: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let isDefault: Bool
    public let efforts: [String]
    public let defaultEffort: String?
    public let acceptsImages: Bool
    public init?(_ json: JSON) {
        guard let value = json["model"].string, !value.isEmpty, json["hidden"].bool != true else { return nil }
        id = value
        name = json["displayName"].string ?? value
        isDefault = json["isDefault"].bool == true
        let supported = json["supportedReasoningEfforts"].array.compactMap { $0["reasoningEffort"].string }
        efforts = supported
        defaultEffort = json["defaultReasoningEffort"].string.flatMap { supported.contains($0) ? $0 : nil } ?? supported.first
        acceptsImages = json["inputModalities"].array.contains("image")
    }

    public func effort(_ preference: String?) -> String? {
        if let preference, efforts.contains(preference) { return preference }
        return defaultEffort
    }
}

public struct AccountStatus: Sendable {
    public let type: String?
    public let needsLogin: Bool
    init(_ json: JSON) {
        type = json["account"]["type"].string
        needsLogin = type == nil && json["requiresOpenaiAuth"].bool != false
    }
}

public enum AccessMode: String, CaseIterable, Codable, Sendable {
    case workspace = "workspace-write"
    case readOnly = "read-only"
    public var title: String { self == .workspace ? "项目内编辑" : "只读" }
    public var policy: JSON {
        if self == .readOnly { return ["type": "readOnly", "networkAccess": false] }
        return ["type": "workspaceWrite", "writableRoots": [], "networkAccess": false,
                "excludeTmpdirEnvVar": true, "excludeSlashTmp": true]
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
        title = String(text.prefix(120)).replacingOccurrences(of: "\n", with: " ")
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
