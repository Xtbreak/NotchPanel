import AppKit
import NotchPanelCore
import SwiftUI

/// API 弹窗专用暗色凹槽普通文本输入框（28pt 统一高度，聚焦 Signal Blue 边框）。
struct ObsidianAPITextField: View {
    let placeholder: String
    @Binding var text: String
    let disabled: Bool

    @FocusState private var isFocused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(NotchType.calloutRegular)
            .foregroundStyle(NotchPalette.textPrimary)
            .focused($isFocused)
            .padding(.horizontal, 10)
            .frame(height: NotchTheme.controlHeight)
            .background(NotchPalette.inset, in: shape)
            .overlay(
                shape.strokeBorder(
                    disabled
                        ? NotchPalette.separator
                        : (isFocused ? NotchPalette.accent.opacity(0.65) : NotchPalette.borderHairline),
                    lineWidth: isFocused ? 1.0 : 0.75
                )
            )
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

    private var showSavedMask: Bool {
        hasSavedSecret && text.isEmpty && !isFocused
    }

    private var activePrompt: String {
        if showSavedMask { return "" }
        return hasSavedSecret ? "输入新密钥，留空保持不变" : emptyPlaceholder
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        ZStack(alignment: .leading) {
            SecureField(activePrompt, text: $text)
                .textFieldStyle(.plain)
                .font(NotchType.calloutRegular)
                .foregroundStyle(NotchPalette.textPrimary)
                .focused($isFocused)
                .disabled(disabled)

            if showSavedMask {
                HStack(spacing: 6) {
                    Text("••••••••••••••••••••")
                        .font(NotchType.callout)
                        .tracking(1.1)
                        .foregroundStyle(NotchPalette.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: NotchSpace.xxs)
                    Text("点击替换")
                        .font(NotchType.caption)
                        .foregroundStyle(NotchPalette.textTertiary)
                        .lineLimit(1)
                }
                .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: NotchTheme.controlHeight)
        .background(NotchPalette.inset, in: shape)
        .overlay(
            shape.strokeBorder(
                disabled
                    ? NotchPalette.separator
                    : (isFocused ? NotchPalette.accent.opacity(0.65) : NotchPalette.borderHairline),
                lineWidth: isFocused ? 1.0 : 0.75
            )
        )
        .contentShape(shape)
        .onTapGesture {
            if !disabled { isFocused = true }
        }
        .iBeamCursor(enabled: !disabled)
    }
}

/// 纯原生暗色多行提示词编辑器：隐藏滚动条，统一 Signal Blue 光标与墨岩文字色。
struct ObsidianPromptTextEditor: NSViewRepresentable {
    @Binding var text: String
    let disabled: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.appearance = NSAppearance(named: .darkAqua)

        if let textView = scrollView.documentView as? NSTextView {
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
        }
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
