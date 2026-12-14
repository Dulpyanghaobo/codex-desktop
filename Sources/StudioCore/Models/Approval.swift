import Foundation

public struct Approval: Identifiable, Hashable, Sendable {
    public enum Answer: Equatable, Sendable {
        case allowOnce, decline, cancel, input([String: String])
    }
    public let id: JSON
    public let method: String
    public let params: JSON
    public var threadID: String? { params["threadId"].string ?? params["conversationId"].string }
    public var itemID: String? { params["itemId"].string ?? params["callId"].string }
    public var isInput: Bool { method == "item/tool/requestUserInput" }
    public var isMCP: Bool { method == "mcpServer/elicitation/request" }
    public var isPermission: Bool { method == "item/permissions/requestApproval" }
    public var isPatch: Bool { method == "item/fileChange/requestApproval" || method == "applyPatchApproval" }
    public var isHumanCommand: Bool { params["kind"].string == "humanCommand" }
    public var questions: [JSON] { params["questions"].array }
    public var containsSecret: Bool { questions.contains { $0["isSecret"].bool == true } }

    public init?(_ event: CodexEvent) {
        guard let id = event.requestID, Self.supports(event.method) else { return nil }
        self.id = id
        method = event.method
        params = event.params
    }

    public static func supports(_ method: String) -> Bool {
        switch method {
        case "item/commandExecution/requestApproval", "item/fileChange/requestApproval",
             "item/permissions/requestApproval", "item/tool/requestUserInput",
             "mcpServer/elicitation/request", "execCommandApproval", "applyPatchApproval": return true
        default: return false
        }
    }

    public var title: String {
        if isInput { return "Codex 需要补充信息" }
        if isPatch { return "允许本次文件修改？" }
        if isPermission { return "授予本轮额外权限？" }
        if isMCP { return "MCP 请求 · " + (params["serverName"].string ?? "") }
        if let host = params["networkApprovalContext"]["host"].string { return "允许访问 \(host)？" }
        if isHumanCommand { return "此命令需要本人确认" }
        return params["kind"].string == "writeStdin" ? "允许写入终端？" : "允许执行此命令？"
    }

    public var details: String {
        var parts: [String] = []
        if let net = params["networkApprovalContext"].object["host"]?.string {
            parts.append((params["networkApprovalContext"]["protocol"].string ?? "") + " · " + net)
        }
        if let cmd = params["command"].string { parts.append(cmd) }
        if !params["command"].array.isEmpty { parts.append(params["command"].pretty) }
        if let cwd = params["cwd"].string { parts.append("目录  " + cwd) }
        if let reason = params["reason"].string ?? params["message"].string { parts.append(reason) }
        if let root = params["grantRoot"].string { parts.append("请求扩展可写目录  " + root) }
        for key in ["permissions", "additionalPermissions", "fileChanges"] where params[key] != .null {
            parts.append(params[key].pretty)
        }
        if isMCP && !canAllow { parts.append("此客户端不会代填凭证或打开外部授权链接。") }
        if containsSecret { parts.append("此客户端不收集密钥，请使用官方认证流程。") }
        return parts.joined(separator: "\n")
    }

    private func allows(_ value: String) -> Bool {
        if case .array(let choices) = params["availableDecisions"] {
            return choices.contains(.string(value))
        }
        return true
    }

    public var canAllow: Bool {
        if isInput { return !containsSecret && !questions.isEmpty }
        if isMCP {
            return params["mode"].string == "form" && params["requestedSchema"]["type"].string == "object"
                && params["requestedSchema"]["properties"].object.isEmpty
                && params["requestedSchema"]["required"].array.isEmpty
        }
        if isPatch { return params["grantRoot"] == .null }
        if isPermission { return !params["permissions"].object.isEmpty }
        return allows("accept") && (params["command"].string != nil || !params["command"].array.isEmpty
                                     || params["networkApprovalContext"]["host"].string != nil)
    }
    public var canDecline: Bool { !isInput && allows("decline") }
    public var canCancel: Bool { allows("cancel") }

    public func result(for answer: Answer) throws -> JSON {
        if (answer == .allowOnce && (!canAllow || isInput)) || (answer == .decline && !canDecline)
            || (answer == .cancel && !canCancel) { throw StudioError("该请求不支持此决定。") }
        if case .input(let fields) = answer {
            guard isInput, canAllow else { throw StudioError("无法提交此输入。") }
            var values: [String: JSON] = [:]
            for question in questions {
                guard let id = question["id"].string, let value = fields[id],
                      !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw StudioError("请回答所有问题。")
                }
                values[id] = ["answers": [.string(value)]]
            }
            return ["answers": .object(values)]
        }
        if isInput { return ["answers": [:]] }
        if isPermission {
            let permitted = params["permissions"].object.filter { ["network", "fileSystem"].contains($0.key) && $0.value != .null }
            return ["permissions": answer == .allowOnce ? .object(permitted) : [:], "scope": "turn"]
        }
        let decision: JSON = answer == .allowOnce ? "accept" : answer == .decline ? "decline" : "cancel"
        if isMCP { return ["action": decision, "content": answer == .allowOnce ? [:] : .null, "_meta": .null] }
        if method == "execCommandApproval" || method == "applyPatchApproval" {
            return ["decision": answer == .allowOnce ? "approved" : answer == .decline
                    ? ["denied": ["rejection": "Declined by user"]] : "abort"]
        }
        return ["decision": decision]
    }
}
