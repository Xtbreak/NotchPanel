import AppKit
import NotchPanelCore
import SwiftUI

/// API 高级设置的普通文本输入框。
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

struct APIServiceDisclosure: View {
    let title: String
    @Binding var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovered = false

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : NotchMotion.fast) { expanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .frame(width: 12)
                    .foregroundStyle(hovered ? NotchPalette.accent : NotchPalette.textSecondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .accessibilityHidden(true)
                Text(title)
                    .font(NotchType.bodyMedium)
                    .foregroundStyle(NotchPalette.textPrimary)
            }
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .fixedSize()
        .buttonStyle(NotchPressStyle(scale: 1))
        .notchFocusRing(radius: NotchRadius.xs)
        .onHover { hovered = $0 }
        .accessibilityValue(expanded ? "已展开" : "已折叠")
        .notchHelp(expanded ? "收起高级设置" : "展开高级设置")
    }
}

/// API 密钥输入框：已存 Keychain 且未编辑时以圆点占位符占满，聚焦清空待替换，留空失焦还原占位，绝不回显明文。
struct ObsidianAPISecretField: View {
    let emptyPlaceholder: String
    @Binding var text: String
    let hasSavedSecret: Bool
    let disabled: Bool

    @Environment(\.isEnabled) private var isEnabled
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
                    Image(systemName: "pencil")
                        .font(NotchType.callout)
                        .foregroundStyle(isHovered ? NotchPalette.accent : NotchPalette.textTertiary)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, NotchSpace.sm)
        .modifier(SettingsInsetControl(focused: isFocused, hovered: isHovered, disabled: disabled))
        .onTapGesture {
            if isEnabled && !disabled { isFocused = true }
        }
        .onHover { isHovered = $0 && isEnabled && !disabled }
        .iBeamCursor(enabled: isEnabled && !disabled)
        .opacity(isEnabled && !disabled ? 1 : 0.55)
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
        textView.textColor = NSColor(NotchPalette.textPrimary)
        textView.insertionPointColor = NSColor(NotchPalette.accent)
        textView.selectedTextAttributes = [
            .backgroundColor: NSColor(NotchPalette.accent).withAlphaComponent(0.25)
        ]
        textView.textContainerInset = NSSize(width: 8, height: 8)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3.5
        textView.defaultParagraphStyle = style
        textView.typingAttributes = [
            .font: NSFont.systemFont(ofSize: 11.5),
            .foregroundColor: NSColor(NotchPalette.textPrimary),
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
