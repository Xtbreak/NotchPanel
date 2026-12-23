import NotchPanelCore
import SwiftUI

/// API 弹窗专用暗色凹槽普通文本输入框。
struct ObsidianAPITextField: View {
    let placeholder: String
    @Binding var text: String
    let disabled: Bool

    private var inputSurface: Color {
        Color(red: 0.067, green: 0.072, blue: 0.082)
    }

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 11.5))
            .foregroundStyle(NotchTheme.textPrimary)
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(inputSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.white.opacity(disabled ? 0.04 : 0.08), lineWidth: 0.7)
            )
            .iBeamCursor(enabled: !disabled)
            .disabled(disabled)
    }
}

/// API 密钥输入框：已存 Keychain 且未编辑时以圆点占位符占满，聚焦即清空待替换，留空失焦自动还原占位，绝不回显明文。
struct ObsidianAPISecretField: View {
    let emptyPlaceholder: String
    @Binding var text: String
    let hasSavedSecret: Bool
    let disabled: Bool

    @FocusState private var isFocused: Bool

    private var inputSurface: Color {
        Color(red: 0.067, green: 0.072, blue: 0.082)
    }

    private var showSavedMask: Bool {
        hasSavedSecret && text.isEmpty && !isFocused
    }

    private var activePrompt: String {
        if showSavedMask { return "" }
        return hasSavedSecret ? "输入新密钥以替换，留空保留原密钥" : emptyPlaceholder
    }

    var body: some View {
        ZStack(alignment: .leading) {
            SecureField(activePrompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(NotchTheme.textPrimary)
                .focused($isFocused)
                .disabled(disabled)

            if showSavedMask {
                HStack(spacing: 6) {
                    Text("••••••••••••••••••••")
                        .font(.system(size: 12, weight: .medium))
                        .tracking(1.1)
                        .foregroundStyle(NotchTheme.textPrimary.opacity(0.74))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("点击替换")
                        .font(.system(size: 9.5))
                        .foregroundStyle(NotchTheme.textTertiary)
                        .lineLimit(1)
                }
                .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(inputSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    Color.white.opacity(disabled ? 0.04 : (isFocused ? 0.16 : 0.08)),
                    lineWidth: 0.7
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onTapGesture {
            if !disabled {
                isFocused = true
            }
        }
        .iBeamCursor(enabled: !disabled)
    }
}
