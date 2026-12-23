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
    private var lastRevealSignature: String = ""
    private var lastActiveLineIndices: Set<Int> = []
    private var isApplyingProgrammaticChange = false
    private var isInEditTransaction = false
    private var hasPendingExternalSync = false
    private var hasPendingModeChange = false
    private var noteUndoManagers: [UUID: UndoManager] = [:]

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

    func syncFromSwiftUI(_ nextParent: LiveMarkdownEditorView) {
        guard let textView else { return }
        let previousNoteID = lastNoteID
        parent = nextParent

        let switchedNote = previousNoteID != nextParent.noteID
        let switchedMode = lastSourceMode != nextParent.isSourceMode

        // 组合输入期间：若仅是模式切换或同笔记外部同步，延迟到组合结束；若用户明确切换了另一篇笔记，先提交未落地的组合文本再切换
        if textView.hasMarkedText() {
            if switchedNote {
                textView.unmarkText()
                if let oldID = previousNoteID {
                    // 旧笔记组合已结束，随后切换至新笔记（不把旧文本串写进新笔记）
                    _ = oldID
                }
            } else {
                if switchedMode { hasPendingModeChange = true }
                if textView.string != nextParent.text { hasPendingExternalSync = true }
                return
            }
        }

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
        } else if switchedMode || hasPendingModeChange {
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
        }

        let selection = MarkdownSelectionResolver.clampedSelection(
            textView.selectedRange(),
            maxLength: (currentText as NSString).length
        )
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
            affectedLineIndices: affectedLines
        )
    }

    // MARK: - NSTextViewDelegate

    public func undoManager(for view: NSTextView) -> UndoManager? {
        guard let noteID = lastNoteID else { return nil }
        if let existing = noteUndoManagers[noteID] {
            return existing
        }
        let manager = UndoManager()
        manager.levelsOfUndo = 80
        // 仅保留最近 16 篇笔记的独立撤销栈，严控内存占用
        if noteUndoManagers.count >= 16, let dropKey = noteUndoManagers.keys.first(where: { $0 != noteID }) {
            noteUndoManagers.removeValue(forKey: dropKey)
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
