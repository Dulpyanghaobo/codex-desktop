import Foundation

public enum MarkdownBlock: Equatable, Sendable {
    case code(String, String)
    case paragraph(String, Int)
    case table(MarkdownTable)
    case quote(String)
    case rule

    public static func parse(_ text: String) -> [Self] {
        let source = text.components(separatedBy: .newlines)
        var result: [Self] = []
        var lines: [String] = [], fence: String?, language = ""
        func flush() {
            if !lines.isEmpty { result.append(.paragraph(lines.joined(separator: "\n"), 0)) }
            lines.removeAll(keepingCapacity: true)
        }
        var index = 0
        while index < source.count {
            let raw = source[index]
            let line = raw.trimmingCharacters(in: .whitespaces)
            index += 1
            if let marker = fence {
                if line.hasPrefix(marker) && line.allSatisfy({ $0 == marker.first }) {
                    result.append(.code(language, lines.joined(separator: "\n")))
                    lines.removeAll(keepingCapacity: true)
                    fence = nil
                } else { lines.append(raw) }
            } else if let first = line.first, (first == "\u{60}" || first == "~"), line.prefix(while: { $0 == first }).count >= 3 {
                flush()
                let prefix = line.prefix(while: { $0 == first })
                fence = String(prefix)
                language = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            } else if line.isEmpty { flush() }
            else if line.contains("|"), index < source.count,
                    let table = MarkdownTable.parse(source, index: &index) {
                flush()
                result.append(.table(table))
            } else if line.hasPrefix("#"), line.drop(while: { $0 == "#" }).first == " " {
                flush()
                let depth = line.prefix(while: { $0 == "#" }).count
                result.append(.paragraph(String(line.dropFirst(depth + 1)), depth))
            } else if ["---", "***", "___"].contains(line) {
                flush()
                result.append(.rule)
            } else if line.hasPrefix("> ") {
                flush()
                result.append(.quote(String(line.dropFirst(2))))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                let body = line.dropFirst(2)
                let indent = raw.prefix(while: \.isWhitespace)
                if body.hasPrefix("[ ] ") { lines.append(indent + "☐  " + body.dropFirst(4)) }
                else if body.hasPrefix("[x] ") || body.hasPrefix("[X] ") { lines.append(indent + "☑  " + body.dropFirst(4)) }
                else { lines.append(indent + "•  " + body) }
            } else { lines.append(raw) }
        }
        if fence != nil { result.append(.code(language, lines.joined(separator: "\n"))) }
        else { flush() }
        return result
    }
}

public struct MarkdownTable: Equatable, Sendable {
    public enum Column: Sendable { case left, right, center }
    public let header: [String]
    public let columns: [Column]
    public let rows: [[String]]

    /// Require a separator row. A shell pipeline or Swift operator alone is not a table.
    static func parse(_ lines: [String], index: inout Int) -> Self? {
        let separator = lines[index]
        guard separator.contains("|"), separator.contains("-"),
              separator.allSatisfy({ $0.isWhitespace || "|:-".contains($0) }) else { return nil }
        let header = cells(lines[index - 1])
        let columns = cells(separator)
        guard header.count == columns.count, (1...24).contains(columns.count) else { return nil }
        var alignment: [Column] = []
        for marker in columns {
            var rule = marker[...]
            if rule.first == ":" { rule.removeFirst() }
            if rule.last == ":" { rule.removeLast() }
            guard !rule.isEmpty, rule.allSatisfy({ $0 == "-" }) else { return nil }
            alignment.append(marker.last == ":" ? marker.first == ":" ? .center : .right : .left)
        }
        index += 1
        var rows: [[String]] = []
        while index < lines.count, lines[index].contains("|") {
            var row = cells(lines[index])
            guard !row.isEmpty, row.count <= columns.count else { break }
            while row.count < columns.count { row.append("") }
            rows.append(row)
            index += 1
        }
        return Self(header: header, columns: alignment, rows: rows)
    }

    private static func cells(_ line: String) -> [String] {
        var result: [String] = []
        var part = ""
        var escaped = false, inCode = false
        var text = line.trimmingCharacters(in: .whitespaces)[...]
        if text.first == "|" { text.removeFirst() }
        for char in text {
            if escaped {
                if char != "|" { part.append("\\") }
                part.append(char)
                escaped = false
            } else if char == "\\" {
                escaped = true
            } else if char == "\u{60}" {
                inCode.toggle()
                part.append(char)
            } else if char == "|" && !inCode {
                result.append(part.trimmingCharacters(in: .whitespaces))
                part = ""
            } else { part.append(char) }
        }
        if escaped { part.append("\\") }
        if !part.isEmpty { result.append(part.trimmingCharacters(in: .whitespaces)) }
        return result
    }
}
