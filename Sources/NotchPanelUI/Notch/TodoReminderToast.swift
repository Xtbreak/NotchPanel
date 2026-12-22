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
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(NotchTheme.priorityColor(event.item.priority.rawValue))
                .frame(width: 2.5, height: 32)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("待办到期")
                        .font(.system(size: 10.5, weight: .semibold))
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
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(NotchTheme.textTertiary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 364)
        .background {
            ZStack {
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                NotchTheme.obsidianBodyTint
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [NotchTheme.warningAmber.opacity(0.36), Color.white.opacity(0.06)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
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
            .foregroundStyle(prominent ? Color.black.opacity(0.88) : NotchTheme.textPrimary.opacity(0.86))
            .padding(.horizontal, 9.5)
            .padding(.vertical, 4.5)
            .background(
                prominent
                    ? NotchTheme.contextNormal.opacity(configuration.isPressed ? 0.72 : 0.92)
                    : Color.white.opacity(configuration.isPressed ? 0.14 : 0.075),
                in: Capsule()
            )
            .overlay {
                if !prominent {
                    Capsule()
                        .strokeBorder(NotchTheme.cardSpecularStroke(highlighted: configuration.isPressed), lineWidth: 0.5)
                }
            }
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
