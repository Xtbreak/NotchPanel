import AppKit
import NotchPanelCore
import SwiftUI

/// 保留精简块级解析模型以兼容既有测试与外部工具调用
public enum MarkdownBlock: Identifiable, Equatable, Sendable {
    case heading(level: Int, text: String, index: Int)
    case paragraph(text: String, index: Int)
    case bulletItem(text: String, index: Int)
    case numberedItem(number: String, text: String, index: Int)
    case quote(text: String, index: Int)
    case codeBlock(language: String, code: String, index: Int)

    public var id: Int {
        switch self {
        case .heading(_, _, let i), .paragraph(_, let i), .bulletItem(_, let i),
             .numberedItem(_, _, let i), .quote(_, let i), .codeBlock(_, _, let i):
            return i
        }
    }
}

public enum NativeMarkdownParser {
    public static func parse(_ markdown: String) -> [MarkdownBlock] {
        let lines = markdown.components(separatedBy: .newlines)
        var blocks: [MarkdownBlock] = []
        var index = 0
        var idx = 0
        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                idx += 1
                while idx < lines.count && !lines[idx].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[idx])
                    idx += 1
                }
                blocks.append(.codeBlock(language: lang, code: codeLines.joined(separator: "\n"), index: index))
                index += 1
                idx += 1
                continue
            }
            if trimmed.isEmpty { idx += 1; continue }
            if trimmed.hasPrefix("### ") {
                blocks.append(.heading(level: 3, text: String(trimmed.dropFirst(4)), index: index))
            } else if trimmed.hasPrefix("## ") {
                blocks.append(.heading(level: 2, text: String(trimmed.dropFirst(3)), index: index))
            } else if trimmed.hasPrefix("# ") {
                blocks.append(.heading(level: 1, text: String(trimmed.dropFirst(2)), index: index))
            } else if trimmed.hasPrefix("> ") {
                blocks.append(.quote(text: String(trimmed.dropFirst(2)), index: index))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                blocks.append(.bulletItem(text: String(trimmed.dropFirst(2)), index: index))
            } else if let dotRange = trimmed.range(of: ". "),
                      trimmed[..<dotRange.lowerBound].allSatisfy(\.isNumber),
                      !trimmed[..<dotRange.lowerBound].isEmpty {
                blocks.append(.numberedItem(
                    number: String(trimmed[..<dotRange.lowerBound]),
                    text: String(trimmed[dotRange.upperBound...]),
                    index: index
                ))
            } else {
                blocks.append(.paragraph(text: line, index: index))
            }
            index += 1
            idx += 1
        }
        return blocks
    }
}

/// 纯原生类 Typora 无缝即时渲染画布：单 TextKit 1 视图合流编辑与阅读，支持源码模式切换与中文输入法保护
public struct LiveMarkdownEditorView: NSViewRepresentable {
    public let noteID: UUID
    @Binding public var text: String
    @Binding public var isSourceMode: Bool

    public init(noteID: UUID, text: Binding<String>, isSourceMode: Binding<Bool>) {
        self.noteID = noteID
        self._text = text
        self._isSourceMode = isSourceMode
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        scrollView.appearance = NSAppearance(named: .darkAqua)

        let textStorage = NSTextStorage()
        let layoutManager = LiveMarkdownLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        let textContainer = NSTextContainer(size: NSSize(width: 560, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = true
        layoutManager.addTextContainer(textContainer)

        let textView = LiveMarkdownNSTextView(frame: .zero, textContainer: textContainer)
        textView.liveLayoutManager = layoutManager
        textView.delegate = context.coordinator
        textView.onToggleSourceMode = { [weak coordinator = context.coordinator] in
            coordinator?.toggleSourceMode()
        }
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.drawsBackground = false
        textView.insertionPointColor = NSColor(calibratedRed: 0.36, green: 0.74, blue: 0.96, alpha: 1.0)
        textView.selectedTextAttributes = [
            .backgroundColor: NSColor(calibratedRed: 0.28, green: 0.66, blue: 1.0, alpha: 0.28),
        ]
        textView.textContainerInset = NSSize(width: 14, height: 14)
        textView.typingAttributes = LiveMarkdownStyler.defaultTypingAttributes
        textView.string = text

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.lastNoteID = noteID
        context.coordinator.lastSourceMode = isSourceMode
        context.coordinator.restyle(force: true)
        return scrollView
    }

    public func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = context.coordinator.textView else { return }
        context.coordinator.parent = self

        let switchedNote = context.coordinator.lastNoteID != noteID
        let switchedMode = context.coordinator.lastSourceMode != isSourceMode
        let textChangedExternally = !textView.hasMarkedText() && textView.string != text

        if switchedNote || textChangedExternally {
            let previousSelection = textView.selectedRange()
            context.coordinator.isApplyingProgrammaticChange = true
            textView.string = text
            context.coordinator.isApplyingProgrammaticChange = false

            if switchedNote {
                context.coordinator.lastNoteID = noteID
                textView.setSelectedRange(NSRange(location: 0, length: 0))
                textView.scrollToBeginningOfDocument(nil)
            } else if previousSelection.location <= (textView.string as NSString).length {
                textView.setSelectedRange(previousSelection)
            }
            context.coordinator.lastSourceMode = isSourceMode
            context.coordinator.restyle(force: true)
        } else if switchedMode {
            context.coordinator.lastSourceMode = isSourceMode
            context.coordinator.restyle(force: true)
        }
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: LiveMarkdownEditorView
        weak var textView: LiveMarkdownNSTextView?
        var lastNoteID: UUID?
        var lastSourceMode: Bool = false
        var isApplyingProgrammaticChange = false
        private var cachedText: String = ""
        private var cachedDocument = MarkdownDocumentParseResult(lines: [])
        private var lastActiveLineIndex: Int?
        private var lastActiveSpanSignature: String = ""

        init(_ parent: LiveMarkdownEditorView) {
            self.parent = parent
        }

        func toggleSourceMode() {
            parent.isSourceMode.toggle()
        }

        func restyle(force: Bool) {
            guard let textView, let layoutManager = textView.liveLayoutManager else { return }
            guard !textView.hasMarkedText() else { return }

            let currentText = textView.string
            let textChanged = currentText != cachedText
            if force || textChanged {
                cachedText = currentText
                cachedDocument = LiveMarkdownParser.parse(currentText)
            }

            let selection = textView.selectedRange()
            let activeLineIdx = cachedDocument.lines.first(where: {
                selection.location >= $0.lineRange.location && selection.location <= NSMaxRange($0.lineRange)
            })?.lineIndex
            let activeSpanSig: String = {
                guard let lineIdx = activeLineIdx, lineIdx < cachedDocument.lines.count else { return "" }
                return cachedDocument.lines[lineIdx].inlineSpans
                    .filter { span in
                        if selection.length == 0 {
                            return selection.location >= span.fullRange.location && selection.location <= NSMaxRange(span.fullRange)
                        }
                        return NSIntersectionRange(selection, span.fullRange).length > 0
                    }
                    .map { "\($0.fullRange.location):\($0.fullRange.length)" }
                    .joined(separator: ",")
            }()

            if !force && !textChanged && activeLineIdx == lastActiveLineIndex && activeSpanSig == lastActiveSpanSignature {
                return
            }
            lastActiveLineIndex = activeLineIdx
            lastActiveSpanSignature = activeSpanSig

            LiveMarkdownStyler.apply(
                document: cachedDocument,
                to: textView,
                layoutManager: layoutManager,
                selection: selection,
                isSourceMode: parent.isSourceMode
            )
        }

        public func textDidChange(_ notification: Notification) {
            guard !isApplyingProgrammaticChange, let textView else { return }
            guard !textView.hasMarkedText() else { return }
            parent.text = textView.string
            restyle(force: true)
        }

        public func textViewDidChangeSelection(_ notification: Notification) {
            guard !isApplyingProgrammaticChange, let textView else { return }
            guard !textView.hasMarkedText() else { return }
            restyle(force: false)
        }
    }
}

/// 定制 NSTextView：支持空文占位提示、点击勾选任务复选框、⌘+点击链接、智能回车/退格/缩进与 Typora 格式化快捷键
final class LiveMarkdownNSTextView: NSTextView {
    weak var liveLayoutManager: LiveMarkdownLayoutManager?
    var onToggleSourceMode: (() -> Void)?

    private let placeholderText = "开始记录，支持 Markdown 即时排版（⌘/ 切换源码）..."

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.white.withAlphaComponent(0.28),
            ]
            let pt = NSPoint(x: textContainerOrigin.x + 5, y: textContainerOrigin.y)
            (placeholderText as NSString).draw(at: pt, withAttributes: attrs)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if liveLayoutManager?.checkboxRange(at: pt, textContainerOrigin: textContainerOrigin) != nil {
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
        let pt = convert(event.locationInWindow, from: nil)

        // 1. 直接单击任务清单复选框切换勾选状态
        if let boxRange = liveLayoutManager?.checkboxRange(at: pt, textContainerOrigin: textContainerOrigin),
           let edit = LiveMarkdownEditorOps.toggleTaskCheckbox(in: string, checkboxRange: boxRange) {
            applyEdit(edit, restoreSelection: false)
            return
        }

        // 2. 按住 ⌘ 单击 Markdown 超链接安全打开浏览器
        if event.modifierFlags.contains(.command), let urlString = linkURL(at: pt),
           let url = URL(string: urlString),
           let scheme = url.scheme?.lowercased(),
           ["http", "https", "mailto"].contains(scheme) {
            NSWorkspace.shared.open(url)
            return
        }

        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(),
           let ascii = Self.markdownPrefixASCII(for: event) {
            let sel = selectedRange()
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
        }
        super.keyDown(with: event)
    }

    /// 按物理键码识别常见 Markdown 行首符号，绕过中文输入法（如微信输入法 `-` 弹出的符号选单）
    private static func markdownPrefixASCII(for event: NSEvent) -> String? {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let shiftOnly = flags == .shift
        let noMods = flags.isEmpty
        switch event.keyCode {
        case 27 where noMods: return "-"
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

    override func insertNewline(_ sender: Any?) {
        let sel = selectedRange()
        if !hasMarkedText(), sel.length == 0,
           let edit = LiveMarkdownEditorOps.smartNewline(in: string, at: sel.location) {
            applyEdit(edit)
            return
        }
        super.insertNewline(sender)
    }

    override func deleteBackward(_ sender: Any?) {
        let sel = selectedRange()
        if !hasMarkedText(), sel.length == 0, !(liveLayoutManager?.isSourceMode ?? false),
           let edit = LiveMarkdownEditorOps.smartBackspace(in: string, at: sel.location) {
            applyEdit(edit)
            return
        }
        super.deleteBackward(sender)
    }

    override func insertTab(_ sender: Any?) {
        if !hasMarkedText(),
           let edit = LiveMarkdownEditorOps.adjustListIndent(in: string, selection: selectedRange(), outdent: false) {
            applyEdit(edit)
            return
        }
        super.insertTab(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        if !hasMarkedText(),
           let edit = LiveMarkdownEditorOps.adjustListIndent(in: string, selection: selectedRange(), outdent: true) {
            applyEdit(edit)
            return
        }
        super.insertBacktab(sender)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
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
                let sel = selectedRange()
                let edit = LiveMarkdownEditorOps.toggleWrap(in: string, selection: sel, prefix: "[", suffix: "](https://)")
                applyEdit(edit)
                return true
            case "1", "2", "3", "0":
                let level = Int(chars) ?? 0
                applyEdit(LiveMarkdownEditorOps.toggleHeading(in: string, selection: selectedRange(), level: level))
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

    private func applyEdit(_ edit: MarkdownTextEdit, restoreSelection: Bool = true) {
        guard shouldChangeText(in: edit.replaceRange, replacementString: edit.replacement) else { return }
        textStorage?.replaceCharacters(in: edit.replaceRange, with: edit.replacement)
        didChangeText()
        if restoreSelection {
            setSelectedRange(edit.selectedRange)
        }
    }

    private func linkURL(at textViewPoint: NSPoint) -> String? {
        guard let storage = textStorage, storage.length > 0 else { return nil }
        let idx = characterIndexForInsertion(at: textViewPoint)
        guard idx < storage.length else { return nil }
        return storage.attribute(.liveMarkdownLinkURL, at: idx, effectiveRange: nil) as? String
    }
}
