import AppKit
import NotchPanelCore

struct MarkdownTable {
    let alignments: [NSTextAlignment]
    /// 保留表头和分隔行，便于编辑时还原原始行号与光标位置。
    let rows: [MarkdownTableRow]
}

struct MarkdownTableRow {
    let lineIndex: Int
    /// 原文中的 UTF-16 范围，去除两端留白，保留转义符与行内语法。
    let cells: [NSRange]
}

enum MarkdownTableParser {
    static let maxColumns = 12

    static func parse(_ text: NSString, document: MarkdownDocumentParseResult) -> [MarkdownTable] {
        let lines = document.lines
        guard lines.count >= 2, text.range(of: "|").location != NSNotFound else { return [] }
        var tables: [MarkdownTable] = []
        var start = 0
        while start + 1 < lines.count {
            guard let (divider, alignments) = separator(lines[start + 1], in: text),
                  let header = split(lines[start], in: text), header.cells.count == alignments.count else {
                start += 1
                continue
            }
            var rows = [header, divider]
            start += 2
            while start < lines.count, let row = split(lines[start], in: text),
                  row.cells.count == alignments.count {
                // 相邻两张表即使没有空行，也不要把下一张表的表头当成数据行。
                if start + 1 < lines.count, let (_, next) = separator(lines[start + 1], in: text),
                   next.count == row.cells.count { break }
                rows.append(row)
                start += 1
            }
            tables.append(MarkdownTable(alignments: alignments, rows: rows))
        }
        return tables
    }

    /// 仅在新写的完整表头末尾按回车时补齐分隔行和第一行。原有内容只读解析。
    static func completeHeader(_ text: NSString, line: MarkdownLineInfo, columnLimit: Int) -> MarkdownTextEdit? {
        let end = NSMaxRange(line.lineRange)
        guard end <= text.length, line.lineRange.length >= 5,
              text.character(at: line.lineRange.location) == 124, text.character(at: end - 1) == 124,
              let header = split(line, in: text), header.cells.count >= 2,
              header.cells.count <= columnLimit, header.cells.allSatisfy({ $0.length > 0 }),
              separator(line, in: text) == nil else { return nil }
        let newline = line.hasTrailingNewline ? text.substring(with: NSRange(
            location: end, length: NSMaxRange(line.fullLineRange) - end)) : "\n"
        let prefix = newline + "|" + String(repeating: " --- |", count: header.cells.count) + newline + "|"
        let insertion = prefix + String(repeating: "  |", count: header.cells.count)
        return MarkdownTextEdit(replaceRange: NSRange(location: end, length: 0), replacement: insertion,
                                selectedRange: NSRange(location: end + prefix.utf16.count + 2, length: 0))
    }

    private static func separator(_ line: MarkdownLineInfo, in text: NSString) -> (MarkdownTableRow, [NSTextAlignment])? {
        guard line.kind == .paragraph, NSMaxRange(line.lineRange) <= text.length,
              text.range(of: "---", options: .literal, range: line.lineRange).location != NSNotFound,
              let row = split(line, in: text) else { return nil }
        var alignments: [NSTextAlignment] = []
        for cell in row.cells {
            guard cell.length >= 3 else { return nil }
            let left = text.character(at: cell.location) == 0x3A
            let right = text.character(at: NSMaxRange(cell) - 1) == 0x3A
            let first = cell.location + (left ? 1 : 0)
            let end = NSMaxRange(cell) - (right ? 1 : 0)
            guard end - first >= 3, (first..<end).allSatisfy({ text.character(at: $0) == 0x2D }) else { return nil }
            alignments.append(right ? (left ? .center : .right) : .left)
        }
        return (row, alignments)
    }

    private static func split(_ line: MarkdownLineInfo, in text: NSString) -> MarkdownTableRow? {
        guard line.kind == .paragraph, !line.isVirtualEOF, NSMaxRange(line.lineRange) <= text.length else { return nil }
        let range = trimmed(line.lineRange, in: text)
        let end = NSMaxRange(range)
        var cells: [NSRange] = []
        var start = range.location
        var cursor = start
        var spanIndex = 0
        // 行内解析器已处理等长反引号、嵌套和转义。只跳过完整代码和链接，不跳过整段粗体。
        while cursor < end {
            while spanIndex < line.inlineSpans.count, line.inlineSpans[spanIndex].fullRange.location <= cursor {
                let span = line.inlineSpans[spanIndex]
                spanIndex += 1
                switch span.kind {
                case .inlineCode, .link:
                    cursor = max(cursor, NSMaxRange(span.fullRange))
                default: break
                }
            }
            guard cursor < end else { break }
            switch text.character(at: cursor) {
            case 0x5C: // 跳过反斜杠和下一个字符，偶数个反斜杠后的竖线仍是分隔符。
                cursor += 2
                continue
            case 0x7C:
                if cursor != range.location {
                    guard cells.count < maxColumns else { return nil }
                    cells.append(trimmed(NSRange(location: start, length: cursor - start), in: text))
                }
                start = cursor + 1
            default: break
            }
            cursor += 1
        }
        guard start > range.location else { return nil }
        if start < end { cells.append(trimmed(NSRange(location: start, length: end - start), in: text)) }
        // 单列表格必须有完整外框，避免将普通段落识别为表格行。
        guard !cells.isEmpty, cells.count <= maxColumns,
              cells.count > 1 || (text.character(at: range.location) == 0x7C && start == end) else { return nil }
        return MarkdownTableRow(lineIndex: line.lineIndex, cells: cells)
    }

    private static func trimmed(_ range: NSRange, in text: NSString) -> NSRange {
        func isSpace(_ index: Int) -> Bool {
            guard let scalar = Unicode.Scalar(text.character(at: index)) else { return false }
            return CharacterSet.whitespaces.contains(scalar)
        }
        var start = range.location
        var end = NSMaxRange(range)
        while start < end && isSpace(start) { start += 1 }
        while end > start && isSpace(end - 1) { end -= 1 }
        return NSRange(location: start, length: end - start)
    }
}
