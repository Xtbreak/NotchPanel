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

    @Test("末尾换行补齐虚拟 EOF 逻辑行并保持未闭合代码块上下文")
    func parsesVirtualEOFLinesAndFences() {
        let empty = LiveMarkdownParser.parse("")
        #expect(empty.lines.count == 1)
        #expect(empty.lines[0].isVirtualEOF)

        let trailing = LiveMarkdownParser.parse("abc\n")
        #expect(trailing.lines.count == 2)
        #expect(trailing.lines[1].isVirtualEOF)
        #expect(trailing.lines[1].lineRange == NSRange(location: 4, length: 0))

        let emptyBullet = LiveMarkdownParser.parse("- \n")
        #expect(emptyBullet.lines.count == 2)
        #expect(emptyBullet.lines[0].contentStart == 2)
        #expect(emptyBullet.lines[1].isVirtualEOF)

        // 四反引号围栏不被内部三反引号或带文本三反引号提前闭合
        let fenced = "````swift\n```notclose\n```\n"
        let fencedDoc = LiveMarkdownParser.parse(fenced)
        #expect(fencedDoc.lines.count == 4)
        if case .codeBody = fencedDoc.lines[1].kind {} else { Issue.record("expected codeBody on line 1") }
        if case .codeBody = fencedDoc.lines[2].kind {} else { Issue.record("expected codeBody on line 2") }
        if case .codeBody = fencedDoc.lines[3].kind {
            #expect(fencedDoc.lines[3].isVirtualEOF)
        } else { Issue.record("expected unclosed EOF codeBody") }
    }

    @Test("解析中英文混排、嵌套语法、转义、带括号链接与行尾无空格任务")
    func parsesInlineSpansAndEdgeCases() {
        let line = "- **项目管理**：支持 *斜体*、~~删除线~~、`inline` 和 [官网](https://example.com/a(b)c)"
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
        #expect(spans[4].kind == .link(url: "https://example.com/a(b)c"))
        #expect(ns.substring(with: spans[4].contentRange) == "官网")

        // 粗体内嵌套代码与斜体
        let nested = "**粗体含 `code` 和 *斜体***"
        let nestedSpans = LiveMarkdownParser.parse(nested).lines[0].inlineSpans
        #expect(nestedSpans.contains { $0.kind == .bold })
        #expect(nestedSpans.contains { $0.kind == .inlineCode })
        #expect(nestedSpans.contains { $0.kind == .italic })

        // 反斜杠转义不误判为斜体，图片语法不误判为孤立链接
        let escaped = #"保持 \*原文\* 与 ![图](https://a.com/x.png)"#
        #expect(LiveMarkdownParser.parse(escaped).lines[0].inlineSpans.isEmpty)

        // 行尾无空格的空任务与 UTF-16 组合 Emoji
        let noTrailingSpaceTask = LiveMarkdownParser.parse("- [x]")
        if case .taskList(_, _, _, let checked) = noTrailingSpaceTask.lines[0].kind {
            #expect(checked)
            #expect(noTrailingSpaceTask.lines[0].contentStart == 5)
        } else {
            Issue.record("expected taskList without trailing space")
        }

        let emojiDoc = LiveMarkdownParser.parse("- 👩‍💻中文")
        #expect(emojiDoc.lines[0].contentStart == 2)
    }

    @Test("光标归一化器禁止停留在隐藏结构前缀或未展开链接 URL 内部")
    func selectionResolverNormalizesHiddenPrefixesAndLinks() {
        let md = "- 第一项\n- \n点击 [官网](https://example.com) 后"
        let doc = LiveMarkdownParser.parse(md)
        let len = (md as NSString).length

        // 点击第 1 行 `- ` 内部任意位置，归一化到 contentStart
        let line1Start = doc.lines[1].lineRange.location
        let line1Content = doc.lines[1].contentStart
        let click0 = MarkdownSelectionResolver.resolveCaret(
            proposed: NSRange(location: line1Start, length: 0),
            previous: NSRange(location: 0, length: 0),
            in: doc,
            textLength: len,
            isSourceMode: false,
            intent: .mouse
        )
        #expect(click0 == NSRange(location: line1Content, length: 0))

        // 从第 1 行内容起点向左移 -> 直接跳过隐藏前缀到达第 0 行末尾
        let moveLeft = MarkdownSelectionResolver.resolveCaret(
            proposed: NSRange(location: line1Content - 1, length: 0),
            previous: NSRange(location: line1Content, length: 0),
            in: doc,
            textLength: len,
            isSourceMode: false,
            intent: .moveLeft
        )
        #expect(moveLeft == NSRange(location: NSMaxRange(doc.lines[0].lineRange), length: 0))

        // 源码模式允许停留在前缀索引 0
        let sourceClick = MarkdownSelectionResolver.resolveCaret(
            proposed: NSRange(location: line1Start, length: 0),
            previous: NSRange(location: 0, length: 0),
            in: doc,
            textLength: len,
            isSourceMode: true,
            intent: .mouse
        )
        #expect(sourceClick == NSRange(location: line1Start, length: 0))

        // 点击未展开链接的隐藏 URL 中段 -> 吸附到链接可见文字末尾
        let linkSpan = doc.lines[2].inlineSpans[0]
        let insideURL = NSMaxRange(linkSpan.contentRange) + 5
        let clickLink = MarkdownSelectionResolver.resolveCaret(
            proposed: NSRange(location: insideURL, length: 0),
            previous: NSRange(location: 0, length: 0),
            in: doc,
            textLength: len,
            isSourceMode: false,
            intent: .mouse
        )
        #expect(clickLink == NSRange(location: NSMaxRange(linkSpan.contentRange), length: 0))

        // 跨行选区 revealSignature 会随选区扩展变化
        let sig1 = MarkdownSelectionResolver.revealSignature(
            for: doc,
            selection: NSRange(location: 2, length: 2),
            isSourceMode: false
        )
        let sig2 = MarkdownSelectionResolver.revealSignature(
            for: doc,
            selection: NSRange(location: 2, length: len - 2),
            isSourceMode: false
        )
        #expect(sig1 != sig2)
    }

    @Test("智能回车、退格、向前删、多行缩进、格式化与选区越界保护")
    func editingHelpersWorkSafely() {
        // 保留原始列表符号与 Tab 缩进
        let tabTask = "\t* [x] 写方案"
        let nextTask = LiveMarkdownEditorOps.smartNewline(in: tabTask, at: (tabTask as NSString).length)
        #expect(nextTask?.replacement == "\n\t* [ ] ")

        // 光标位于隐藏前缀内部按回车不拆断 `- `
        let insidePrefix = LiveMarkdownEditorOps.smartNewline(in: "- 内容", at: 0)
        #expect(insidePrefix?.replaceRange == NSRange(location: 2, length: 0))
        #expect(insidePrefix?.replacement == "\n- ")

        // 空列表含尾随空格时完整清空整行
        let emptyBullet = "-    "
        let exitBullet = LiveMarkdownEditorOps.smartNewline(in: emptyBullet, at: 2)
        #expect(exitBullet?.replaceRange == NSRange(location: 0, length: 5))
        #expect(exitBullet?.replacement == "")

        // 智能退格支持标题与任务前缀
        let bsHeading = LiveMarkdownEditorOps.smartBackspace(in: "## 标题", at: 3)
        #expect(bsHeading?.replaceRange == NSRange(location: 0, length: 3))
        let bsTask = LiveMarkdownEditorOps.smartBackspace(in: "- [ ] 内容", at: 6)
        #expect(bsTask?.replaceRange == NSRange(location: 0, length: 6))

        // 向前删合并非空段落与下一行隐藏列表项
        let delFwd = LiveMarkdownEditorOps.smartDeleteForward(in: "第一行\n- 第二行", at: 3)
        #expect(delFwd?.replaceRange == NSRange(location: 3, length: 3))

        // P0-05 回归：全选 `# 标题` 后按 ⌘1 取消标题，新选区不越界
        let hText = "# 标题"
        let untoggle = LiveMarkdownEditorOps.toggleHeading(in: hText, selection: NSRange(location: 0, length: 4), level: 1)
        #expect(untoggle != nil)
        if let edit = untoggle {
            let newLen = (hText as NSString).length - edit.replaceRange.length + (edit.replacement as NSString).length
            #expect(NSMaxRange(edit.selectedRange) <= newLen)
            #expect(edit.selectedRange == NSRange(location: 0, length: 2))
        }

        // 多行缩进与反缩进
        let list = "- 第一项\n- 第二项\n- 第三项"
        let indented = LiveMarkdownEditorOps.adjustListIndent(
            in: list,
            selection: NSRange(location: 0, length: (list as NSString).length),
            outdent: false
        )
        #expect(indented?.replacement == "  - 第一项\n  - 第二项\n  - 第三项")
        if let indented {
            let outdented = LiveMarkdownEditorOps.adjustListIndent(
                in: indented.replacement,
                selection: indented.selectedRange,
                outdent: true
            )
            #expect(outdented?.replacement == list)
            #expect(NSMaxRange(outdented!.selectedRange) <= (list as NSString).length)
        }

        // 选中完整 `**你好**` 按 ⌘B 应解包而非二次包裹
        let unwrapFull = LiveMarkdownEditorOps.toggleWrap(
            in: "**你好**",
            selection: NSRange(location: 0, length: 6),
            prefix: "**",
            suffix: "**"
        )
        #expect(unwrapFull.replacement == "你好")

        // 已有链接按 ⌘K 应解包而非嵌套
        let unwrapLink = LiveMarkdownEditorOps.toggleWrap(
            in: "[官网](https://example.com)",
            selection: NSRange(location: 1, length: 2),
            prefix: "[",
            suffix: "](https://)"
        )
        #expect(unwrapLink.replacement == "官网")
    }

    @Test("行首 Markdown 符号直通输入法，正文中不拦截中文输入")
    func directPrefixInsertionOnlyAtLineStart() {
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: "-", lineBeforeCaret: "") == "-")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: "+", lineBeforeCaret: "") == "+")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: "-", lineBeforeCaret: "  ") == "-")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: "-", lineBeforeCaret: "--") == "-")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: " ", lineBeforeCaret: "-") == " ")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: " ", lineBeforeCaret: "123456.") == " ")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: "#", lineBeforeCaret: "##") == "#")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: ">", lineBeforeCaret: "") == ">")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: "[", lineBeforeCaret: "+ ") == "[")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: " ", lineBeforeCaret: "+ [x]") == " ")
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: "-", lineBeforeCaret: "产品经理") == nil)
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: " ", lineBeforeCaret: "产品经理") == nil)
        #expect(LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: "#", lineBeforeCaret: "普通段落") == nil)
    }
}
