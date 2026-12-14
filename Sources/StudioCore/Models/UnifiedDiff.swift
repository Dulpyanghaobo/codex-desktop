import Foundation

/// File headers may resemble a line that adds "++" or deletes "--" in a hunk.
/// Keep code intact and only collapse Git metadata when the file name is known.
public struct UnifiedDiff: Sendable {
    public enum Kind: Sendable { case added, removed, context, hunk, header }
    public struct Line: Sendable {
        public let text: String
        public let kind: Kind
        public let number: Int?
    }

    public private(set) var lines: [Line] = []
    public private(set) var additions = 0
    public private(set) var deletions = 0
    public private(set) var binary = false

    public init(_ diff: String, fileAlreadyNamed: Bool = false) {
        var old: Int?, new: Int?
        var gitHeader = false
        for row in diff.components(separatedBy: "\n") {
            if row.isEmpty { continue }
            if row.hasPrefix("diff --git ") {
                old = nil
                new = nil
                gitHeader = true
                if fileAlreadyNamed { continue }
            }
            if row.hasPrefix("@@ ") {
                let ranges = row.split(separator: " ", maxSplits: 3)
                if ranges.count >= 3 {
                    old = Int(ranges[1].dropFirst().prefix(while: \.isNumber))
                    new = Int(ranges[2].dropFirst().prefix(while: \.isNumber))
                }
                gitHeader = false
                lines.append(.init(text: row, kind: .hunk, number: nil))
                continue
            }
            if gitHeader && (row.hasPrefix("index ") || row.hasPrefix("--- ") || row.hasPrefix("+++ ")) {
                continue
            }
            if row.hasPrefix("Binary files ") || row == "GIT binary patch" { binary = true }
            if !gitHeader && row.hasPrefix("+") && (new != nil || !row.hasPrefix("+++ ")) {
                additions += 1
                lines.append(.init(text: row, kind: .added, number: new))
                new = Self.increment(new)
            } else if !gitHeader && row.hasPrefix("-") && (old != nil || !row.hasPrefix("--- ")) {
                deletions += 1
                lines.append(.init(text: row, kind: .removed, number: old))
                old = Self.increment(old)
            } else if row.hasPrefix(" ") && new != nil {
                lines.append(.init(text: row, kind: .context, number: new))
                old = Self.increment(old)
                new = Self.increment(new)
            } else {
                lines.append(.init(text: row, kind: .header, number: nil))
            }
        }
    }

    private static func increment(_ value: Int?) -> Int? {
        guard let value, value < Int.max else { return nil }
        return value + 1
    }
}
