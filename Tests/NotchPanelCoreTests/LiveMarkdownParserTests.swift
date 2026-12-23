import Foundation
import NotchPanelCore
import Testing

@Suite("LiveMarkdownParserTests")
struct LiveMarkdownParserTests {
    @Test("解析标题、列表、任务清单、引用、分隔线与围栏代码块")
    func parsesAllBlockKinds() {
        let md = """
        # 一级标题
        ## 二级标题
        - 普通条目
        - [ ] 未完成任务
        - [x] 已完成任务
        1. 第一步
        > 引用内容
        ---
        ```swift
        let a = 1
        ```
        正文段落
        """

        let doc = LiveMarkdownParser.parse(md)
        #expect(doc.lines.count == 12)

        if case .heading(let level, _) = doc.lines[0].kind { #expect(level == 1) } else { Issue.record("expected h1") }
        if case .heading(let level, _) = doc.lines[1].kind { #expect(level == 2) } else { Issue.record("expected h2") }
        if case .bulletList(let indent, _, let ch) = doc.lines[2].kind {
            #expect(indent == 0 && ch == "-")
        } else { Issue.record("expected bullet") }
        if case .taskList(_, _, let box, let checked) = doc.lines[3].kind {
            #expect(!checked)
            #expect((md as NSString).substring(with: box) == "[ ]")
        } else { Issue.record("expected unchecked task") }
        if case .taskList(_, _, let box, let checked) = doc.lines[4].kind {
            #expect(checked)
            #expect((md as NSString).substring(with: box) == "[x]")
        } else { Issue.record("expected checked task") }
        if case .orderedList(_, let num, _) = doc.lines[5].kind { #expect(num == 1) } else { Issue.record("expected ordered") }
        if case .blockquote = doc.lines[6].kind {} else { Issue.record("expected quote") }
        #expect(doc.lines[7].kind == .horizontalRule)
        if case .codeFenceOpen(_, let lang) = doc.lines[8].kind { #expect(lang == "swift") } else { Issue.record("expected fence open") }
        if case .codeBody = doc.lines[9].kind {} else { Issue.record("expected code body") }
        if case .codeFenceClose = doc.lines[10].kind {} else { Issue.record("expected fence close") }
        #expect(doc.lines[11].kind == .paragraph)
    }

    @Test("解析中英文混排行内语法并忽略代码块内的标记")
    func parsesInlineSpansAccurately() {
        let line = "- **项目管理**：支持 *斜体*、~~删除线~~、`inline` 和 [官网](https://example.com)"
        let doc = LiveMarkdownParser.parse(line)
        #expect(doc.lines.count == 1)
        let spans = doc.lines[0].inlineSpans
        #expect(spans.count == 5)

        let ns = line as NSString
        #expect(spans[0].kind == .bold)
        #expect(ns.substring(with: spans[0].contentRange) == "项目管理")
        #expect(spans[1].kind == .italic)
        #expect(ns.substring(with: spans[1].contentRange) == "斜体")
        #expect(spans[2].kind == .strikethrough)
        #expect(ns.substring(with: spans[2].contentRange) == "删除线")
        #expect(spans[3].kind == .inlineCode)
        #expect(ns.substring(with: spans[3].contentRange) == "inline")
        #expect(spans[4].kind == .link(url: "https://example.com"))
        #expect(ns.substring(with: spans[4].contentRange) == "官网")
    }

    @Test("智能回车续行、空列表退出、退格清前缀与格式化快捷键")
    func editingHelpersWork() {
        let taskLine = "- [x] 写方案"
        let nextTask = LiveMarkdownEditorOps.smartNewline(in: taskLine, at: (taskLine as NSString).length)
        #expect(nextTask?.replacement == "\n- [ ] ")

        let emptyBullet = "- "
        let exitBullet = LiveMarkdownEditorOps.smartNewline(in: emptyBullet, at: 2)
        #expect(exitBullet?.replaceRange == NSRange(location: 0, length: 2))
        #expect(exitBullet?.replacement == "")

        let numbered = "  2. 第二步"
        let nextNum = LiveMarkdownEditorOps.smartNewline(in: numbered, at: (numbered as NSString).length)
        #expect(nextNum?.replacement == "\n  3. ")

        let bs = LiveMarkdownEditorOps.smartBackspace(in: "- [ ] 内容", at: 6)
        #expect(bs?.replaceRange == NSRange(location: 0, length: 6))

        let wrapped = LiveMarkdownEditorOps.toggleWrap(in: "你好世界", selection: NSRange(location: 0, length: 2), prefix: "**", suffix: "**")
        #expect(wrapped.replacement == "**你好**")
        let unwrapped = LiveMarkdownEditorOps.toggleWrap(in: "**你好**世界", selection: NSRange(location: 2, length: 2), prefix: "**", suffix: "**")
        #expect(unwrapped.replaceRange == NSRange(location: 0, length: 6))
        #expect(unwrapped.replacement == "你好")

        let heading = LiveMarkdownEditorOps.toggleHeading(in: "普通行", selection: NSRange(location: 1, length: 0), level: 2)
        #expect(heading.replacement == "## ")
    }

    @Test("行首 Markdown 符号直通输入法，正文中不拦截中文输入")
    func directPrefixInsertionOnlyAtLineStart() {
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: "-", lineBeforeCaret: "") == "-")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: "-", lineBeforeCaret: "  ") == "-")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: "-", lineBeforeCaret: "--") == "-")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: " ", lineBeforeCaret: "-") == " ")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: "#", lineBeforeCaret: "##") == "#")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: ">", lineBeforeCaret: "") == ">")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: "[", lineBeforeCaret: "- ") == "[")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: " ", lineBeforeCaret: "- [ ]") == " ")
        // 正文中间绝不拦截
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: "-", lineBeforeCaret: "产品经理") == nil)
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: " ", lineBeforeCaret: "产品经理") == nil)
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: "#", lineBeforeCaret: "普通段落") == nil)
    }
}
