import Foundation

/// 保留精简块级解析模型以兼容既有测试与外部工具调用
public enum MarkdownBlock: Identifiable, Equatable, Sendable {
    case heading(level: Int, text: String, index: Int)
    case paragraph(text: String, index: Int)
    case bulletItem(text: String, index: Int)
    case numberedItem(number: String, text: String, index: Int)
    case quote(text: String, index: Int)
    case codeBlock(language: String, code: String, index: Int)

    public var id: Int {
        switch self {
        case .heading(_, _, let i), .paragraph(_, let i), .bulletItem(_, let i),
             .numberedItem(_, _, let i), .quote(_, let i), .codeBlock(_, _, let i):
            return i
        }
    }
}

public enum NativeMarkdownParser {
    public static func parse(_ markdown: String) -> [MarkdownBlock] {
        let lines = markdown.components(separatedBy: .newlines)
        var blocks: [MarkdownBlock] = []
        var index = 0
        var idx = 0
        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                idx += 1
                while idx < lines.count && !lines[idx].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[idx])
                    idx += 1
                }
                blocks.append(.codeBlock(language: lang, code: codeLines.joined(separator: "\n"), index: index))
                index += 1
                idx += 1
                continue
            }
            if trimmed.isEmpty { idx += 1; continue }
            if trimmed.hasPrefix("### ") {
                blocks.append(.heading(level: 3, text: String(trimmed.dropFirst(4)), index: index))
            } else if trimmed.hasPrefix("## ") {
                blocks.append(.heading(level: 2, text: String(trimmed.dropFirst(3)), index: index))
            } else if trimmed.hasPrefix("# ") {
                blocks.append(.heading(level: 1, text: String(trimmed.dropFirst(2)), index: index))
            } else if trimmed.hasPrefix("> ") {
                blocks.append(.quote(text: String(trimmed.dropFirst(2)), index: index))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                blocks.append(.bulletItem(text: String(trimmed.dropFirst(2)), index: index))
            } else if let dotRange = trimmed.range(of: ". "),
                      trimmed[..<dotRange.lowerBound].allSatisfy(\.isNumber),
                      !trimmed[..<dotRange.lowerBound].isEmpty {
                blocks.append(.numberedItem(
                    number: String(trimmed[..<dotRange.lowerBound]),
                    text: String(trimmed[dotRange.upperBound...]),
                    index: index
                ))
            } else {
                blocks.append(.paragraph(text: line, index: index))
            }
            index += 1
            idx += 1
        }
        return blocks
    }
}
