import AppKit
import NotchPanelCore

enum MarkdownTableAction: Equatable {
    case insertRow, deleteRow, insertColumn, deleteColumn
    case align(NSTextAlignment)
    case deleteTable
}

/// 只计算对原文的一次替换，不改变 NSTextStorage、选区或撤销栈。
enum MarkdownTableEdits {
    static func edit(_ action: MarkdownTableAction, text: NSString, document: MarkdownDocumentParseResult,
                     table: MarkdownTable, lineIndex: Int, column: Int) -> MarkdownTextEdit? {
        let rows = table.rows
        let columns = table.alignments.count
        guard rows.count >= 2, table.alignments.indices.contains(column),
              let row = rows.firstIndex(where: { $0.lineIndex == lineIndex }),
              rows.enumerated().allSatisfy({ index, source in
                  guard source.lineIndex == rows[0].lineIndex + index,
                        document.lines.indices.contains(source.lineIndex), source.cells.count == columns else { return false }
                  let line = document.lines[source.lineIndex]
                  return NSMaxRange(line.fullLineRange) <= text.length && source.cells.allSatisfy {
                      $0.location >= line.lineRange.location && NSMaxRange($0) <= NSMaxRange(line.lineRange)
                  }
              }) else { return nil }
        let lines = rows.map { document.lines[$0.lineIndex] }
        let targetRow = row == 1 ? 0 : row
        let last = rows.count - 1
        switch action {
        case .insertRow:
            let after = max(row, 1)
            let location = NSMaxRange(lines[after].lineRange)
            // 在旧换行符之前插入，末行原先没有换行时也保持原状。
            let template = lines[after].hasTrailingNewline ? lines[after] : lines[after - 1]
            let newline = text.substring(with: NSRange(location: NSMaxRange(template.lineRange),
                                                      length: template.fullLineRange.length - template.lineRange.length))
            let emptyCell = "  |"
            let insertion = newline + "|" + String(repeating: emptyCell, count: columns)
            // 空单元格去除留白后，插入点在右侧竖线前。
            let caret = location + newline.utf16.count + (column + 1) * emptyCell.utf16.count
            return change(NSRange(location: location, length: 0), insertion, caret: caret)
        case .deleteRow:
            guard row >= 2 else { return nil }
            var range = lines[row].fullLineRange
            if !lines[row].hasTrailingNewline {
                let start = NSMaxRange(lines[row - 1].lineRange)
                range = NSRange(location: start, length: NSMaxRange(range) - start)
            }
            let caret = row < last
                ? rows[row + 1].cells[column].location - range.length
                : rows[row == 2 ? 0 : row - 1].cells[column].location
            return change(range, "", caret: caret)
        case .align(let alignment):
            let marker = rows[1].cells[column]
            let current = text.substring(with: marker)
            let dashes = current.filter { $0 == "-" }
            let replacement: String
            switch alignment {
            case .left: replacement = ":" + dashes
            case .center: replacement = ":" + dashes + ":"
            case .right: replacement = dashes + ":"
            case .natural: replacement = dashes
            default: return nil
            }
            guard replacement != current else { return nil }
            let offset = targetRow > 1 ? replacement.utf16.count - marker.length : 0
            return change(marker, replacement, caret: rows[targetRow].cells[column].location + offset)
        case .insertColumn, .deleteColumn:
            let inserting = action == .insertColumn
            guard inserting ? columns < MarkdownTableParser.maxColumns : columns > 1 else { return nil }
            return editColumn(inserting: inserting, text: text, rows: rows, lines: lines,
                              row: targetRow, column: column)
        case .deleteTable:
            let range = NSUnionRange(lines[0].fullLineRange, lines[last].fullLineRange)
            return change(range, "", caret: range.location)
        }
    }

    /// 列操作跨多行，逐行在已有单元格边界编辑。表格之外和行间原有的换行符均不参与重排。
    private static func editColumn(inserting: Bool, text: NSString, rows: [MarkdownTableRow],
                                   lines: [MarkdownLineInfo], row: Int, column: Int) -> MarkdownTextEdit? {
        let lastColumn = rows[0].cells.count - 1
        let range = NSUnionRange(lines[0].lineRange, lines[lines.count - 1].lineRange)
        let output = NSMutableString(capacity: range.length)
        for (index, source) in rows.enumerated() {
            let cells = source.cells
            let line = lines[index]
            let start = line.lineRange.location
            let end = NSMaxRange(line.lineRange)
            let endOfCell = NSMaxRange(cells[column])
            func slice(_ from: Int, _ until: Int) -> String {
                text.substring(with: NSRange(location: from, length: until - from))
            }
            let leading = slice(start, cells[0].location).contains("|")
            let trailing = slice(NSMaxRange(cells[lastColumn]), end).contains("|")
            if inserting {
                output.append(slice(start, endOfCell))
                output.append(index == 1 ? " | ---" : " | ")
                if column == lastColumn && !trailing { output.append("|") }
                output.append(slice(endOfCell, end))
            } else {
                // 删除首/尾列后，空列、列表标记、行末反斜杠和单列都需要清晰的边界。
                if !leading && (column == 0 || lastColumn == 1) { output.append("| ") }
                if column < lastColumn {
                    output.append(slice(start, cells[column].location))
                    output.append(slice(cells[column + 1].location, end))
                } else {
                    output.append(slice(start, NSMaxRange(cells[column - 1])))
                    if trailing && output.hasSuffix("\\") { output.append(" ") }
                    output.append(slice(endOfCell, end))
                }
                if !trailing && (column == lastColumn || lastColumn == 1) { output.append(" |") }
            }
            if index + 1 < rows.count { output.append(slice(end, NSMaxRange(line.fullLineRange))) }
        }

        // 只重解析表格片段，防止相邻代码标记配对变化后吞列，并取得编辑后的精确 UTF-16 光标位置。
        let replacement = output as String
        let document = LiveMarkdownParser.parse(replacement)
        let tables = MarkdownTableParser.parse(output, document: document)
        guard tables.count == 1, let updated = tables.first, updated.rows.count == rows.count,
              updated.alignments.count == lastColumn + (inserting ? 2 : 0) else { return nil }
        let next = inserting ? column + 1 : min(column, lastColumn - 1)
        return change(range, replacement, caret: range.location + updated.rows[row].cells[next].location)
    }

    private static func change(_ range: NSRange, _ replacement: String, caret: Int) -> MarkdownTextEdit {
        MarkdownTextEdit(replaceRange: range, replacement: replacement, selectedRange: NSRange(location: caret, length: 0))
    }
}
