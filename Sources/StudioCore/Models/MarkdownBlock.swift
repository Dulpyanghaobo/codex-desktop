import Foundation

public enum MarkdownBlock: Equatable {
    case code(String, String)
    case paragraph(String, Int)

    public static func parse(_ text: String) -> [Self] {
        var result: [Self] = []
        var lines: [String] = [], fence: String?, language = ""
        func flush() {
            if !lines.isEmpty { result.append(.paragraph(lines.joined(separator: "\n"), 0)) }
            lines.removeAll()
        }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let marker = fence {
                if line.hasPrefix(marker) && line.allSatisfy({ $0 == marker.first }) {
                    result.append(.code(language, lines.joined(separator: "\n")))
                    lines.removeAll()
                    fence = nil
                } else { lines.append(raw) }
            } else if let first = line.first, (first == "\u{60}" || first == "~"), line.prefix(while: { $0 == first }).count >= 3 {
                flush()
                let prefix = line.prefix(while: { $0 == first })
                fence = String(prefix)
                language = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            } else if line.isEmpty { flush() }
            else if line.hasPrefix("#"), line.drop(while: { $0 == "#" }).first == " " {
                flush()
                let depth = line.prefix(while: { $0 == "#" }).count
                result.append(.paragraph(String(line.dropFirst(depth + 1)), depth))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                lines.append("•  " + String(line.dropFirst(2)))
            } else { lines.append(raw) }
        }
        if fence != nil { result.append(.code(language, lines.joined(separator: "\n"))) }
        else { flush() }
        return result
    }
}
