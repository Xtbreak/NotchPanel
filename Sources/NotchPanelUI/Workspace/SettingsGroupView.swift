import SwiftUI

/// 设置页主标题（Title 15pt Semibold）
struct SettingsPageHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(NotchType.title)
            .foregroundStyle(NotchPalette.textPrimary)
            .padding(.bottom, NotchSpace.xxs)
    }
}

/// macOS 系统设置风格分组容器：卡外 Caption 分组标题 + 卡内无阴影 surface1 列表组。
struct SettingsGroupCard<Content: View>: View {
    let title: String
    let isDisabled: Bool
    @ViewBuilder let content: () -> Content

    init(_ title: String, isDisabled: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.isDisabled = isDisabled
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(NotchType.captionMedium)
                .tracking(0.4)
                .foregroundStyle(NotchPalette.textTertiary)
                .padding(.leading, NotchSpace.xxs)

            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(.horizontal, NotchSpace.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .obsidianCard(cornerRadius: NotchRadius.m)
            .disabled(isDisabled)
            .opacity(isDisabled ? 0.45 : 1.0)
        }
    }
}

/// 分组内标准分隔线（0.5pt）
struct SettingsRowDivider: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Rectangle()
            .fill(NotchPalette.separatorColor(for: contrast))
            .frame(height: 0.5)
    }
}

/// 标准设置行（统一 44pt 视觉行高，零位移）
struct SettingsFormRow<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let hint: String?
    @ViewBuilder let trailing: () -> Trailing

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovering = false

    init(
        title: String,
        subtitle: String? = nil,
        hint: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.hint = hint
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: NotchSpace.xs) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(NotchType.bodyMedium)
                        .foregroundStyle(NotchPalette.textPrimary)

                    if hint != nil {
                        Image(systemName: "info.circle")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(isHovering ? NotchPalette.textSecondary : NotchPalette.textTertiary)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(NotchType.caption)
                        .foregroundStyle(NotchPalette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            if let hint, isHovering {
                SettingsHoverHintBubble(text: hint)
            }

            Spacer(minLength: NotchSpace.xs)

            trailing()
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .onHover { hovering in
            guard hint != nil else { return }
            withAnimation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion)) {
                isHovering = hovering
            }
        }
    }
}

/// 非激活面板可用的原位悬停说明浮泡（零布局挤压）
struct SettingsHoverHintBubble: View {
    let text: String

    var body: some View {
        Text(text)
            .font(NotchType.caption)
            .foregroundStyle(NotchPalette.textPrimary)
            .lineLimit(1)
            .padding(.horizontal, NotchSpace.xs)
            .padding(.vertical, NotchSpace.xxs)
            .notchFloatingSurface(cornerRadius: NotchRadius.s, useMaterial: false)
            .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .leading)))
            .allowsHitTesting(false)
    }
}
