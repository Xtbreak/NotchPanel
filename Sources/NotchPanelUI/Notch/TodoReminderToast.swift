import NotchPanelCore
import SwiftUI

/// 待办到期提醒浮窗：出现在刘海下方 6pt 处，绝不阻挡点击刘海展开工作台
public struct TodoReminderToastView: View {
    public let event: TodoReminderEvent
    public let onComplete: () -> Void
    public let onSnooze: () -> Void
    public let onDismiss: () -> Void

    static let inlineHeight: CGFloat = 42
    private let inline: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        event: TodoReminderEvent,
        onComplete: @escaping () -> Void,
        onSnooze: @escaping () -> Void,
        onDismiss: @escaping () -> Void,
        inline: Bool = false
    ) {
        self.event = event
        self.onComplete = onComplete
        self.onSnooze = onSnooze
        self.onDismiss = onDismiss
        self.inline = inline
    }

    public var body: some View {
        if inline {
            HStack(spacing: NotchSpace.xs) {
                Image(systemName: "bell.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(NotchPalette.warning)
                    .accessibilityHidden(true)
                Text("待办到期")
                    .font(NotchType.captionSemibold)
                    .foregroundStyle(NotchPalette.warning)
                    .fixedSize()
                Text(event.item.text)
                    .font(NotchType.bodyMedium)
                    .foregroundStyle(NotchPalette.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(1)
                    .notchHelp(event.categoryName + " · " + event.item.text)
                    .accessibilityLabel(event.categoryName + "，" + event.item.text)
                actions
            }
            .padding(.horizontal, NotchSpace.md)
            .frame(height: Self.inlineHeight)
            .background(NotchPalette.surface3)
            .overlay(alignment: .top) {
                Rectangle().fill(NotchPalette.warning.opacity(contrast == .increased ? 0.85 : 0.36))
                    .frame(height: contrast == .increased ? 1 : 0.75)
            }
        } else {
            floatingContent
        }
    }

    private var actions: some View {
        HStack(spacing: NotchSpace.xxs) {
            Button("完成") { onComplete() }
                .buttonStyle(NotchButtonStyle(role: .primary, compact: true))

            Button("+10 分") { onSnooze() }
                .buttonStyle(NotchButtonStyle(role: .secondary, compact: true))
                .accessibilityLabel("10 分钟后再提醒")
                .notchHelp("10 分钟后再提醒")

            NotchIconButton(systemName: "xmark", size: 24, helpText: "关闭提醒", action: onDismiss)
        }
        .fixedSize()
    }

    private var floatingContent: some View {
        HStack(spacing: NotchSpace.xs) {
            NotchMedallion(symbol: "bell.fill", tint: NotchTheme.priorityColor(event.item.priority.rawValue), size: 26)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: NotchSpace.xxs) {
                    Text("待办到期")
                        .font(NotchType.captionSemibold)
                        .foregroundStyle(NotchPalette.warning)
                        .fixedSize()
                    Text("·")
                        .font(NotchType.caption)
                        .foregroundStyle(NotchPalette.textTertiary)
                    Text(event.categoryName)
                        .lineLimit(1)
                        .notchHelp(event.categoryName)
                        .font(NotchType.caption)
                        .foregroundStyle(NotchPalette.textSecondary)
                }

                Text(event.item.text)
                    .font(NotchType.bodyMedium)
                    .foregroundStyle(NotchPalette.textPrimary)
                    .lineLimit(2)
                    .notchHelp(event.item.text)
            }

            Spacer(minLength: 0)

            actions
        }
        .padding(.horizontal, NotchSpace.sm)
        .padding(.vertical, 10)
        .frame(idealWidth: 376, maxWidth: 376)
        .frame(minHeight: 68)
        .background {
            ZStack {
                if !reduceTransparency {
                    VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                }
                NotchPalette.surface3.opacity(reduceTransparency ? 1.0 : 0.96)
            }
            .clipShape(RoundedRectangle(cornerRadius: NotchRadius.l, style: .continuous))
        }
        .overlay {
            RoundedRectangle(cornerRadius: NotchRadius.l, style: .continuous)
                .strokeBorder(NotchPalette.warning.opacity(0.32), lineWidth: 0.75)
        }
        .preferredColorScheme(.dark)
    }
}

/// 兼容存量调用，沿用工作台的主次按钮样式。
public struct NotchPillButtonStyle: ButtonStyle {
    public let prominent: Bool

    public init(prominent: Bool = false) {
        self.prominent = prominent
    }

    public func makeBody(configuration: Configuration) -> some View {
        NotchButtonStyle(role: prominent ? .primary : .secondary).makeBody(configuration: configuration)
    }
}
