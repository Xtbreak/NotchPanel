import NotchPanelCore
import SwiftUI

/// 待办到期提醒浮窗：出现在刘海下方 6pt 处，绝不阻挡点击刘海展开工作台
public struct TodoReminderToastView: View {
    public let event: TodoReminderEvent
    public let onComplete: () -> Void
    public let onSnooze: () -> Void
    public let onDismiss: () -> Void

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
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(NotchTheme.priorityColor(event.item.priority.rawValue))
                .frame(width: 3, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("待办到期")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(NotchTheme.warningAmber)
                    Text(event.categoryName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(NotchTheme.textTertiary)
                }

                Text(event.item.text)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(NotchTheme.textPrimary)
                    .lineLimit(2)
            }

            Spacer(minLength: 6)

            HStack(spacing: 6) {
                Button("完成") { onComplete() }
                    .buttonStyle(NotchPillButtonStyle(prominent: true))

                Button("+10分") { onSnooze() }
                    .buttonStyle(NotchPillButtonStyle(prominent: false))

                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(NotchTheme.textSecondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 360)
        .background {
            ZStack {
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                Color.black.opacity(0.52)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(NotchTheme.warningAmber.opacity(0.35), lineWidth: 1)
        }
    }
}

public struct NotchPillButtonStyle: ButtonStyle {
    public let prominent: Bool

    public init(prominent: Bool = false) {
        self.prominent = prominent
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(prominent ? Color.black : NotchTheme.textPrimary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                prominent
                    ? NotchTheme.contextNormal.opacity(configuration.isPressed ? 0.75 : 1.0)
                    : Color.white.opacity(configuration.isPressed ? 0.18 : 0.11),
                in: Capsule()
            )
    }
}
