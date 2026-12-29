import AppKit
import Foundation
import NotchPanelCore
@testable import NotchPanelUI
import Testing

@MainActor
@Suite("LiveMarkdownLayoutTests")
struct LiveMarkdownLayoutTests {
    @MainActor
    private struct EditorHarness {
        let storage: NSTextStorage
        let layoutManager: LiveMarkdownLayoutManager
        let container: NSTextContainer
        let textView: LiveMarkdownNSTextView
        let doc: MarkdownDocumentParseResult

        init(text: String, width: CGFloat = 560, selection: NSRange = NSRange(location: 0, length: 0), isSourceMode: Bool = false) {
            storage = NSTextStorage()
            layoutManager = LiveMarkdownLayoutManager()
            storage.addLayoutManager(layoutManager)

            container = NSTextContainer(size: NSSize(width: width, height: CGFloat.greatestFiniteMagnitude))
            container.widthTracksTextView = false
            layoutManager.addTextContainer(container)

            textView = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: width + 28, height: 600), textContainer: container)
            textView.liveLayoutManager = layoutManager
            textView.textContainerInset = NSSize(width: 14, height: 14)
            textView.string = text
            textView.setSelectedRange(selection)

            doc = LiveMarkdownParser.parse(text)
            LiveMarkdownStyler.apply(
                document: doc,
                to: textView,
                layoutManager: layoutManager,
                selection: selection,
                isSourceMode: isSourceMode
            )
            layoutManager.ensureLayout(for: container)
        }

        func zeroLengthRect(at charIndex: Int) -> NSRect {
            let gRange = layoutManager.glyphRange(
                forCharacterRange: NSRange(location: charIndex, length: 0),
                actualCharacterRange: nil
            )
            return layoutManager.boundingRect(forGlyphRange: gRange, in: container)
        }
    }

    @Test("笔记正文与输入颜色一致，行内强调减为半粗，保留字号、行距和标题")
    func noteBodyContrastAndEmphasis() throws {
        let md = "# 主题\n## 概览\n- **重点**与***Action***\n普通正文"
        let editor = EditorHarness(text: md)
        let body = NSColor(NotchPalette.rgb(0xEBECEE))
        let semibold = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        func attrs(_ token: String) -> [NSAttributedString.Key: Any] {
            editor.storage.attributes(at: (md as NSString).range(of: token).location, effectiveRange: nil)
        }
        // TextKit 会把系统字体替换成能显示当前字符的字体。
        func checkFont(_ token: String, _ font: NSFont) throws {
            let actual = try #require(attrs(token)[.font] as? NSFont)
            let expected = CTFontCreateForString(font, token as CFString, CFRange(location: 0, length: 1))
            #expect(actual.fontName == (CTFontCopyPostScriptName(expected) as String))
            #expect(actual.pointSize == font.pointSize)
        }
        for (token, size) in [("主题", 16.0), ("概览", 14.0)] {
            #expect(attrs(token)[.foregroundColor] as? NSColor == NSColor(NotchPalette.textPrimary))
            try checkFont(token, .systemFont(ofSize: size, weight: .semibold))
        }
        for token in ["普通正文", "重点", "Action"] {
            let at = (md as NSString).range(of: token).location
            let typing = LiveMarkdownStyler.typingAttributes(for: editor.doc, selection: NSRange(location: at, length: 0), isSourceMode: false)
            #expect(typing[.foregroundColor] as? NSColor == body)
            #expect(attrs(token)[.foregroundColor] as? NSColor == body)
            #expect((attrs(token)[.paragraphStyle] as? NSParagraphStyle)?.lineSpacing == 4)
        }
        try checkFont("普通正文", .systemFont(ofSize: 12.5))
        try checkFont("重点", semibold)
        try checkFont("Action", NSFontManager.shared.convert(semibold, toHaveTrait: .italicFontMask))
        #expect(editor.textView.string == md)
    }

    /// 线上笔记 `产品团队职责分工` 第 8–13 行精确复现文本
    private static let productionFixture = [
        "- **产品迭代**：根据用户反馈与数据分析，持续优化产品功能。",
        "- ",
        "**2. 产品专员（产品评测与测试）**",
        "",
        "- ",
        "主要协助项目负责人开展产品验证、评测及 Demo 演示工作，包括：",
    ].joined(separator: "\n") + "\n"

    @Test("回归 Bug 1 与 Bug 2：多宽度下空列表圆点与插入点均位于各自真实视觉行且光标在圆点右侧")
    func productionEmptyBulletsStayOnOwnLinesAcrossWidths() {
        for width in [CGFloat(160), 320, 560] {
            let harness = EditorHarness(text: Self.productionFixture, width: width)
            let lines = harness.doc.lines
            let line8 = lines[0]   // - **产品迭代**...
            let line9 = lines[1]   // - \n
            let line10 = lines[2]  // **2. 产品专员...**
            let line11 = lines[3]  // \n
            let line12 = lines[4]  // - \n

            let origin = NSPoint.zero
            let rect8 = MarkdownLineGeometry.fullParagraphBoundingRect(for: line8, layoutManager: harness.layoutManager)!
            let rect9 = MarkdownLineGeometry.firstLineFragmentRect(for: line9, layoutManager: harness.layoutManager)!
            let rect10 = MarkdownLineGeometry.firstLineFragmentRect(for: line10, layoutManager: harness.layoutManager)!
            let rect11 = MarkdownLineGeometry.firstLineFragmentRect(for: line11, layoutManager: harness.layoutManager)!
            let rect12 = MarkdownLineGeometry.firstLineFragmentRect(for: line12, layoutManager: harness.layoutManager)!

            let bullet8 = MarkdownLineGeometry.bulletDrawRect(for: line8, indent: 0, layoutManager: harness.layoutManager, origin: origin)!
            let bullet9 = MarkdownLineGeometry.bulletDrawRect(for: line9, indent: 0, layoutManager: harness.layoutManager, origin: origin)!
            let bullet12 = MarkdownLineGeometry.bulletDrawRect(for: line12, indent: 0, layoutManager: harness.layoutManager, origin: origin)!

            // Bug 2：第 9 行圆点绝不与第 8 行重叠，且严格位于第 8 行之下、第 10 行之上
            #expect(bullet9.midY > rect8.maxY - 1)
            #expect(bullet9.midY < rect10.minY + 1)
            #expect(abs(bullet9.midY - rect9.midY) < 6)
            #expect(bullet9.minY > bullet8.maxY + 4)

            // Bug 2 光标：第 9 行内容起点插入矩形位于第 9 行且在圆点右侧
            let caret9 = harness.zeroLengthRect(at: line9.contentStart)
            #expect(caret9.minY >= rect9.minY - 1 && caret9.minY <= rect9.maxY)
            #expect(caret9.minX > bullet9.maxX)

            // Bug 1：第 12 行圆点绝不提前画到第 11 行空行
            #expect(bullet12.midY > rect11.maxY - 1)
            #expect(abs(bullet12.midY - rect12.midY) < 6)

            // Bug 1 光标：第 12 行内容起点插入矩形位于第 12 行且严格在蓝色圆点右侧（杜绝 `|•`）
            let caret12 = harness.zeroLengthRect(at: line12.contentStart)
            #expect(caret12.minY >= rect12.minY - 1 && caret12.minY <= rect12.maxY)
            #expect(caret12.minX > bullet12.maxX)
        }
    }

    @Test("空任务、空引用、EOF 空列表、连续空列表与水平线几何位置正确")
    func emptyTaskQuoteEOFAndHRStayAligned() {
        let md = "上一段\n- [ ] \n> \n---\n- \n- \n- "
        let harness = EditorHarness(text: md, width: 420)
        let lines = harness.doc.lines
        let origin = NSPoint.zero

        let paraRect = MarkdownLineGeometry.firstLineFragmentRect(for: lines[0], layoutManager: harness.layoutManager)!
        let taskRect = MarkdownLineGeometry.firstLineFragmentRect(for: lines[1], layoutManager: harness.layoutManager)!
        let quoteRect = MarkdownLineGeometry.firstLineFragmentRect(for: lines[2], layoutManager: harness.layoutManager)!
        let hrRect = MarkdownLineGeometry.firstLineFragmentRect(for: lines[3], layoutManager: harness.layoutManager)!
        let b1Rect = MarkdownLineGeometry.firstLineFragmentRect(for: lines[4], layoutManager: harness.layoutManager)!
        let b2Rect = MarkdownLineGeometry.firstLineFragmentRect(for: lines[5], layoutManager: harness.layoutManager)!
        let eofBulletRect = MarkdownLineGeometry.firstLineFragmentRect(for: lines[6], layoutManager: harness.layoutManager)!

        // 每一行视觉 Y 严格递增，无跨行折叠
        #expect(taskRect.minY > paraRect.minY)
        #expect(quoteRect.minY > taskRect.minY)
        #expect(hrRect.minY > quoteRect.minY)
        #expect(b1Rect.minY > hrRect.minY)
        #expect(b2Rect.minY > b1Rect.minY)
        #expect(eofBulletRect.minY > b2Rect.minY)

        // 空任务复选框与光标在同一行，光标在复选框右侧
        let boxRect = MarkdownLineGeometry.checkboxDrawRect(for: lines[1], indent: 0, layoutManager: harness.layoutManager, origin: origin)!
        let taskCaret = harness.zeroLengthRect(at: lines[1].contentStart)
        #expect(taskCaret.minX > boxRect.maxX)
        #expect(taskCaret.minY >= taskRect.minY - 1 && taskCaret.minY <= taskRect.maxY)

        // 空引用竖条与光标在同一行，光标在竖条右侧
        let quoteBar = MarkdownLineGeometry.quoteBarDrawRect(for: lines[2], layoutManager: harness.layoutManager, origin: origin)!
        let quoteCaret = harness.zeroLengthRect(at: lines[2].contentStart)
        #expect(quoteCaret.minX > quoteBar.maxX)

        // EOF 无换行空列表 `...- ` 的圆点与光标均在最后一行且光标在圆点右侧
        let eofBullet = MarkdownLineGeometry.bulletDrawRect(for: lines[6], indent: 0, layoutManager: harness.layoutManager, origin: origin)!
        let eofCaret = harness.zeroLengthRect(at: lines[6].contentStart)
        #expect(eofBullet.midY > b2Rect.maxY - 1)
        #expect(eofCaret.minY >= eofBulletRect.minY - 1)
        #expect(eofCaret.minX > eofBullet.maxX)
    }

    @Test("紧凑排版中英文、表情和标题切换源码模式时保持输入字号与正文一致")
    func readingAndTypingMatch() throws {
        let text = "# 计划 Plans\n## 进度\n### 讨论\n笔记 🗓️ 与 Notes\n1. 项目"
        let cases: [(String, CGFloat)] = [("计划", 16), ("进度", 14), ("讨论", 13), ("笔记", 12.5), ("项目", 12.5)]
        for source in [true, false] {
            for (word, size) in cases {
                let index = (text as NSString).range(of: word).location
                let harness = EditorHarness(text: text, width: 320, selection: NSRange(location: index, length: 0), isSourceMode: source)
                let rendered = try #require(harness.storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont)
                let typing = try #require(harness.textView.typingAttributes[.font] as? NSFont)
                #expect(rendered.pointSize == size)
                #expect(typing.pointSize == rendered.pointSize)
                #expect(harness.textView.string == text)
                if word == "笔记" {
                    let style = try #require(harness.textView.typingAttributes[.paragraphStyle] as? NSParagraphStyle)
                    #expect(style.lineSpacing == 4)
                }
            }
        }
    }

    @Test("源码模式清除全部隐藏标记且输入属性按当前段落类型正确更新")
    func sourceModeAndTypingAttributesAreAccurate() {
        let md = "# 标题\n- \n```swift\nlet x = 1\n```"
        let liveHarness = EditorHarness(text: md, width: 420, selection: NSRange(location: 7, length: 0), isSourceMode: false)
        let bulletTypingStyle = liveHarness.textView.typingAttributes[.paragraphStyle] as? NSParagraphStyle
        #expect((bulletTypingStyle?.firstLineHeadIndent ?? 0) >= 20)
        #expect(liveHarness.textView.typingAttributes[.liveMarkdownHidden] == nil)

        let sourceHarness = EditorHarness(text: md, width: 420, selection: NSRange(location: 0, length: 0), isSourceMode: true)
        #expect(sourceHarness.textView.string == md)
        var foundHidden = false
        sourceHarness.storage.enumerateAttribute(
            .liveMarkdownHidden,
            in: NSRange(location: 0, length: sourceHarness.storage.length)
        ) { value, _, _ in
            if (value as? Bool) == true { foundHidden = true }
        }
        #expect(!foundHidden)
    }

    @Test("真实 NSTextView 命中、方向键导航、输入落点与 IME 候选矩形（firstRect）一致性回归")
    func realTextViewClickNavigationInsertionAndFirstRectMatch() {
        let harness = EditorHarness(text: Self.productionFixture, width: 560)
        let window = NSWindow(
            contentRect: NSRect(x: -2000, y: -2000, width: 600, height: 600),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = harness.textView
        window.makeFirstResponder(harness.textView)
        harness.layoutManager.ensureLayout(for: harness.container)

        let lines = harness.doc.lines
        let line8 = lines[0]
        let line9 = lines[1]   // - \n
        let line11 = lines[3]  // \n
        let line12 = lines[4]  // - \n
        let origin = harness.textView.textContainerOrigin

        let rect8 = MarkdownLineGeometry.fullParagraphBoundingRect(for: line8, layoutManager: harness.layoutManager)!
        let rect9 = MarkdownLineGeometry.firstLineFragmentRect(for: line9, layoutManager: harness.layoutManager)!
        let rect11 = MarkdownLineGeometry.firstLineFragmentRect(for: line11, layoutManager: harness.layoutManager)!
        let rect12 = MarkdownLineGeometry.firstLineFragmentRect(for: line12, layoutManager: harness.layoutManager)!
        let bullet9 = MarkdownLineGeometry.bulletDrawRect(for: line9, indent: 0, layoutManager: harness.layoutManager, origin: origin)!
        let bullet12 = MarkdownLineGeometry.bulletDrawRect(for: line12, indent: 0, layoutManager: harness.layoutManager, origin: origin)!

        // 1. 鼠标点击第 9 行（左侧、圆点上、圆点右侧）经归一化后全部落在 line9.contentStart
        for dx in [CGFloat(2), 9, 45, 180] {
            let pt = NSPoint(x: origin.x + dx, y: origin.y + rect9.midY)
            let rawIdx = harness.textView.characterIndexForInsertion(at: pt)
            let resolved = MarkdownSelectionResolver.resolveCaret(
                proposed: NSRange(location: rawIdx, length: 0),
                previous: NSRange(location: 0, length: 0),
                in: harness.doc,
                textLength: (harness.textView.string as NSString).length,
                isSourceMode: false,
                intent: .mouse
            )
            #expect(resolved.location == line9.contentStart, "dx=\(dx) raw=\(rawIdx)")
        }

        // 2. 鼠标点击第 12 行（圆点左侧、圆点上、圆点右侧）全部落在 line12.contentStart
        for dx in [CGFloat(2), 9, 45, 180] {
            let pt = NSPoint(x: origin.x + dx, y: origin.y + rect12.midY)
            let rawIdx = harness.textView.characterIndexForInsertion(at: pt)
            let resolved = MarkdownSelectionResolver.resolveCaret(
                proposed: NSRange(location: rawIdx, length: 0),
                previous: NSRange(location: 0, length: 0),
                in: harness.doc,
                textLength: (harness.textView.string as NSString).length,
                isSourceMode: false,
                intent: .mouse
            )
            #expect(resolved.location == line12.contentStart, "dx=\(dx) raw=\(rawIdx)")
        }

        // 3. 点击第 11 行普通空行落在第 11 行，不串入第 12 行
        let pt11 = NSPoint(x: origin.x + 40, y: origin.y + rect11.midY)
        let raw11 = harness.textView.characterIndexForInsertion(at: pt11)
        #expect(raw11 == line11.lineRange.location)

        // 4. 校验系统为 line9.contentStart 与 line12.contentStart 计算的真实窗口级光标/IME 锚点矩形
        let winRect9 = window.convertFromScreen(harness.textView.firstRect(forCharacterRange: NSRange(location: line9.contentStart, length: 0), actualRange: nil))
        let viewRect9 = harness.textView.convert(winRect9, from: nil)
        #expect(viewRect9.minX > bullet9.maxX, "line9 caret viewRect9=\(viewRect9) bullet9=\(bullet9)")
        #expect(viewRect9.midY > origin.y + rect8.maxY - 1, "line9 caret jumped to line8: viewRect9=\(viewRect9) rect8=\(rect8)")

        let winRect12 = window.convertFromScreen(harness.textView.firstRect(forCharacterRange: NSRange(location: line12.contentStart, length: 0), actualRange: nil))
        let viewRect12 = harness.textView.convert(winRect12, from: nil)
        #expect(viewRect12.minX > bullet12.maxX, "line12 caret left of dot: viewRect12=\(viewRect12) bullet12=\(bullet12)")
        #expect(viewRect12.midY > origin.y + rect11.maxY - 1, "line12 caret jumped to line11: viewRect12=\(viewRect12) rect11=\(rect11)")

        // 5. 方向键：从第 9 行内容起点按左方向键直接跳到第 8 行末尾；从第 8 行末尾按右方向键直接进入第 9 行内容起点
        harness.textView.setSelectedRange(NSRange(location: line9.contentStart, length: 0))
        harness.textView.moveLeft(nil)
        #expect(harness.textView.selectedRange().location == NSMaxRange(line8.lineRange))
        harness.textView.moveRight(nil)
        #expect(harness.textView.selectedRange().location == line9.contentStart)

        // 6. 在第 9 行隐藏前缀内触发输入时，先归一化再插入，绝不破坏 `- ` 语法结构
        harness.textView.setSelectedRange(NSRange(location: line9.lineRange.location, length: 0))
        harness.textView.insertText("新条目", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(harness.textView.string.contains("- 新条目\n"))
        #expect(!harness.textView.string.contains("新条目- "))
    }
}
