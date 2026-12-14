import Foundation

public struct SavedPrompt: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var body: String
    public init(id: UUID = UUID(), name: String = "", body: String = "") {
        self.id = id; self.name = name; self.body = body
    }
}

/// This file intentionally contains no chat content, account fields, tool output, or secrets.
public struct Workspace: Codable, Equatable, Sendable {
    public var paths: [String]
    public var prompts: [SavedPrompt]
    public init(paths: [String] = [], prompts: [SavedPrompt] = []) {
        self.paths = paths; self.prompts = prompts
    }

    public static func read(at directory: URL) throws -> Self {
        let file = directory.appendingPathComponent("workspace.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return Workspace() }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
    }

    public func save(at directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let file = directory.appendingPathComponent("workspace.json")
        try encoder.encode(self).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
