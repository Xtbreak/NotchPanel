import AppKit
import NotchPanelCore
import SwiftUI

/// 纯原生类 Typora 无缝即时渲染画布：单 TextKit 1 视图合流编辑与阅读，支持源码模式切换与中文输入法保护
public struct LiveMarkdownEditorView: NSViewRepresentable {
    public let noteID: UUID
    @Binding public var text: String
    @Binding public var isSourceMode: Bool

    let summaryTitle: String?

    public init(noteID: UUID, text: Binding<String>, isSourceMode: Binding<Bool>, summaryTitle: String? = nil) {
        self.summaryTitle = summaryTitle
        self.noteID = noteID
        self._text = text
        self._isSourceMode = isSourceMode
    }

    public func makeCoordinator() -> MarkdownEditorCoordinator {
        MarkdownEditorCoordinator(self)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.configureNotchEditorScrolling()

        let textStorage = NSTextStorage()
        let layoutManager = LiveMarkdownLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        let textContainer = NSTextContainer(size: NSSize(width: 560, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = true
        layoutManager.addTextContainer(textContainer)

        let textView = LiveMarkdownNSTextView(frame: .zero, textContainer: textContainer)
        textView.liveLayoutManager = layoutManager
        textView.coordinator = context.coordinator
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
        textView.usesRuler = false
        textView.usesInspectorBar = false
        textView.usesFontPanel = false
        textView.smartInsertDeleteEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        if #available(macOS 14.0, *) {
            textView.inlinePredictionType = .no
        }
        if #available(macOS 15.0, *) {
            textView.writingToolsBehavior = .none
        }
        textView.drawsBackground = false
        textView.setAccessibilityLabel("笔记正文")
        textView.setAccessibilityHelp("支持 Markdown，按 Command 加斜杠切换源码模式")
        textView.insertionPointColor = NSColor(NotchPalette.accent)
        textView.selectedTextAttributes = [
            .backgroundColor: NSColor(NotchPalette.accent).withAlphaComponent(0.32),
        ]
        textView.textContainerInset = NSSize(width: 16, height: 14)
        textView.typingAttributes = LiveMarkdownStyler.defaultTypingAttributes
        textView.string = text

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.lastNoteID = noteID
        context.coordinator.lastSourceMode = isSourceMode
        context.coordinator.restyle(force: true)
        return scrollView
    }

    public static func dismantleNSView(_ nsView: NSScrollView, coordinator: MarkdownEditorCoordinator) {
        coordinator.textView?.tableEditor?.finish()
        coordinator.finishCompositionIfNeeded()
    }

    public func updateNSView(_ nsView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.syncFromSwiftUI(self)
        // 原生编辑器不会自动响应 SwiftUI 的 disabled。只释放自己的焦点，不抢走弹窗输入框。
        guard let editor = coordinator.textView else { return }
        let enabled = context.environment.isEnabled
        guard editor.isEditable != enabled else { return }
        if !enabled {
            editor.tableEditor?.finish()
            coordinator.finishCompositionIfNeeded()
            if let window = editor.window, window.firstResponder === editor {
                window.makeFirstResponder(nil)
            }
        }
        editor.isSelectable = enabled
        editor.isEditable = enabled
    }
}
