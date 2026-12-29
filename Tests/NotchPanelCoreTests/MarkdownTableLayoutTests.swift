import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import SwiftUI
import Testing

@MainActor
struct MarkdownTableLayoutTests {
    private let fixture = """
    ## 评审行动
    | 事项 | 负责人 | 时间点 |
    | :--- | :---: | ---: |
    | **整理**样例，核对每一条来源，修复长文本在较窄窗口下换行、对齐和复制时遇到的问题。 | 设计、产品 | 下周三 |
    | [参考文档](https://example.org) | 👩‍💻 | |
    | A\\|B | `A|B` | 待确认 |
    """

    @MainActor private final class Editor {
        var source = false
        var value: String
        let id = UUID()
        let view: LiveMarkdownNSTextView
        let layout = LiveMarkdownLayoutManager()
        let container: NSTextContainer
        var coordinator: MarkdownEditorCoordinator!
        var parent: LiveMarkdownEditorView {
            LiveMarkdownEditorView(noteID: id, text: Binding(get: { [unowned self] in self.value },
                set: { [unowned self] in self.value = $0 }), isSourceMode: Binding(get: { [unowned self] in self.source },
                set: { [unowned self] in self.source = $0 }))
        }
        init(_ text: String, width: CGFloat = 323) {
            value = text
            let storage = NSTextStorage()
            storage.addLayoutManager(layout)
            container = NSTextContainer(size: NSSize(width: width + 10, height: .greatestFiniteMagnitude))
            container.widthTracksTextView = false
            layout.addTextContainer(container)
            view = LiveMarkdownNSTextView(frame: CGRect(x: 0, y: 0, width: width + 42, height: 520), textContainer: container)
            view.liveLayoutManager = layout
            view.isRichText = false
            view.allowsUndo = true
            view.string = text
            coordinator = MarkdownEditorCoordinator(parent)
            coordinator.lastNoteID = id
            coordinator.textView = view
            view.coordinator = coordinator
            view.delegate = coordinator
            coordinator.restyle(force: true)
            layout.ensureLayout(for: container)
        }
    }

    @Test("表格正文逐格折行，首尾行和下段不重叠，点击落在相应 UTF-16 范围", arguments: [280, 323, 553])
    func geometry(width: Int) throws {
        let editor = Editor(fixture, width: CGFloat(width))
        let lm = editor.layout
        let origin = editor.view.textContainerOrigin
        let rows = lm.tables.rows
        try #require(rows.count == 5)
        var bottom: CGFloat = 0
        for index in lm.tables.indices {
            let row = try #require(rows[index])
            let rect = try #require(lm.tableRect(at: index, origin: origin))
            #expect(rect.minY >= bottom - 0.5)
            #expect(abs(rect.height - row.height) <= 0.5)
            bottom = rect.maxY
            if row.divider { continue }
            #expect(row.cells.count == 3)
            #expect(row.cells.last?.frame.maxX == rect.width)
            for cell in row.cells {
                #expect(cell.height + row.inset(for: cell, height: rect.height) * 2 <= rect.height + 0.5)
                for fragment in cell.fragments {
                    #expect(fragment.x >= cell.frame.minX)
                    #expect(fragment.x + fragment.width <= cell.frame.maxX + 0.5)
                }
                let p = CGPoint(x: rect.minX + cell.frame.midX, y: rect.midY)
                let hit = try #require(lm.tableHit(at: p, origin: origin))
                #expect(hit.index >= cell.source.location && hit.index <= NSMaxRange(cell.source))
            }
        }
        let first = try #require(rows[3]?.cells.first)
        #expect(first.fragments.count > 1)
        #expect(!first.text.string.contains("**"))
        #expect(rows[5]?.cells.map(\.text.string) == ["A|B", "A|B", "待确认"])
        #expect(editor.view.string == fixture)
        let link = try #require(rows[4]?.cells.first?.fragments.first)
        let box = try #require(lm.tableRect(at: 4, origin: origin))
        let point = CGPoint(x: box.minX + link.x + 5, y: box.minY + 12)
        #expect(lm.tableHit(at: point, origin: origin)?.link == "https://example.org")
    }

    @Test("表格正文在阅读、选中行和单元格输入时使用同一颜色，保留表头层级")
    func noteTableContrast() throws {
        let editor = Editor(fixture)
        let body = NSColor(NotchPalette.rgb(0xEBECEE))
        let heading = try #require(editor.layout.tables.rows[1]?.cells.first)
        let cell = try #require(editor.layout.tables.rows[3]?.cells.first)
        #expect(heading.text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == NSColor(NotchPalette.textPrimary))
        #expect(cell.text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == body)
        #expect(cell.text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont == NSFont.systemFont(ofSize: 12.5, weight: .semibold))
        let index = cell.source.location
        editor.view.setSelectedRange(NSRange(location: index, length: 0))
        editor.coordinator.setEditorFocus(true)
        #expect(editor.view.textStorage?.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor == body)
        let active = MarkdownTableEditor(host: editor.view)
        try #require(active.begin(at: index))
        #expect(active.field.textColor == body)
        #expect(editor.value == fixture)
    }

    @Test("编辑当前行、失焦、源码切换和跨行选择不改变原文或光标")
    func selectionAndSource() throws {
        let editor = Editor(fixture)
        let layout = editor.layout
        let caret = NSRange(location: (fixture as NSString).range(of: "设计").location, length: 0)
        editor.view.setSelectedRange(caret)
        editor.coordinator.setEditorFocus(true)
        #expect(layout.tableRect(at: 3, origin: .zero) == nil)
        #expect(layout.tableRect(at: 4, origin: .zero) != nil)
        editor.source = true
        editor.coordinator.syncFromSwiftUI(editor.parent)
        #expect(layout.tables.rows.isEmpty)
        #expect(editor.view.selectedRange() == caret)
        editor.source = false
        editor.coordinator.syncFromSwiftUI(editor.parent)
        editor.view.setSelectedRange(NSRange(location: 0, length: (fixture as NSString).length))
        editor.coordinator.restyle(force: false)
        #expect(layout.tables.indices.allSatisfy { layout.tableRect(at: $0, origin: .zero) == nil })
        editor.coordinator.setEditorFocus(false)
        #expect(layout.tables.indices.allSatisfy { layout.tableRect(at: $0, origin: .zero) != nil })
        #expect(editor.view.string == fixture)
        #expect(editor.value == fixture)
    }

    @Test("宽度变化重新量高，表格后紧跟段落不越界，围栏和普通文本不受影响")
    func resize() throws {
        let text = fixture + "\n下一段\n```\n甲|乙\n---|---\n```"
        let editor = Editor(text, width: 553)
        let first = try #require(editor.layout.tables.rows[3]?.height)
        for width: CGFloat in [280, 553] {
            editor.container.size.width = width + 10
            editor.view.layout()
            editor.layout.ensureLayout(for: editor.container)
            #expect(editor.layout.tables.width == width)
            #expect(editor.layout.tables.indices == [1, 2, 3, 4, 5])
            let h = try #require(editor.layout.tables.rows[3]?.height)
            #expect(width == 280 ? h > first : h == first)
            let end = try #require(editor.layout.tableRect(at: 5, origin: .zero))
            let next = try #require(MarkdownLineGeometry.firstLineFragmentRect(
                for: editor.layout.parsedDocument.lines[6], layoutManager: editor.layout))
            #expect(next.minY >= end.maxY - 0.5)
        }
    }

    @Test("在原生表格行中输入中文并撤销，回到阅读后表格和原文保持一致")
    func editingAndUndo() throws {
        let editor = Editor(fixture)
        let panel = NSPanel(contentRect: CGRect(x: -50000, y: -50000, width: 365, height: 420),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = editor.view
        defer { panel.close() }
        let manager = editor.layout
        let row = try #require(manager.tables.rows[3])
        let rect = try #require(manager.tableRect(at: 3, origin: editor.view.textContainerOrigin))
        let cell = row.cells[1]
        let point = NSPoint(x: rect.minX + cell.frame.midX, y: rect.minY + 10)
        let hit = try #require(manager.tableHit(at: point, origin: editor.view.textContainerOrigin))
        try #require(panel.makeFirstResponder(editor.view))
        let caret = NSRange(location: hit.index, length: 0)
        editor.view.setSelectedRange(caret)
        let undo = try #require(editor.view.undoManager)
        undo.beginUndoGrouping()
        editor.view.insertText("组", replacementRange: caret)
        undo.endUndoGrouping()
        #expect(editor.value == (fixture as NSString).replacingCharacters(in: caret, with: "组"))
        #expect(manager.tableRect(at: 3, origin: .zero) == nil)
        #expect(manager.tableRect(at: 4, origin: .zero) != nil)
        undo.undo()
        panel.makeFirstResponder(nil)
        #expect(editor.view.string == fixture)
        #expect(editor.value == fixture)
        #expect(manager.tableRect(at: 3, origin: .zero) != nil)
    }

    @Test("超长无空格内容、空单元格和换行符不破坏行高", arguments: ["\n", "\r\n"])
    func longText(_ newline: String) throws {
        let content = String(repeating: "ABC0123456789", count: 36)
        let text = ["A|B|C", "---|:---:|---:", "|\(content)|👨‍👩‍👦||", "||甲|📝|", ""].joined(separator: newline)
        let editor = Editor(text, width: 300)
        let layout = editor.layout
        let first = try #require(layout.tableRect(at: 2, origin: .zero))
        let next = try #require(layout.tableRect(at: 3, origin: .zero))
        #expect(first.maxY <= next.minY + 0.5)
        let cell = try #require(layout.tables.rows[2]?.cells.first)
        #expect(cell.fragments.count > 4)
        #expect(cell.fragments.allSatisfy { $0.x + $0.width <= cell.frame.maxX + 0.5 })
        #expect(editor.view.string == text)
    }

    @Test("格内编辑、换行、切格和插入新行都保持三列，切换回源码时没有悬空控件")
    func inlineEditing() throws {
        let editor = Editor(fixture)
        let panel = NSPanel(contentRect: CGRect(x: -50000, y: -50000, width: 365, height: 520),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = editor.view
        defer { panel.close() }
        let lm = editor.layout
        let cell = try #require(lm.tables.rows[3]?.cells[1])
        let active = MarkdownTableEditor(host: editor.view)
        try #require(active.begin(at: NSMaxRange(cell.source)))
        #expect(panel.firstResponder === active.field)
        #expect(active.field.string == "设计、产品")
        #expect(active.field.alignment == .center)
        #expect(active.toolbar.frame.maxY == lm.tableRect(at: 1, origin: editor.view.textContainerOrigin)?.minY)
        let newOwner = String(repeating: "运营组和开发组", count: 5)
        active.field.insertText(newOwner, replacementRange: active.field.selectedRange())
        #expect(editor.value == fixture.replacingOccurrences(of: "设计、产品", with: "设计、产品" + newOwner))
        #expect(lm.tables.rows[3]?.cells[1].frame.width == cell.frame.width)
        let box = try #require(lm.tableRect(at: 3, origin: editor.view.textContainerOrigin))
        #expect(box.contains(active.field.frame))
        try #require(box.height > 100)
        active.field.insertTab(nil)
        #expect(active.field.string == "下周三")
        active.field.insertBacktab(nil)
        #expect(active.field.string == "设计、产品" + newOwner)
        active.perform(.align(.right))
        #expect(editor.value.contains("| :--- | ---: | ---: |"))
        #expect(active.field.alignment == .right)
        active.perform(.insertRow)
        try #require(lm.editingCell?.line == 4 && lm.editingCell?.column == 1)
        #expect(active.field.string == "")
        active.field.insertText("甲|乙\n丙", replacementRange: active.field.selectedRange())
        #expect(editor.value.contains("甲\\|乙 丙"))
        #expect(lm.tables.rows[4]?.cells[1].text.string == "甲|乙 丙")
        active.perform(.deleteRow)
        #expect(active.field.string == "👩‍💻")
        active.perform(.insertColumn)
        #expect(lm.tables.rows[1]?.cells.count == 4)
        active.perform(.deleteColumn)
        #expect(lm.tables.rows[1]?.cells.count == 3)
        let last = try #require(lm.tables.rows[5]?.cells.last)
        try #require(active.begin(at: last.source.location))
        active.field.insertTab(nil)
        #expect(lm.editingCell?.line == 6 && lm.editingCell?.column == 0)
        editor.source = true
        editor.coordinator.syncFromSwiftUI(editor.parent)
        #expect(editor.view.tableEditor == nil)
        #expect(lm.tables.rows.isEmpty)
        #expect(active.toolbar.superview == nil && active.field.superview == nil)
        #expect(editor.view.string == editor.value)
    }

    @Test("输入法候选不提交，切换笔记后旧工具栏不能编辑新笔记")
    func cellComposition() throws {
        let editor = Editor(fixture)
        let active = MarkdownTableEditor(host: editor.view)
        let start = try #require(editor.layout.tables.rows[3]?.cells[1].source.location)
        try #require(active.begin(at: start))
        let missing = NSRange(location: NSNotFound, length: 0)
        active.field.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0), replacementRange: missing)
        #expect(editor.value == fixture)
        active.field.insertText("品", replacementRange: missing)
        #expect(editor.value == fixture.replacingOccurrences(of: "设计、产品", with: "品设计、产品"))
        let other = LiveMarkdownEditorView(noteID: UUID(), text: .constant("不同笔记"), isSourceMode: .constant(false))
        editor.coordinator.syncFromSwiftUI(other)
        active.perform(.deleteTable)
        active.field.insertText("意外输入", replacementRange: missing)
        #expect(editor.view.string == "不同笔记")
        #expect(editor.view.tableEditor == nil)
    }

    @Test("删除整表是一次可撤销的正文编辑")
    func deleteAndUndo() throws {
        let editor = Editor(fixture)
        let active = MarkdownTableEditor(host: editor.view)
        let start = try #require(editor.layout.tables.rows[1]?.cells[1].source.location)
        try #require(active.begin(at: start))
        let undo = try #require(editor.view.undoManager)
        undo.beginUndoGrouping()
        active.perform(.deleteTable)
        undo.endUndoGrouping()
        #expect(editor.value.trimmingCharacters(in: .newlines) == "## 评审行动")
        #expect(editor.view.tableEditor == nil)
        undo.undo()
        #expect(editor.view.string == fixture)
        #expect(editor.value == fixture)
    }

    @Test("完整表头末尾回车开始填表，缺少外框、代码块、源码和现有表格均不自动补行")
    func completeHeader() throws {
        let header = "| 事项 | 负责人 | 时间点 |"
        let editor = Editor(header)
        editor.view.setSelectedRange(NSRange(location: header.utf16.count, length: 0))
        editor.view.insertNewline(nil)
        let active = try #require(editor.view.tableEditor)
        #expect(editor.layout.editingCell?.line == 2)
        #expect(editor.layout.editingCell?.column == 0)
        active.field.insertText("确认范围", replacementRange: active.field.selectedRange())
        active.field.insertTab(nil)
        active.field.insertText("小张", replacementRange: active.field.selectedRange())
        #expect(editor.layout.tables.rows[2]?.cells.map(\.text.string) == ["确认范围", "小张", ""])
        active.finish()
        for (text, source) in [("foo | bar", false), ("| 普通段落 |", false), ("\u{60}\u{60}\u{60}\n" + header, false),
                               (header, true), (header + "\n|---|---|---|\n| A | B | C |", false)] {
            let plain = Editor(text)
            plain.source = source
            plain.coordinator.syncFromSwiftUI(plain.parent)
            plain.view.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
            plain.view.insertNewline(nil)
            #expect(plain.view.tableEditor == nil)
            #expect(plain.value == text + "\n")
        }
    }

    @Test("宽度不足时禁止继续插列，缩小窗口安全退回源码，恢复后保留内容")
    func narrowWidth() throws {
        let editor = Editor(fixture, width: 280)
        let active = MarkdownTableEditor(host: editor.view)
        let start = try #require(editor.layout.tables.rows[3]?.cells[1].source.location)
        try #require(active.begin(at: start))
        for _ in 0..<10 { active.perform(.insertColumn) }
        #expect(editor.layout.tables.rows[3]?.cells.count == 10)
        let saved = editor.value
        editor.container.size.width = 256
        editor.view.layout()
        #expect(editor.view.tableEditor == nil)
        #expect(editor.layout.tables.rows.isEmpty)
        editor.container.size.width = 290
        editor.view.layout()
        #expect(editor.layout.tables.rows[3]?.cells.count == 10)
        #expect(editor.value == saved)
    }

    @Test("编辑时不改变行内代码的分隔符，退出后按新内容更新列宽")
    func reflow() throws {
        let editor = Editor(fixture, width: 553)
        let active = MarkdownTableEditor(host: editor.view)
        let cell = try #require(editor.layout.tables.rows[5]?.cells[1])
        try #require(active.begin(at: NSMaxRange(cell.source)))
        active.field.insertText(String(repeating: "范围", count: 15), replacementRange: active.field.selectedRange())
        #expect(editor.layout.tables.rows[5]?.cells[1].frame.width == cell.frame.width)
        active.finish()
        #expect(editor.value.contains("\u{60}A|B\u{60}范围"))
        let updated = try #require(editor.layout.tables.rows[5]?.cells[1])
        #expect(updated.frame.width > cell.frame.width)
    }

    @Test("省略外框时清空首尾格不丢列，仍可以继续填入文字")
    func clearOuterCells() throws {
        let editor = Editor("事项|负责人|时间\n---|---|---\n核对|产品|明天")
        let active = MarkdownTableEditor(host: editor.view)
        for column in [0, 2] {
            let cell = try #require(editor.layout.tables.rows[2]?.cells[column])
            try #require(active.begin(at: cell.source.location))
            active.field.insertText("", replacementRange: NSRange(location: 0, length: cell.source.length))
            #expect(editor.layout.tables.rows[2]?.cells.count == 3)
            active.field.insertText("待定", replacementRange: active.field.selectedRange())
            #expect(editor.layout.tables.rows[2]?.cells[column].text.string == "待定")
        }
        #expect(editor.layout.tables.rows[2]?.cells.map(\.text.string) == ["待定", "产品", "待定"])
        active.finish()
    }
}
