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
                NotchTheme.popoverGraphite.opacity(0.95)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(NotchTheme.warningAmber.opacity(0.28), lineWidth: 0.75)
        }
    }
}

public struct NotchPillButtonStyle: ButtonStyle {
    public let prominent: Bool
    @ViewState private var isHovered = false

    public init(prominent: Bool = false) {
        self.prominent = prominent
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(prominent ? Color.black.opacity(0.90) : NotchTheme.textPrimary.opacity(0.90))
            .padding(.horizontal, 11)
            .frame(height: NotchTheme.controlHeight)
            .background(
                prominent
                    ? NotchTheme.textPrimary.opacity(configuration.isPressed ? 0.78 : (isHovered ? 0.98 : 0.92))
                    : (configuration.isPressed
                        ? NotchTheme.surfaceSelected
                        : (isHovered ? NotchTheme.surfaceHover : NotchTheme.surfaceGraphite)),
                in: RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
            )
            .overlay {
                if !prominent {
                    RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                        .strokeBorder(
                            NotchTheme.cardSpecularStroke(highlighted: configuration.isPressed || isHovered),
                            lineWidth: 0.7
                        )
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.11), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
    }
}
