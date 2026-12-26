import AppKit
import NotchPanelCore
import SwiftUI

/// API 弹窗专用暗色凹槽普通文本输入框（28pt 统一高度，聚焦 Signal Blue 边框）。
struct ObsidianAPITextField: View {
    let placeholder: String
    @Binding var text: String
    let disabled: Bool

    @FocusState private var isFocused: Bool
    @ViewState private var isHovered = false

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(NotchType.calloutRegular)
            .foregroundStyle(disabled ? NotchPalette.textTertiary : NotchPalette.textPrimary)
            .focused($isFocused)
            .autocorrectionDisabled()
            .frame(minWidth: 0, maxWidth: .infinity)
            .padding(.horizontal, NotchSpace.sm)
            .modifier(SettingsInsetControl(focused: isFocused, hovered: isHovered, disabled: disabled))
            .onHover { isHovered = $0 && !disabled }
            .iBeamCursor(enabled: !disabled)
            .disabled(disabled)
    }
}

/// API 密钥输入框：已存 Keychain 且未编辑时以圆点占位符占满，聚焦清空待替换，留空失焦还原占位，绝不回显明文。
struct ObsidianAPISecretField: View {
    let emptyPlaceholder: String
    @Binding var text: String
    let hasSavedSecret: Bool
    let disabled: Bool

    @FocusState private var isFocused: Bool
    @ViewState private var isHovered = false

    private var showSavedMask: Bool {
        hasSavedSecret && text.isEmpty && !isFocused
    }

    private var activePrompt: String {
        if showSavedMask { return "" }
        return hasSavedSecret ? "输入新密钥，留空保持不变" : emptyPlaceholder
    }

    var body: some View {
        ZStack(alignment: .leading) {
            SecureField(activePrompt, text: $text)
                .textFieldStyle(.plain)
                .font(NotchType.calloutRegular)
                .foregroundStyle(disabled ? NotchPalette.textTertiary : NotchPalette.textPrimary)
                .focused($isFocused)
                .autocorrectionDisabled()
                .frame(minWidth: 0, maxWidth: .infinity)
                .disabled(disabled)

            if showSavedMask {
                HStack(spacing: 6) {
                    Text("••••••••••••")
                        .font(NotchType.callout)
                        .tracking(1.1)
                        .foregroundStyle(NotchPalette.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: NotchSpace.xxs)
                    Text(disabled ? "已停用" : "点击替换")
                        .font(NotchType.caption)
                        .foregroundStyle(NotchPalette.textTertiary)
                        .lineLimit(1)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, NotchSpace.sm)
        .modifier(SettingsInsetControl(focused: isFocused, hovered: isHovered, disabled: disabled))
        .onTapGesture {
            if !disabled { isFocused = true }
        }
        .onHover { isHovered = $0 && !disabled }
        .iBeamCursor(enabled: !disabled)
    }
}

/// 原生多行提示词编辑器，与笔记正文共用深色滚动样式。
struct ObsidianPromptTextEditor: NSViewRepresentable {
    @Binding var text: String
    let disabled: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.configureNotchEditorScrolling()
        // 模板是纯文本，使用连续排版，避免首次拖到底后系统修正预估行高再多出几行。
        let textView = NSTextView(usingTextLayoutManager: false)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 420, height: CGFloat.greatestFiniteMagnitude)
        textView.setAccessibilityLabel("总结提示词")
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.drawsBackground = false
        textView.font = NSFont.systemFont(ofSize: 11.5)
        textView.textColor = NSColor(calibratedRed: 0.929, green: 0.933, blue: 0.941, alpha: 1.0)
        textView.insertionPointColor = NSColor(calibratedRed: 0.302, green: 0.639, blue: 1.0, alpha: 1.0)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3.5
        textView.defaultParagraphStyle = style
        textView.typingAttributes = [
            .font: NSFont.systemFont(ofSize: 11.5),
            .foregroundColor: NSColor(calibratedRed: 0.929, green: 0.933, blue: 0.941, alpha: 1.0),
            .paragraphStyle: style,
        ]
        textView.string = text
        textView.isEditable = !disabled
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = nsView.documentView as? NSTextView else { return }
        textView.isEditable = !disabled
        if textView.string != text {
            textView.string = text
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ObsidianPromptTextEditor
        init(_ parent: ObsidianPromptTextEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }
    }
}

struct APIConsoleLinkStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @ViewState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NotchType.captionMedium)
            .foregroundStyle(enabled ? NotchPalette.accent : NotchPalette.textDisabled)
            .underline(enabled && (hovered || configuration.isPressed))
            .onHover { hovered = $0 }
    }
}
