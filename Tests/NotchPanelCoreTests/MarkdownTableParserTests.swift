import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import Testing

@Suite("Markdown 表格识别")
struct MarkdownTableParserTests {
    private func parse(_ text: String) -> [MarkdownTable] {
        MarkdownTableParser.parse(text as NSString, document: LiveMarkdownParser.parse(text))
    }

    @Test("中文纪要、混合外框、冒号对齐与 CRLF 的原文位置")
    func meetingTable() throws {
        let text = "前言📌\r\n| 事项 | 负责人 | 时间点 |\r\n:--- | :---: | ---:\r\n  完成评审 |　👩‍💻 Ada　| 周五 |\r\n下一段"
        let tables = parse(text)
        let table = try #require(tables.first)
        #expect(tables.count == 1)
        #expect(table.alignments == [.left, .center, .right])
        #expect(table.rows.map(\.lineIndex) == [1, 2, 3])
        let source = text as NSString
        let cells = table.rows.map { row in row.cells.map { source.substring(with: $0) } }
        #expect(cells == [["事项", "负责人", "时间点"], [":---", ":---:", "---:"], ["完成评审", "👩‍💻 Ada", "周五"]])
        #expect(table.rows.last?.cells[1] == source.range(of: "👩‍💻 Ada"))
    }

    @Test("转义竖线、双反斜杠、嵌套代码与空格子均保留源码")
    func escapedPipes() throws {
        let text = #"""
        |事项|负责人|时间点|
        |---|---|---|
        |a\|b|**`ab|cd`**| |
        |end\\|[链接](https://example.org/a|b)|``x`|y``|
        ||中文||
        """#
        let table = try #require(parse(text).first)
        let cells = table.rows.dropFirst(2).map { row in row.cells.map { (text as NSString).substring(with: $0) } }
        #expect(cells == [
            [#"a\|b"#, "**`ab|cd`**", ""],
            [#"end\\"#, "[链接](https://example.org/a|b)", "``x`|y``"],
            ["", "中文", ""],
        ])
    }

    @Test("错列原文和普通段落保留在表外，相邻表格互不吞并")
    func tableBoundaries() {
        let text = """
        A|B
        ---|---
        1|2
        C|D
        ---|---:
        3|4
        5|6|7
        其他文字
        |单列|
        |---|
        |一项|
        结束
        """
        let tables = parse(text)
        #expect(tables.map { $0.rows.map(\.lineIndex) } == [[0, 1, 2], [3, 4, 5], [8, 9, 10]])
    }

    @Test("代码围栏、引用、普通竖线和未完成的表头不误判", arguments: [
        "```md\n|甲|乙|\n|---|---|\n|1|2|\n```",
        "~~~\nA|B\n---|---",
        "> A|B\n> ---|---",
        "标题\n---\n正文",
        "甲|乙\n---|---|---",
        "甲|乙\n---|:-:",
        "甲|乙\n---|文字",
        "甲|乙\n\n---|---",
        "A|B\n---|",
        "A|B\n---|---x",
    ])
    func ignoresNonTables(_ text: String) {
        #expect(parse(text).isEmpty)
    }

    @Test("极宽表格整体保留为普通 Markdown")
    func oversizedTable() {
        let header = Array(repeating: "标题", count: 256).joined(separator: "|")
        let divider = Array(repeating: "---", count: 256).joined(separator: "|")
        #expect(parse(header + "\n" + divider).isEmpty)
    }
}
