import AppKit
import NotchPanelCore

/// 实时 Markdown 编辑器协调器：
/// - 统一编辑事务与按笔记 ID 隔离的独立 UndoManager，避免跨笔记串撤销
/// - 完整保护中文输入法组合态（`hasMarkedText()`），延迟外部同步与模式切换直至组合结束
/// - 光标仅移动时采用受影响行增量样式刷新，避免全文属性重建与全量重排
@MainActor
public final class MarkdownEditorCoordinator: NSObject, NSTextViewDelegate {
    var parent: LiveMarkdownEditorView
    weak var textView: LiveMarkdownNSTextView?
    var lastNoteID: UUID?
    var lastSourceMode: Bool = false

    private(set) var cachedText: String = ""
    private(set) var cachedDocument = MarkdownDocumentParseResult(lines: [])
    private var summaryPrefixLength = 0
    private var lastRevealSignature: String = ""
    private var lastActiveLineIndices: Set<Int> = []
    private var isApplyingProgrammaticChange = false
    private var isInEditTransaction = false
    private var hasPendingExternalSync = false
    private var hasPendingModeChange = false
    private var noteUndoManagers: [UUID: UndoManager] = [:]
    private var undoAccessOrder: [UUID] = []
    private var editorHasFocus = false

    func setEditorFocus(_ focused: Bool) {
        guard focused != editorHasFocus else { return }
        editorHasFocus = focused
        restyle(force: false)
    }

    init(_ parent: LiveMarkdownEditorView) {
        self.parent = parent
    }

    func toggleSourceMode() {
        parent.isSourceMode.toggle()
    }

    /// 供 LiveMarkdownNSTextView 在单次事务中完成「原文替换 -> 选区更新 -> didChangeText -> 一次样式与绑定同步」
    func performEditTransaction(_ body: () -> Void) {
        guard let textView else { return }
        let wasInTransaction = isInEditTransaction
        isInEditTransaction = true
        body()
        isInEditTransaction = wasInTransaction
        guard !wasInTransaction, !textView.hasMarkedText() else { return }
        parent.text = textView.string
        restyle(force: true)
    }

    func finishCompositionIfNeeded() {
        guard let textView, textView.hasMarkedText() else { return }
        // 组合文字属于旧绑定。隔离解标的同步通知，提交后才安装新绑定。
        isApplyingProgrammaticChange = true
        textView.unmarkText()
        let original = parent
        let previousValue = original.text
        let committed = textView.string
        isApplyingProgrammaticChange = false
        if previousValue != committed {
            // SwiftUI 正在刷新视图，下一次主线程调度只回写未被其他编辑覆盖的旧笔记。
            Task { @MainActor in
                guard original.text == previousValue else { return }
                original.text = committed
            }
        }
    }

    func syncFromSwiftUI(_ nextParent: LiveMarkdownEditorView) {
        guard let textView else { return }
        let switchedNote = lastNoteID != nextParent.noteID
        let switchedMode = lastSourceMode != nextParent.isSourceMode
        let changedTitle = parent.summaryTitle != nextParent.summaryTitle

        if switchedNote || switchedMode || textView.string != nextParent.text {
            textView.tableEditor?.finish(commit: switchedNote || textView.string == nextParent.text)
        }
        if textView.hasMarkedText() {
            if switchedNote {
                finishCompositionIfNeeded()
            } else {
                parent = nextParent
                if switchedMode || changedTitle { hasPendingModeChange = true }
                if cachedText != nextParent.text { hasPendingExternalSync = true }
                return
            }
        }
        parent = nextParent

        let textChangedExternally = textView.string != nextParent.text

        if switchedNote || textChangedExternally {
            let previousSelection = textView.selectedRange()
            isApplyingProgrammaticChange = true
            textView.string = nextParent.text
            isApplyingProgrammaticChange = false

            let newLength = (textView.string as NSString).length
            if switchedNote {
                lastNoteID = nextParent.noteID
                textView.setSelectedRange(NSRange(location: 0, length: 0))
                textView.scrollToBeginningOfDocument(nil)
            } else {
                let clamped = MarkdownSelectionResolver.clampedSelection(previousSelection, maxLength: newLength)
                textView.setSelectedRange(clamped)
            }
            lastSourceMode = nextParent.isSourceMode
            hasPendingExternalSync = false
            hasPendingModeChange = false
            restyle(force: true)
        } else if switchedMode || changedTitle || hasPendingModeChange {
            lastSourceMode = nextParent.isSourceMode
            hasPendingModeChange = false
            restyle(force: true)
        }
    }

    func restyle(force: Bool) {
        guard let textView, let layoutManager = textView.liveLayoutManager else { return }
        guard !textView.hasMarkedText() else { return }

        let currentText = textView.string
        let textChanged = currentText != cachedText
        if force || textChanged {
            cachedText = currentText
            cachedDocument = LiveMarkdownParser.parse(currentText)
            // 旧纪要只折叠同名首行，保留原文件、原始选区和撤销坐标。
            summaryPrefixLength = parent.summaryTitle.map {
                RecordingSummaryBody(currentText, title: $0).titlePrefix.utf16.count
            } ?? 0
        }

        // 未聚焦的阅读状态不显露最后一行的围栏或链接分隔符。
        let selection = editorHasFocus
            ? MarkdownSelectionResolver.clampedSelection(textView.selectedRange(), maxLength: (currentText as NSString).length)
            : NSRange(location: NSNotFound, length: 0)
        let signature = MarkdownSelectionResolver.revealSignature(
            for: cachedDocument,
            selection: selection,
            isSourceMode: parent.isSourceMode
        )
        let currentActiveLines = MarkdownSelectionResolver.activeLineIndices(
            for: cachedDocument,
            selection: selection
        )

        if !force && !textChanged && signature == lastRevealSignature {
            layoutManager.activeSelection = selection
            textView.typingAttributes = LiveMarkdownStyler.typingAttributes(
                for: cachedDocument,
                selection: selection,
                isSourceMode: parent.isSourceMode
            )
            return
        }

        let affectedLines: Set<Int>? = (!force && !textChanged)
            ? lastActiveLineIndices.union(currentActiveLines)
            : nil

        lastRevealSignature = signature
        lastActiveLineIndices = currentActiveLines

        LiveMarkdownStyler.apply(
            document: cachedDocument,
            to: textView,
            layoutManager: layoutManager,
            selection: selection,
            isSourceMode: parent.isSourceMode,
            summaryPrefixLength: summaryPrefixLength,
            affectedLineIndices: affectedLines
        )
    }

    // MARK: - NSTextViewDelegate

    public func undoManager(for view: NSTextView) -> UndoManager? {
        guard let noteID = lastNoteID else { return nil }
        if undoAccessOrder.last != noteID {
            undoAccessOrder.removeAll { $0 == noteID }
            undoAccessOrder.append(noteID)
        }
        if let existing = noteUndoManagers[noteID] {
            return existing
        }
        let manager = UndoManager()
        manager.levelsOfUndo = 80
        // 仅保留最近 16 篇笔记的独立撤销栈，严控内存占用
        if undoAccessOrder.count > 16 {
            noteUndoManagers.removeValue(forKey: undoAccessOrder.removeFirst())
        }
        noteUndoManagers[noteID] = manager
        return manager
    }

    public func textDidChange(_ notification: Notification) {
        guard !isApplyingProgrammaticChange, !isInEditTransaction, let textView else { return }
        guard !textView.hasMarkedText() else { return }

        parent.text = textView.string
        if hasPendingModeChange {
            lastSourceMode = parent.isSourceMode
            hasPendingModeChange = false
        }
        hasPendingExternalSync = false
        restyle(force: true)
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        guard !isApplyingProgrammaticChange, !isInEditTransaction, let textView else { return }
        guard !textView.hasMarkedText() else { return }

        if hasPendingModeChange || hasPendingExternalSync {
            syncFromSwiftUI(parent)
            return
        }
        restyle(force: false)
    }
}
