import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import Testing

@Suite("原生 Markdown 表格结构编辑")
struct MarkdownTableEditsTests {
    private func plan(_ action: MarkdownTableAction, in source: String, line: Int, column: Int) throws -> MarkdownTextEdit? {
        let document = LiveMarkdownParser.parse(source)
        let text = source as NSString
        let table = try #require(MarkdownTableParser.parse(text, document: document).first)
        return MarkdownTableEdits.edit(action, text: text, document: document, table: table, lineIndex: line, column: column)
    }

    private func apply(_ action: MarkdownTableAction, in source: String, line: Int, column: Int,
                       expectedLine: Int, expectedColumn: Int) throws -> String {
        let edit = try #require(try plan(action, in: source, line: line, column: column))
        let original = source as NSString
        let updated = original.replacingCharacters(in: edit.replaceRange, with: edit.replacement)
        let text = updated as NSString
        let document = LiveMarkdownParser.parse(updated)
        let table = try #require(MarkdownTableParser.parse(text, document: document).first)
        let target = try #require(table.rows.first { $0.lineIndex == expectedLine })
        try #require(target.cells.indices.contains(expectedColumn))
        #expect(edit.selectedRange == NSRange(location: target.cells[expectedColumn].location, length: 0))
        let inverse = NSRange(location: edit.replaceRange.location, length: edit.replacement.utf16.count)
        let restored = text.replacingCharacters(in: inverse, with: original.substring(with: edit.replaceRange))
        #expect(restored.utf16.elementsEqual(source.utf16))
        return updated
    }

    @Test("表头下方和文档末尾插入空行，保留 CRLF、前后正文与末尾换行状态")
    func insertRows() throws {
        let source = "前文 📝\r\nA|B\r\n---|---\r\n甲|👨‍💻"
        let first = try apply(.insertRow, in: source, line: 1, column: 1, expectedLine: 3, expectedColumn: 1)
        #expect(first == "前文 📝\r\nA|B\r\n---|---\r\n|  |  |\r\n甲|👨‍💻")
        let last = try apply(.insertRow, in: source, line: 3, column: 0, expectedLine: 4, expectedColumn: 0)
        #expect(last == source + "\r\n|  |  |")
        let middle = try apply(.insertRow, in: source + "\r\n后文", line: 3, column: 0, expectedLine: 4, expectedColumn: 0)
        #expect(middle == last + "\r\n后文")
        let deleted = try apply(.deleteRow, in: last, line: 4, column: 1, expectedLine: 3, expectedColumn: 1)
        #expect(deleted == source)
    }

    @Test("删除行优先保留下一行同列，最后一个数据行删除后回到表头")
    func deleteRows() throws {
        let source = "说明\n|A|B|\n|---|---:|\n|1|2|\n|3|4|\n正文"
        let first = try apply(.deleteRow, in: source, line: 3, column: 1, expectedLine: 3, expectedColumn: 1)
        #expect(first == "说明\n|A|B|\n|---|---:|\n|3|4|\n正文")
        let next = try apply(.deleteRow, in: first, line: 3, column: 1, expectedLine: 1, expectedColumn: 1)
        #expect(next == "说明\n|A|B|\n|---|---:|\n正文")
    }

    @Test("增删列保留转义符、链接、代码、空单元格与分隔行对齐", arguments: [0, 1, 2])
    func roundTripColumns(_ column: Int) throws {
        let source = "前文\r\n|标题|👩‍💻负责人|日期|\r\n:--- | :----: | ---:\r\n|a\\|b | `c|d` | |\r\n评审 | [链接](https://example.org/a|b) | 周五\r\n后文"
        let inserted = try apply(.insertColumn, in: source, line: 4, column: column, expectedLine: 4, expectedColumn: column + 1)
        let text = inserted as NSString
        let table = try #require(MarkdownTableParser.parse(text, document: LiveMarkdownParser.parse(inserted)).first)
        #expect(table.alignments.count == 4)
        for row in table.rows where row.lineIndex != 2 {
            try #require(row.cells.count == 4)
            #expect(row.cells[column + 1].length == 0)
        }
        let result = try apply(.deleteColumn, in: inserted, line: 3, column: column + 1,
                               expectedLine: 3, expectedColumn: min(column + 1, 2))
        #expect(result.hasPrefix("前文\r\n"))
        #expect(result.hasSuffix("\r\n后文"))
        func cells(_ value: String) -> [[String]] {
            let content = value as NSString
            return MarkdownTableParser.parse(content, document: LiveMarkdownParser.parse(value))
                .flatMap { $0.rows.map { row in row.cells.map { content.substring(with: $0) } } }
        }
        #expect(cells(source) == cells(result))
    }

    @Test("无外框删至单列后保留表格，末尾反斜杠不会转义新增的边框")
    func singleColumn() throws {
        let source = "A|B\n---|---\n路径|C:\\"
        let first = try apply(.deleteColumn, in: source, line: 0, column: 0, expectedLine: 0, expectedColumn: 0)
        #expect(first.contains("C:\\ |"))
        let second = try apply(.insertColumn, in: first, line: 2, column: 0, expectedLine: 2, expectedColumn: 1)
        #expect(second.contains("C:\\ |"))
        let last = try apply(.deleteColumn, in: source, line: 2, column: 1, expectedLine: 2, expectedColumn: 0)
        #expect(last.contains("路径"))
        #expect(!last.contains("C:"))
    }

    @Test("对齐操作只替换指定列的分隔记号，光标避开 UTF-16 代理对")
    func alignment() throws {
        let source = "📝\n表头|阶段\n--- | -----:\n🌄|验收"
        let centered = try apply(.align(.center), in: source, line: 3, column: 1, expectedLine: 3, expectedColumn: 1)
        #expect(centered == "📝\n表头|阶段\n--- | :-----:\n🌄|验收")
        let left = try apply(.align(.left), in: centered, line: 1, column: 1, expectedLine: 1, expectedColumn: 1)
        #expect(left.contains("--- | :-----\n"))
        let reset = try apply(.align(.right), in: left, line: 3, column: 1, expectedLine: 3, expectedColumn: 1)
        #expect(reset == source)
    }

    @Test("整表删除只替换表格区域，原始字符可通过一次反向编辑还原")
    func removeTable() throws {
        let source = "前文\r\nA|B\r\n---|---\r\n甲|乙\r\n后文"
        let edit = try #require(try plan(.deleteTable, in: source, line: 3, column: 1))
        let ns = source as NSString
        let result = ns.replacingCharacters(in: edit.replaceRange, with: edit.replacement)
        #expect(result == "前文\r\n后文")
        #expect(edit.selectedRange == NSRange(location: "前文\r\n".utf16.count, length: 0))
        #expect((result as NSString).replacingCharacters(in: edit.selectedRange, with: ns.substring(with: edit.replaceRange)) == source)
    }

    @Test("保护表头、分隔行、最后一列及上限，越界命令不改原文")
    func protectedActions() throws {
        let source = "|标题|\n|---|\n|内容|"
        #expect(try plan(.deleteRow, in: source, line: 0, column: 0) == nil)
        #expect(try plan(.deleteRow, in: source, line: 1, column: 0) == nil)
        #expect(try plan(.deleteColumn, in: source, line: 2, column: 0) == nil)
        #expect(try plan(.insertRow, in: source, line: 3, column: 0) == nil)
        #expect(try plan(.align(.center), in: source, line: 0, column: -1) == nil)
        let n = MarkdownTableParser.maxColumns
        let wide = Array(repeating: "A", count: n).joined(separator: "|") + "\n"
            + Array(repeating: "---", count: n).joined(separator: "|")
        #expect(try plan(.insertColumn, in: wide, line: 0, column: 0) == nil)
    }
}
