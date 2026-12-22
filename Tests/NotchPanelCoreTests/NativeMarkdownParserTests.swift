import NotchPanelUI
import Testing

@Suite("NativeMarkdownParserTests")
struct NativeMarkdownParserTests {
    @Test("纯原生解析核心 Markdown 块级语法")
    func parsesCoreMarkdownBlocks() {
        let md = """
        # 一级标题
        ## 二级标题
        普通段落文本
        - 列表项 A
        1. 编号项一
        > 引用说明
        ```swift
        let x = 22
        ```
        """

        let blocks = NativeMarkdownParser.parse(md)
        #expect(blocks.count == 7)
        #expect(blocks[0] == .heading(level: 1, text: "一级标题", index: 0))
        #expect(blocks[1] == .heading(level: 2, text: "二级标题", index: 1))
        #expect(blocks[2] == .paragraph(text: "普通段落文本", index: 2))
        #expect(blocks[3] == .bulletItem(text: "列表项 A", index: 3))
        #expect(blocks[4] == .numberedItem(number: "1", text: "编号项一", index: 4))
        #expect(blocks[5] == .quote(text: "引用说明", index: 5))
        #expect(blocks[6] == .codeBlock(language: "swift", code: "let x = 22", index: 6))
    }

    @Test("空白 Markdown 输出空块列表")
    func emptyMarkdownProducesNoBlocks() {
        #expect(NativeMarkdownParser.parse("   \n\n  ").isEmpty)
    }
}
