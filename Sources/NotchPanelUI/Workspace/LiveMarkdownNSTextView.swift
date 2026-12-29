import AppKit
import SwiftUI
import Carbon
import NotchPanelCore

/// 定制 NSTextView：
/// - 统一接入 MarkdownSelectionResolver（鼠标点击、方向键、行首移动与插入前校验），杜绝光标落入隐藏前缀或错位到上一行
/// - 支持任务复选框点击（保留原选区与滚动位置）、精确命中区域的 ⌘+点击链接、智能回车/退格/向前删/多行缩进与格式化快捷键
/// - 仅在激活输入法（IME，如微信输入法）时启用行首符号直通，避免影响英文或非 US 物理键盘布局
final class LiveMarkdownNSTextView: NSTextView {
    weak var liveLayoutManager: LiveMarkdownLayoutManager?
    weak var coordinator: MarkdownEditorCoordinator?
    var tableEditor: MarkdownTableEditor?
    var onToggleSourceMode: (() -> Void)?

    private let placeholderText = "开始记录…"

    override func becomeFirstResponder() -> Bool {
        guard isEditable, super.becomeFirstResponder() else { return false }
        coordinator?.setEditorFocus(tableEditor == nil)
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        coordinator?.setEditorFocus(false)
        return true
    }

    private var isSourceMode: Bool {
        liveLayoutManager?.isSourceMode ?? false
    }

    private var currentDocument: MarkdownDocumentParseResult {
        if let doc = liveLayoutManager?.parsedDocument, !doc.lines.isEmpty {
            return doc
        }
        return LiveMarkdownParser.parse(string)
    }

    override func layout() {
        super.layout()
        guard let layout = liveLayoutManager, layout.tables.hasTables,
              layout.tables.width != layout.tableWidth, !hasMarkedText() else { return }
        coordinator?.restyle(force: true)
        tableEditor?.position()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NotchType.readingFont,
                .foregroundColor: NSColor(NotchPalette.textTertiary),
            ]
            let pt = NSPoint(x: textContainerOrigin.x + 5, y: textContainerOrigin.y)
            (placeholderText as NSString).draw(at: pt, withAttributes: attrs)
        }
    }

    // MARK: - 鼠标交互与精确命中

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let layout = liveLayoutManager,
           MarkdownLineGeometry.checkboxRange(
               at: pt,
               textContainerOrigin: textContainerOrigin,
               visibleRect: visibleRect,
               layoutManager: layout
           ) != nil {
            NSCursor.pointingHand.set()
            return
        }
        if event.modifierFlags.contains(.command), linkURL(at: pt) != nil {
            NSCursor.pointingHand.set()
            return
        }
        super.mouseMoved(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard isSelectable else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let mods = event.modifierFlags.intersection([.shift, .command, .option, .control])

        if isEditable, !hasMarkedText(), mods.isEmpty, event.clickCount == 1,
           let hit = liveLayoutManager?.tableHit(at: pt, origin: textContainerOrigin) {
            let editor = tableEditor ?? MarkdownTableEditor(host: self)
            if editor.begin(at: hit.index) { return }
        }
        tableEditor?.finish()

        // 1. 仅无修饰键单击且不在组合输入态时切换任务复选框，并保持当前选区与滚动位置
        if !hasMarkedText(),
           event.clickCount == 1,
           mods.isEmpty,
           let layout = liveLayoutManager,
           let boxRange = MarkdownLineGeometry.checkboxRange(
               at: pt,
               textContainerOrigin: textContainerOrigin,
               visibleRect: visibleRect,
               layoutManager: layout
           ),
           let edit = LiveMarkdownEditorOps.toggleTaskCheckbox(in: string, checkboxRange: boxRange) {
            let savedSelection = selectedRange()
            let savedOrigin = enclosingScrollView?.contentView.bounds.origin
            applyEdit(edit, preserveSelection: savedSelection)
            if let origin = savedOrigin, let scrollView = enclosingScrollView {
                scrollView.contentView.scroll(to: origin)
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
            return
        }

        // 2. 按住 ⌘ 单击 Markdown 超链接精确文字区域安全打开浏览器
        if event.clickCount == 1,
           event.modifierFlags.contains(.command),
           let urlString = linkURL(at: pt),
           let url = URL(string: urlString),
           let scheme = url.scheme?.lowercased(),
           ["http", "https", "mailto"].contains(scheme) {
            NSWorkspace.shared.open(url)
            return
        }

        let previousSelection = selectedRange()
        super.mouseDown(with: event)

        if !hasMarkedText(), selectedRange().length == 0 {
            normalizeSelection(previous: previousSelection, intent: .mouse)
        }
    }

    // MARK: - 方向键与光标导航归一化

    override func moveLeft(_ sender: Any?) {
        let prev = selectedRange()
        super.moveLeft(sender)
        if !hasMarkedText() { normalizeSelection(previous: prev, intent: .moveLeft) }
    }

    override func moveRight(_ sender: Any?) {
        let prev = selectedRange()
        super.moveRight(sender)
        if !hasMarkedText() { normalizeSelection(previous: prev, intent: .moveRight) }
    }

    override func moveUp(_ sender: Any?) {
        let prev = selectedRange()
        super.moveUp(sender)
        if !hasMarkedText() { normalizeSelection(previous: prev, intent: .moveUp) }
    }

    override func moveDown(_ sender: Any?) {
        let prev = selectedRange()
        super.moveDown(sender)
        if !hasMarkedText() { normalizeSelection(previous: prev, intent: .moveDown) }
    }

    override func moveToBeginningOfLine(_ sender: Any?) {
        let prev = selectedRange()
        super.moveToBeginningOfLine(sender)
        if !hasMarkedText() { normalizeSelection(previous: prev, intent: .lineStart) }
    }

    override func moveToLeftEndOfLine(_ sender: Any?) {
        let prev = selectedRange()
        super.moveToLeftEndOfLine(sender)
        if !hasMarkedText() { normalizeSelection(previous: prev, intent: .lineStart) }
    }

    // MARK: - 文本输入前校验与输入法行首符号直通

    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard isEditable else { return }
        if !hasMarkedText(),
           !isSourceMode,
           replacementRange.location == NSNotFound,
           selectedRange().length == 0 {
            normalizeSelection(previous: selectedRange(), intent: .textInsertion)
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func keyDown(with event: NSEvent) {
        guard isEditable else { return }
        if !hasMarkedText(),
           selectedRange().length == 0,
           isActiveInputMethodIME(),
           let ascii = Self.markdownPrefixASCII(for: event) {
            let sel = selectedRange()
            let doc = currentDocument
            let inCodeBlock: Bool = {
                guard let line = doc.line(containing: sel.location) else { return false }
                switch line.kind {
                case .codeBody, .codeFenceOpen, .codeFenceClose: return true
                default: return false
                }
            }()
            if !inCodeBlock {
                let ns = string as NSString
                let safeLoc = min(sel.location, ns.length)
                let lineRange = ns.lineRange(for: NSRange(location: safeLoc, length: 0))
                let beforeCaret = ns.substring(with: NSRange(location: lineRange.location, length: safeLoc - lineRange.location))
                if let direct = LiveMarkdownEditorOps.directPrefixInsertion(forASCIIChar: ascii, lineBeforeCaret: beforeCaret) {
                    applyEdit(MarkdownTextEdit(
                        replaceRange: sel,
                        replacement: direct,
                        selectedRange: NSRange(location: sel.location + (direct as NSString).length, length: 0)
                    ))
                    return
                }
                // 防止在空无序列表项后继续敲 `-` 触发第三方输入法弹出浅色符号选择条
                let trimmed = beforeCaret.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
                if ascii == "-" && (trimmed == "-" || trimmed == "- " || trimmed == "*" || trimmed == "* ") {
                    applyEdit(MarkdownTextEdit(
                        replaceRange: sel,
                        replacement: "-",
                        selectedRange: NSRange(location: sel.location + 1, length: 0)
                    ))
                    return
                }
            }
        }
        super.keyDown(with: event)
    }

    private func isActiveInputMethodIME() -> Bool {
        if let source = inputContext?.selectedKeyboardInputSource, !source.isEmpty {
            return !source.hasPrefix("com.apple.keylayout.")
        }
        // 非激活悬浮面板下 inputContext 可能滞后，使用 Carbon 当前输入源兜底
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let idPtr = TISGetInputSourceProperty(current, kTISPropertyInputSourceID) else {
            return false
        }
        let sourceID = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
        return !sourceID.hasPrefix("com.apple.keylayout.")
    }

    private static func markdownPrefixASCII(for event: NSEvent) -> String? {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let shiftOnly = flags == .shift
        let noMods = flags.isEmpty
        switch event.keyCode {
        case 27 where noMods: return "-"
        case 24 where shiftOnly: return "+"
        case 49 where noMods: return " "
        case 50 where noMods: return "`"
        case 33 where noMods: return "["
        case 30 where noMods: return "]"
        case 20 where shiftOnly: return "#"
        case 28 where shiftOnly: return "*"
        case 47 where shiftOnly: return ">"
        default: return nil
        }
    }

    // MARK: - 智能编辑操作与快捷键

    override func insertNewline(_ sender: Any?) {
        let sel = selectedRange()
        if !isSourceMode, !hasMarkedText(), isEditable, sel.length == 0, let lm = liveLayoutManager,
           let line = lm.parsedDocument.line(containing: sel.location), sel.location == NSMaxRange(line.lineRange),
           !lm.tables.groups.contains(where: { $0.rows.contains(where: { $0.lineIndex == line.lineIndex }) }),
           let edit = MarkdownTableParser.completeHeader(string as NSString, line: line,
                                                        columnLimit: MarkdownTableLayout.columnLimit(for: lm.tableWidth)) {
            applyEdit(edit)
            MarkdownTableEditor(host: self).begin(at: edit.selectedRange.location)
            return
        }
        if !hasMarkedText(), sel.length == 0,
           let edit = LiveMarkdownEditorOps.smartNewline(in: string, at: sel.location) {
            applyEdit(edit)
            return
        }
        super.insertNewline(sender)
    }

    override func deleteBackward(_ sender: Any?) {
        let sel = selectedRange()
        if !hasMarkedText(), sel.length == 0, !isSourceMode,
           let edit = LiveMarkdownEditorOps.smartBackspace(in: string, at: sel.location) {
            applyEdit(edit)
            return
        }
        super.deleteBackward(sender)
    }

    override func deleteForward(_ sender: Any?) {
        let sel = selectedRange()
        if !hasMarkedText(), sel.length == 0, !isSourceMode,
           let edit = LiveMarkdownEditorOps.smartDeleteForward(in: string, at: sel.location) {
            applyEdit(edit)
            return
        }
        super.deleteForward(sender)
    }

    private func navigateTable(backward: Bool) -> Bool {
        let selection = selectedRange()
        guard isEditable, !isSourceMode, !hasMarkedText(), selection.length == 0,
              let lm = liveLayoutManager, let line = lm.parsedDocument.line(containing: selection.location),
              let row = lm.tables.rows[line.lineIndex], !row.divider, let last = row.source.cells.last else { return false }
        let editor = MarkdownTableEditor(host: self)
        guard editor.begin(at: min(selection.location, NSMaxRange(last))) else { return false }
        editor.advance(backward: backward)
        return true
    }

    override func insertTab(_ sender: Any?) {
        if navigateTable(backward: false) { return }
        if !hasMarkedText(),
           let edit = LiveMarkdownEditorOps.adjustListIndent(in: string, selection: selectedRange(), outdent: false) {
            applyEdit(edit)
            return
        }
        super.insertTab(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        if navigateTable(backward: true) { return }
        if !hasMarkedText(),
           let edit = LiveMarkdownEditorOps.adjustListIndent(in: string, selection: selectedRange(), outdent: true) {
            applyEdit(edit)
            return
        }
        super.insertBacktab(sender)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isEditable else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        guard !hasMarkedText() else { return super.performKeyEquivalent(with: event) }
        guard let chars = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }

        if flags == .command {
            switch chars {
            case "/":
                onToggleSourceMode?()
                return true
            case "b":
                applyEdit(LiveMarkdownEditorOps.toggleWrap(in: string, selection: selectedRange(), prefix: "**", suffix: "**"))
                return true
            case "i":
                applyEdit(LiveMarkdownEditorOps.toggleWrap(in: string, selection: selectedRange(), prefix: "*", suffix: "*"))
                return true
            case "e":
                applyEdit(LiveMarkdownEditorOps.toggleWrap(in: string, selection: selectedRange(), prefix: "`", suffix: "`"))
                return true
            case "k":
                applyEdit(LiveMarkdownEditorOps.toggleWrap(in: string, selection: selectedRange(), prefix: "[", suffix: "](https://)"))
                return true
            case "1", "2", "3", "0":
                let level = Int(chars) ?? 0
                if let edit = LiveMarkdownEditorOps.toggleHeading(in: string, selection: selectedRange(), level: level) {
                    applyEdit(edit)
                }
                return true
            default:
                break
            }
        } else if flags == [.command, .shift] && chars == "s" {
            applyEdit(LiveMarkdownEditorOps.toggleWrap(in: string, selection: selectedRange(), prefix: "~~", suffix: "~~"))
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    // MARK: - Helpers

    func normalizeSelection(previous: NSRange, intent: MarkdownSelectionIntent) {
        let resolved = MarkdownSelectionResolver.resolveCaret(
            proposed: selectedRange(),
            previous: previous,
            in: currentDocument,
            textLength: (string as NSString).length,
            isSourceMode: isSourceMode,
            intent: intent
        )
        if resolved != selectedRange() {
            setSelectedRange(resolved)
        }
    }

    func applyEdit(_ edit: MarkdownTextEdit, preserveSelection: NSRange? = nil) {
        guard isEditable else { return }
        guard !hasMarkedText() else { return }
        let nsLength = (string as NSString).length
        let safeReplace = MarkdownSelectionResolver.clampedSelection(edit.replaceRange, maxLength: nsLength)
        guard shouldChangeText(in: safeReplace, replacementString: edit.replacement) else { return }

        let perform: () -> Void = {
            self.textStorage?.replaceCharacters(in: safeReplace, with: edit.replacement)
            let updatedLen = (self.string as NSString).length
            let nextSel = MarkdownSelectionResolver.clampedSelection(preserveSelection ?? edit.selectedRange, maxLength: updatedLen)
            self.setSelectedRange(nextSel)
            self.didChangeText()
        }

        if let coordinator {
            coordinator.performEditTransaction(perform)
        } else {
            perform()
        }
    }

    private func linkURL(at textViewPoint: NSPoint) -> String? {
        guard let storage = textStorage,
              let layout = liveLayoutManager,
              let container = textContainer,
              storage.length > 0 else { return nil }
        if let hit = layout.tableHit(at: textViewPoint, origin: textContainerOrigin) { return hit.link }
        let containerPoint = NSPoint(
            x: textViewPoint.x - textContainerOrigin.x,
            y: textViewPoint.y - textContainerOrigin.y
        )
        let glyphIdx = layout.glyphIndex(for: containerPoint, in: container, fractionOfDistanceThroughGlyph: nil)
        guard glyphIdx < layout.numberOfGlyphs else { return nil }
        let charIdx = layout.characterIndexForGlyph(at: glyphIdx)
        guard charIdx < storage.length else { return nil }
        var effectiveRange = NSRange(location: 0, length: 0)
        guard let url = storage.attribute(.liveMarkdownLinkURL, at: charIdx, effectiveRange: &effectiveRange) as? String,
              effectiveRange.length > 0 else { return nil }
        let linkGlyphs = layout.glyphRange(forCharacterRange: effectiveRange, actualCharacterRange: nil)
        let linkBounds = layout.boundingRect(forGlyphRange: linkGlyphs, in: container)
        return linkBounds.contains(containerPoint) ? url : nil
    }
}
