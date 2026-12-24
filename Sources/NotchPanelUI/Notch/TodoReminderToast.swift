import NotchPanelCore
import SwiftUI

/// 待办到期提醒浮窗：出现在刘海下方 6pt 处，绝不阻挡点击刘海展开工作台
public struct TodoReminderToastView: View {
    public let event: TodoReminderEvent
    public let onComplete: () -> Void
    public let onSnooze: () -> Void
    public let onDismiss: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        event: TodoReminderEvent,
        onComplete: @escaping () -> Void,
        onSnooze: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.event = event
        self.onComplete = onComplete
        self.onSnooze = onSnooze
        self.onDismiss = onDismiss
    }

    public var body: some View {
        HStack(spacing: NotchSpace.sm) {
            Capsule(style: .continuous)
                .fill(NotchTheme.priorityColor(event.item.priority.rawValue))
                .frame(width: 2.5, height: 32)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: NotchSpace.xxs) {
                    Text("待办到期")
                        .font(NotchType.captionSemibold)
                        .foregroundStyle(NotchPalette.warning)
                    Text("·")
                        .font(NotchType.caption)
                        .foregroundStyle(NotchPalette.textTertiary)
                    Text(event.categoryName)
                        .font(NotchType.caption)
                        .foregroundStyle(NotchPalette.textSecondary)
                }

                Text(event.item.text)
                    .font(NotchType.bodyMedium)
                    .foregroundStyle(NotchPalette.textPrimary)
                    .lineLimit(2)
            }

            Spacer(minLength: NotchSpace.xs)

            HStack(spacing: NotchSpace.xxs) {
                Button("完成") { onComplete() }
                    .buttonStyle(NotchButtonStyle(role: .primary, compact: true))

                Button("+10分") { onSnooze() }
                    .buttonStyle(NotchButtonStyle(role: .secondary, compact: true))

                NotchIconButton(systemName: "xmark", size: 24, helpText: "关闭", action: onDismiss)
            }
        }
        .padding(.horizontal, NotchSpace.sm)
        .padding(.vertical, 10)
        .frame(width: 376)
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

/// 兼容存量调用的统一按钮样式代理：内部完全遵循 NotchButtonStyle 墨岩规范（28pt 高、8pt 圆角、Signal Blue 主动作）。
public struct NotchPillButtonStyle: ButtonStyle {
    public let prominent: Bool

    public init(prominent: Bool = false) {
        self.prominent = prominent
    }

    public func makeBody(configuration: Configuration) -> some View {
        NotchButtonStyle(role: prominent ? .primary : .secondary).makeBody(configuration: configuration)
    }
}
