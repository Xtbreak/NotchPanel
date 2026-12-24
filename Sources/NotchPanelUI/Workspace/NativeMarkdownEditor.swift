import AppKit
import NotchPanelCore
import SwiftUI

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

    public func makeCoordinator() -> MarkdownEditorCoordinator {
        MarkdownEditorCoordinator(self)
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
        textView.insertionPointColor = NSColor(calibratedRed: 0.302, green: 0.639, blue: 1.0, alpha: 1.0)
        textView.selectedTextAttributes = [
            .backgroundColor: NSColor(calibratedRed: 0.302, green: 0.639, blue: 1.0, alpha: 0.28),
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

    public func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.syncFromSwiftUI(self)
    }
}
