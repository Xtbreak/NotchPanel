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
                        .help(event.categoryName)
                        .font(NotchType.caption)
                        .foregroundStyle(NotchPalette.textSecondary)
                }

                Text(event.item.text)
                    .font(NotchType.bodyMedium)
                    .foregroundStyle(NotchPalette.textPrimary)
                    .lineLimit(2)
                    .help(event.item.text)
            }

            Spacer(minLength: 0)

            HStack(spacing: NotchSpace.xxs) {
                Button("完成") { onComplete() }
                    .buttonStyle(NotchButtonStyle(role: .primary, compact: true))

                Button("+10 分") { onSnooze() }
                    .buttonStyle(NotchButtonStyle(role: .secondary, compact: true))
                    .accessibilityLabel("10 分钟后再提醒")
                    .help("10 分钟后再提醒")

                NotchIconButton(systemName: "xmark", size: 24, helpText: "关闭", action: onDismiss)
            }
            .fixedSize()
        }
        .padding(.horizontal, NotchSpace.sm)
        .padding(.vertical, 10)
        .frame(width: 376)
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
