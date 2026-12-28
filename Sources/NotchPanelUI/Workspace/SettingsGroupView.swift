import SwiftUI

struct SettingsPageHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(NotchType.title)
            .foregroundStyle(NotchPalette.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SettingsGroupCard<Content: View>: View {
    let title: String
    let isDisabled: Bool
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(
        _ title: String,
        isDisabled: Bool = false,
        spacing: CGFloat = NotchSpace.xs,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.isDisabled = isDisabled
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            Text(title)
                .font(NotchType.calloutSemibold)
                .foregroundStyle(NotchPalette.textSecondary)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(.horizontal, NotchSpace.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .obsidianCard(cornerRadius: NotchRadius.l)
            .disabled(isDisabled)
            .accessibilityElement(children: .contain)
        }
    }
}

struct SettingsRowDivider: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Rectangle()
            .fill(NotchPalette.separatorColor(for: contrast))
            .frame(height: contrast == .increased ? 1 : 0.5)
            .accessibilityHidden(true)
    }
}

/// 说明与标题共用一列。悬停、切换开关和键盘聚焦都不会挤压右侧控件。
struct SettingsFormRow<Trailing: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: NotchSpace.sm) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(NotchType.bodyMedium)
                    .foregroundStyle(isEnabled ? NotchPalette.textPrimary : NotchPalette.textSecondary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(NotchType.calloutRegular)
                        .foregroundStyle(isEnabled ? NotchPalette.textSecondary : NotchPalette.textTertiary)
                        .lineSpacing(2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            trailing()
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.vertical, NotchSpace.xs)
        .frame(minHeight: 44)
        .accessibilityElement(children: .contain)
    }
}

struct SettingsSwitch: View {
    let title: String
    @Binding var isOn: Bool
    var showsStatus = false

    var body: some View {
        HStack(spacing: NotchSpace.xs) {
            if showsStatus {
                Text(isOn ? "已开启" : "已关闭")
                    .font(NotchType.callout)
                    .foregroundStyle(NotchPalette.textSecondary)
                    .accessibilityHidden(true)
            }
            Toggle(title, isOn: $isOn)
                .notchSwitchStyle()
                .accessibilityLabel(title)
                .accessibilityValue(isOn ? "已开启" : "已关闭")
        }
        .fixedSize()
    }
}

/// 快捷键与 API 输入共用内凹表面，聚焦描边向内绘制，避免覆盖相邻按钮。
struct SettingsInsetControl: ViewModifier {
    var focused = false
    var hovered = false
    var disabled = false
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = Capsule(style: .circular)
        let border = disabled ? NotchPalette.separatorColor(for: contrast)
            : (focused ? NotchPalette.focusColor(for: contrast) : NotchPalette.borderColor(for: contrast, strong: hovered))
        content
            .frame(height: NotchTheme.controlHeight)
            .background(
                LinearGradient(
                    colors: [NotchPalette.inset, NotchPalette.canvas],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: shape
            )
            .overlay {
                shape.strokeBorder(border, lineWidth: focused || contrast == .increased ? 1.5 : 0.75)
                    .allowsHitTesting(false)
            }
            .contentShape(shape)
    }
}
