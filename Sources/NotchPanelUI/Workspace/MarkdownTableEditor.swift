import AppKit
import NotchPanelCore
import SwiftUI

/// 表格仍是正文中的 Markdown。只有正在输入的单元格使用独立的原生文本视图。
@MainActor
final class MarkdownTableEditor {
    private weak var host: LiveMarkdownNSTextView?
    let field = MarkdownCellTextView(frame: NSRect(x: 0, y: 0, width: 140, height: 22))
    private(set) lazy var toolbar = MarkdownTableToolbar { [weak self] in self?.perform($0) }
    private var source = NSRange(location: 0, length: 0)
    private var original = ""
    private var revision = ""
    private var noteID: UUID?
    private var updating = false

    init(host: LiveMarkdownNSTextView) {
        self.host = host
        field.owner = self
        field.isRichText = false
        field.allowsUndo = true
        field.drawsBackground = false
        field.isHorizontallyResizable = false
        field.isVerticallyResizable = false
        field.minSize = .zero
        field.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        field.textContainerInset = .zero
        field.textContainer?.widthTracksTextView = false
        field.textContainer?.heightTracksTextView = false
        field.textContainer?.lineFragmentPadding = 0
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        field.isAutomaticTextReplacementEnabled = false
        field.isAutomaticSpellingCorrectionEnabled = false
        field.isAutomaticTextCompletionEnabled = false
        field.smartInsertDeleteEnabled = false
        field.insertionPointColor = NSColor(NotchPalette.accent)
        field.selectedTextAttributes = host.selectedTextAttributes
        field.setAccessibilityHelp("Tab 切换单元格，按 Command 加回车在下方插入行，按 Shift 加 Command 加 T 打开表格工具")
    }

    private func table(containing line: Int) -> MarkdownTable? {
        host?.liveLayoutManager?.tables.groups.first {
            guard let first = $0.rows.first, let last = $0.rows.last else { return false }
            return (first.lineIndex...last.lineIndex).contains(line)
        }
    }

    @discardableResult
    func begin(at index: Int) -> Bool {
        guard let host, host.isEditable, let lm = host.liveLayoutManager, !lm.isSourceMode,
              let line = lm.parsedDocument.line(containing: index)?.lineIndex,
              let row = lm.tables.rows[line], !row.divider,
              let table = table(containing: line), let first = table.rows.first?.lineIndex,
              let col = row.cells.firstIndex(where: { NSMaxRange($0.source) >= index }) else { return false }
        let range = row.cells[col].source
        guard NSMaxRange(range) <= host.string.utf16.count else { return false }
        updating = true
        host.tableEditor = self
        host.coordinator?.setEditorFocus(false)
        lm.editingCell = MarkdownCellPosition(header: first, line: line, column: col)
        noteID = host.coordinator?.lastNoteID
        revision = host.string
        source = range
        original = (host.string as NSString).substring(with: range)
        field.undoManager?.removeAllActions()
        field.string = original
        field.font = row.header ? NSFont.systemFont(ofSize: NotchType.readingSize, weight: .semibold) : NotchType.readingFont
        field.textColor = MarkdownTableCellLayout.textColor(header: row.header)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        style.alignment = table.alignments[col]
        field.defaultParagraphStyle = style
        field.alignment = style.alignment
        field.textStorage?.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: range.length))
        field.setAccessibilityLabel("表格第\(max(1, line - first))行，第\(col + 1)列")
        toolbar.update(alignment: style.alignment, isHeader: row.header, columnCount: table.alignments.count)
        if field.superview == nil {
            host.addSubview(toolbar)
            host.addSubview(field)
        }
        let caret = max(0, min(range.length, index - range.location))
        host.setSelectedRange(NSRange(location: range.location + caret, length: 0))
        host.coordinator?.restyle(force: true)
        updating = false
        position()
        host.window?.makeFirstResponder(field)
        field.setSelectedRange(NSRange(location: caret, length: 0))
        revealCell()
        return true
    }

    /// 等 TextKit 更新正文高度后再滚动。缩窄长表时，旧视口可能离光标数百点。
    private func revealCell() {
        Task { @MainActor [weak self] in
            guard let self, let host, host.tableEditor === self, host.window?.firstResponder === field else { return }
            let area = field.frame.insetBy(dx: 0, dy: -5)
            if area.height <= host.visibleRect.height {
                if !host.visibleRect.contains(area) { host.scrollToVisible(area) }
            } else {
                field.scrollRangeToVisible(field.selectedRange())
            }
        }
    }

    func position() {
        guard !updating, let host, host.tableEditor === self, let lm = host.liveLayoutManager,
              let active = lm.editingCell, let tc = host.textContainer else { return }
        guard let row = lm.tables.rows[active.line], row.cells.indices.contains(active.column),
              let container = field.textContainer, let layout = field.layoutManager else {
            finish(commit: false)
            return
        }
        updating = true
        defer { updating = false }
        let cell = row.cells[active.column]
        let padding = min(8, floor(cell.frame.width * 0.15))
        let width = max(1, cell.frame.width - padding * 2)
        container.size = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let height = max(18, ceil(layout.usedRect(for: container).height))
        let needed = height + (row.header ? 12 : 14)
        let extra: CGFloat = needed > row.height ? needed : 0
        if active.contentHeight != extra {
            lm.editingCell?.contentHeight = extra
            host.coordinator?.restyle(force: true)
        }
        lm.ensureLayout(for: tc)
        guard let header = lm.tableRect(at: active.header, origin: host.textContainerOrigin),
              let rect = lm.tableRect(at: active.line, origin: host.textContainerOrigin) else { return }
        let bar = MarkdownCellPosition.toolbarHeight
        toolbar.frame = CGRect(x: header.minX, y: header.minY - bar, width: header.width, height: bar)
        let prior = field.frame
        field.frame = CGRect(x: rect.minX + cell.frame.minX + padding, y: floor(rect.midY - height / 2),
                             width: width, height: height)
        if field.frame != prior && host.visibleRect.intersects(prior) { revealCell() }
        host.needsDisplay = true
    }

    /// 换行粘贴进单元格时合并为一段，裸竖线转义。不要将输入法的候选文字写回笔记。
    private func encoded(_ value: String) -> String {
        // 行内代码、链接内的竖线由解析器处理，不能对它们重复转义。
        let protected = value.contains("|") ? LiveMarkdownParser.parse(value).lines.flatMap(\.inlineSpans).compactMap {
            span -> NSRange? in
            switch span.kind {
            case .inlineCode, .link: return span.fullRange
            default: return nil
            }
        } : []
        var index = 0
        var result = ""
        var slash = false
        for ch in value {
            if ch == "|" && !slash && !protected.contains(where: { NSLocationInRange(index, $0) }) { result.append("\\") }
            result.append(ch.isNewline ? " " : ch)
            index += ch.utf16.count
            slash = ch == "\\" && !slash
        }
        if slash, let text = host?.string as NSString?, NSMaxRange(source) < text.length,
           text.character(at: NSMaxRange(source)) == 124 { result.append(" ") }
        return result
    }

    func changed() {
        guard !updating, !field.hasMarkedText(), let host, host.tableEditor === self, host.isEditable,
              !field.string.utf16.elementsEqual(original.utf16) else { return }
        let text = host.string as NSString
        guard host.coordinator?.lastNoteID == noteID, revision.utf16.elementsEqual(host.string.utf16),
              NSMaxRange(source) <= text.length,
              text.substring(with: source).utf16.elementsEqual(original.utf16) else {
            finish(commit: false)
            return
        }
        updating = true
        let value = encoded(field.string)
        // 对省略外侧竖线的表格，清空最左或最右单元格时补足必要的边界。
        var prefix = "", suffix = ""
        if value.trimmingCharacters(in: .whitespaces).isEmpty,
           let lm = host.liveLayoutManager, let cell = lm.editingCell,
           let row = lm.tables.rows[cell.line], lm.parsedDocument.lines.indices.contains(cell.line) {
            let line = lm.parsedDocument.lines[cell.line].lineRange
            if cell.column == 0,
               !text.substring(with: NSRange(location: line.location, length: source.location - line.location)).contains("|") {
                prefix = "| "
            }
            let end = NSMaxRange(source)
            if cell.column == row.cells.count - 1,
               !text.substring(with: NSRange(location: end, length: NSMaxRange(line) - end)).contains("|") {
                suffix = " |"
            }
        }
        let caret = prefix.utf16.count + min(field.selectedRange().location, value.utf16.count)
        let target = NSRange(location: source.location + caret, length: 0)
        host.applyEdit(MarkdownTextEdit(replaceRange: source, replacement: prefix + value + suffix, selectedRange: target))
        source.location += prefix.utf16.count
        revision = host.string
        original = value
        source.length = value.utf16.count
        updating = false
        position()
    }

    func advance(backward: Bool = false, down: Bool = false) {
        guard !field.hasMarkedText(), let active = host?.liveLayoutManager?.editingCell,
              let table = table(containing: active.line) else { return }
        let rows = table.rows.filter { $0.lineIndex != active.header + 1 }
        guard let row = rows.firstIndex(where: { $0.lineIndex == active.line }) else { return }
        let count = table.alignments.count
        let target = row * count + active.column + (down ? count : (backward ? -1 : 1))
        if target < 0 {
            finish()
        } else if target >= rows.count * count {
            perform(.insertRow, firstColumn: !down)
        } else {
            begin(at: rows[target / count].cells[target % count].location)
        }
    }

    func perform(_ action: MarkdownTableAction, firstColumn: Bool = false) {
        guard !field.hasMarkedText(), let host, host.tableEditor === self, host.isEditable,
              host.coordinator?.lastNoteID == noteID, revision.utf16.elementsEqual(host.string.utf16),
              let lm = host.liveLayoutManager, let active = lm.editingCell,
              let table = table(containing: active.line),
              action != .insertColumn || table.alignments.count < MarkdownTableLayout.columnLimit(for: lm.tableWidth),
              let edit = MarkdownTableEdits.edit(action, text: host.string as NSString, document: lm.parsedDocument,
                                                  table: table, lineIndex: active.line, column: active.column) else { return }
        let selection = field.selectedRange()
        if action == .deleteTable {
            finish()
            host.window?.makeFirstResponder(host)
            host.applyEdit(edit)
            return
        }
        updating = true
        host.applyEdit(edit)
        updating = false
        var target = edit.selectedRange.location
        if firstColumn, let line = lm.parsedDocument.line(containing: target) {
            target = lm.tables.rows[line.lineIndex]?.cells.first?.source.location ?? target
        }
        if !begin(at: target) {
            finish(commit: false)
        } else if case .align = action {
            field.setSelectedRange(MarkdownSelectionResolver.clampedSelection(selection, maxLength: field.string.utf16.count))
        }
    }

    func undoDocumentChange() -> Bool {
        guard let host, let manager = host.undoManager, manager.canUndo else { return false }
        finish()
        host.window?.makeFirstResponder(host)
        manager.undo()
        return true
    }

    func toggleSource() {
        finish()
        host?.window?.makeFirstResponder(host)
        host?.onToggleSourceMode?()
    }

    func finish(commit: Bool = true) {
        guard let host, host.tableEditor === self else { return }
        if commit && field.hasMarkedText() { field.unmarkText(); changed() }
        guard host.tableEditor === self else { return }
        host.tableEditor = nil
        host.liveLayoutManager?.editingCell = nil
        if host.window?.firstResponder === field { host.window?.makeFirstResponder(nil) }
        field.removeFromSuperview()
        toolbar.removeFromSuperview()
        host.coordinator?.setEditorFocus(host.window?.firstResponder === host)
        host.coordinator?.restyle(force: true)
    }
}

@MainActor
final class MarkdownCellTextView: NSTextView {
    weak var owner: MarkdownTableEditor?
    private let localUndo = UndoManager()
    override var undoManager: UndoManager? { localUndo }

    override func didChangeText() {
        super.didChangeText()
        owner?.changed()
    }
    override func unmarkText() {
        super.unmarkText()
        owner?.changed()
    }
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        Task { @MainActor [weak self] in
            guard let self, window?.firstResponder !== self else { return }
            owner?.finish()
        }
        return true
    }
    override func insertTab(_ sender: Any?) { owner?.advance() }
    override func insertBacktab(_ sender: Any?) { owner?.advance(backward: true) }
    override func insertNewline(_ sender: Any?) { owner?.advance(down: true) }
    override func cancelOperation(_ sender: Any?) { owner?.finish() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, !hasMarkedText(),
              event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.keyCode {
        case 36, 76: owner?.perform(.insertRow)
        default:
            if event.charactersIgnoringModifiers == "z", !localUndo.canUndo,
               owner?.undoDocumentChange() == true { return true }
            guard event.charactersIgnoringModifiers == "/" else { return super.performKeyEquivalent(with: event) }
            owner?.toggleSource()
        }
        return true
    }
}
