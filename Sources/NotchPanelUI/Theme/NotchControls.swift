import SwiftUI

/// 按钮语义层级：
/// - primary：蓝色实底与深色文字，突出主动作
/// - secondary：surface1 底 + hairline 边，常规动作
/// - ghost：透明底，悬停浮现 hoverOverlay
/// - danger：危险红 14% 填充 + 红字
public enum NotchButtonRole {
    case primary
    case secondary
    case ghost
    case danger
}

/// 墨岩设计体系统一按钮样式：固定 28pt 高度、胶囊轮廓，完整覆盖默认/悬停/按下/禁用/加载态。
public struct NotchButtonStyle: ButtonStyle {
    public let role: NotchButtonRole
    public let isLoading: Bool
    public let compact: Bool

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovered = false

    public init(role: NotchButtonRole = .secondary, isLoading: Bool = false, compact: Bool = false) {
        self.role = role
        self.isLoading = isLoading
        self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
        let active = isEnabled && !isLoading
        let pressed = configuration.isPressed && active
        let hovered = isHovered && active
        let shape = Capsule(style: .circular)

        HStack(spacing: NotchSpace.xxs) {
            if isLoading {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.68)
                    .frame(width: 14, height: 14)
            }
            configuration.label
        }
        .font(role == .primary ? NotchType.calloutSemibold : NotchType.callout)
        .foregroundStyle(foregroundColor(active: active))
        .padding(.horizontal, compact ? NotchSpace.xs : NotchSpace.sm)
        .frame(height: NotchTheme.controlHeight)
        .background {
            shape.fill(active ? backgroundColor(hovered: hovered, pressed: pressed) : NotchPalette.surface1)
                .animation(reduceMotion ? nil : NotchMotion.fast, value: hovered)
        }
        .overlay {
            if let stroke = active ? borderColor(hovered: hovered, pressed: pressed) : NotchPalette.borderHairline {
                shape.strokeBorder(stroke, lineWidth: contrast == .increased ? 1.0 : 0.75)
                    .animation(reduceMotion ? nil : NotchMotion.fast, value: hovered)
            }
        }
        .contentShape(shape)
        .animation(reduceMotion ? nil : NotchMotion.press) { label in
            label.scaleEffect(pressed && !reduceMotion ? NotchMotion.buttonPressScale : 1.0)
        }
        .onHover { isHovered = $0 }
    }

    private func foregroundColor(active: Bool) -> Color {
        guard active else { return NotchPalette.textDisabled }
        switch role {
        case .primary: return NotchPalette.ink
        case .secondary, .ghost: return NotchPalette.textPrimary
        case .danger: return NotchPalette.destructiveText
        }
    }

    private func backgroundColor(hovered: Bool, pressed: Bool) -> Color {
        switch role {
        case .primary:
            if pressed { return NotchPalette.buttonPressed }
            if hovered { return NotchPalette.buttonHover }
            return NotchPalette.buttonBlue
        case .secondary:
            if pressed { return NotchPalette.surface2 }
            if hovered { return NotchPalette.raised }
            return NotchPalette.surface3
        case .ghost:
            if pressed { return NotchPalette.pressedOverlay }
            if hovered { return NotchPalette.hoverOverlay }
            return Color.clear
        case .danger:
            if pressed { return NotchPalette.danger.opacity(0.24) }
            if hovered { return NotchPalette.danger.opacity(0.18) }
            return NotchPalette.danger.opacity(0.12)
        }
    }

    private func borderColor(hovered: Bool, pressed: Bool) -> Color? {
        switch role {
        case .primary:
            return Color.white.opacity(pressed || hovered ? 0.45 : 0.28)
        case .secondary:
            return NotchPalette.borderColor(for: contrast, strong: hovered || pressed)
        case .ghost:
            return nil
        case .danger:
            return NotchPalette.danger.opacity(pressed || hovered ? 0.46 : 0.28)
        }
    }
}

/// 统一 28×28 图标按钮：支持选中态、加载态、危险着色与悬停微亮。
public struct NotchIconButton: View {
    public let systemName: String
    public let isSelected: Bool
    public let isLoading: Bool
    public let tint: Color?
    public let size: CGFloat
    public let helpText: String?
    public let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovered = false

    public init(
        systemName: String,
        isSelected: Bool = false,
        isLoading: Bool = false,
        tint: Color? = nil,
        size: CGFloat = NotchTheme.controlHeight,
        helpText: String? = nil,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.isSelected = isSelected
        self.isLoading = isLoading
        self.tint = tint
        self.size = size
        self.helpText = helpText
        self.action = action
    }

    public var body: some View {
        let shape = Circle()
        let active = isEnabled && !isLoading
        let fg: Color = {
            if !active { return NotchPalette.textDisabled }
            if isSelected { return NotchPalette.accent }
            if let tint { return tint }
            return isHovered ? NotchPalette.textPrimary : NotchPalette.textSecondary
        }()

        Button(action: action) {
            Group {
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.65)
                } else {
                    Image(systemName: systemName)
                        .font(.system(size: size >= 28 ? 12 : 11, weight: .medium))
                        .foregroundStyle(fg)
                }
            }
            .frame(width: size, height: size)
            .background(
                isSelected
                    ? NotchPalette.selectedTint
                    : (isHovered && active ? NotchPalette.hoverOverlay : Color.clear),
                in: shape
            )
            .overlay {
                if isSelected {
                    shape.strokeBorder(NotchPalette.accent.opacity(0.32), lineWidth: 0.75)
                } else if isHovered && active && contrast == .increased {
                    shape.strokeBorder(NotchPalette.borderContrast, lineWidth: 0.75)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(NotchPressStyle(scale: NotchMotion.iconPressScale))
        .disabled(!active)
        .notchFocusRing(radius: size / 2)
        .accessibilityLabel(helpText ?? systemName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isHovered)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isSelected)
        .onHover { isHovered = $0 }
        .help(helpText ?? "")
    }
}

/// 分段控件支持可选图标与等宽模式，选中项的底色和文字同步切换。
public struct NotchSegmentedOption<Value: Hashable>: Identifiable {
    public var id: Value { value }
    public let value: Value
    public let title: String
    public let symbolName: String?

    public init(value: Value, title: String, symbolName: String? = nil) {
        self.value = value
        self.title = title
        self.symbolName = symbolName
    }
}

public struct NotchSegmentedControl<Value: Hashable>: View {
    public let options: [NotchSegmentedOption<Value>]
    @Binding public var selection: Value
    public let equalWidth: Bool
    public let height: CGFloat

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hoveredValue: Value?

    public init(
        options: [NotchSegmentedOption<Value>],
        selection: Binding<Value>,
        equalWidth: Bool = false,
        height: CGFloat = NotchTheme.controlHeight
    ) {
        self.options = options
        self._selection = selection
        self.equalWidth = equalWidth
        self.height = height
    }

    public var body: some View {
        let outerShape = Capsule(style: .circular)
        let innerShape = Capsule(style: .circular)

        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = selection == option.value
                let isHovered = hoveredValue == option.value

                Button {
                    if !isSelected { selection = option.value }
                } label: {
                    HStack(spacing: NotchSpace.xxs) {
                        if let symbol = option.symbolName {
                            NotchSymbol(name: symbol, color: isSelected ? NotchPalette.ink : NotchPalette.textSecondary)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        }
                        Text(option.title)
                            .font(isSelected ? NotchType.calloutSemibold : NotchType.callout)
                            .lineLimit(1)
                    }
                    .foregroundStyle(
                        isSelected
                            ? NotchPalette.ink
                            : (isHovered ? NotchPalette.textPrimary : NotchPalette.textSecondary)
                    )
                    .padding(.horizontal, equalWidth ? NotchSpace.xxs : 10)
                    .frame(maxWidth: equalWidth ? .infinity : nil, maxHeight: .infinity)
                    .background {
                        if isSelected {
                            innerShape
                                .fill(NotchPalette.selectionFill)
                                .overlay(
                                    innerShape.strokeBorder(
                                        NotchPalette.borderColor(for: contrast, strong: false),
                                        lineWidth: 0.75
                                    )
                                )
                        } else if isHovered {
                            innerShape.fill(NotchPalette.hoverOverlay)
                        }
                    }
                    .contentShape(innerShape)
                    .animation(reduceMotion ? nil : NotchMotion.fast, value: isHovered)
                    .notchPageChange(id: isSelected)
                }
                .buttonStyle(NotchPressStyle(scale: 1))
                .notchFocusRing(radius: height / 2)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .onHover { inside in
                    hoveredValue = inside ? option.value : (hoveredValue == option.value ? nil : hoveredValue)
                }
            }
        }
        .padding(2)
        .frame(height: height)
        .background(NotchPalette.surface1, in: outerShape)
        .overlay(
            outerShape.strokeBorder(NotchPalette.borderColor(for: contrast, strong: false), lineWidth: 0.75)
        )
    }
}

/// 统一状态指示器：色点 + 文字，透明无胶囊底色，避免与可点击按钮混淆。
public struct NotchStatusBadge: View {
    public let label: String
    public let color: Color
    public let textColor: Color?

    public init(label: String, color: Color, textColor: Color? = nil) {
        self.label = label
        self.color = color
        self.textColor = textColor
    }

    public var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(NotchType.captionMedium)
                .monospacedDigit()
                .foregroundStyle(textColor ?? color)
                .lineLimit(1)
        }
    }
}

/// 统一空状态视图：20pt 线性图标 + 一行 Body 说明 + 可选动作按钮。
public struct NotchEmptyStateView: View {
    public let symbolName: String
    public let message: String
    public let actionTitle: String?
    public let action: (() -> Void)?

    public init(
        symbolName: String,
        message: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.symbolName = symbolName
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: NotchSpace.sm) {
            NotchMedallion(symbol: symbolName, tint: NotchPalette.textSecondary, size: 36)

            Text(message)
                .font(NotchType.body)
                .foregroundStyle(NotchPalette.textSecondary)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(NotchButtonStyle(role: .secondary))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 墨岩风格动作浮层菜单项与按钮：替代系统浅色 Menu，保持全应用一致的深色浮层体验。
public struct NotchActionMenuItem: Identifiable {
    public let id = UUID()
    public let symbolName: String
    public let title: String
    public let isDestructive: Bool
    public let action: () -> Void

    public init(symbolName: String, title: String, isDestructive: Bool = false, action: @escaping () -> Void) {
        self.symbolName = symbolName
        self.title = title
        self.isDestructive = isDestructive
        self.action = action
    }
}

public struct NotchMoreMenuButton: View {
    @Binding public var isOpen: Bool
    public let items: [NotchActionMenuItem]
    public let menuWidth: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(isOpen: Binding<Bool>, items: [NotchActionMenuItem], menuWidth: CGFloat = 148) {
        self._isOpen = isOpen
        self.items = items
        self.menuWidth = menuWidth
    }

    public var body: some View {
        NotchIconButton(systemName: "ellipsis", isSelected: isOpen, helpText: "更多操作") {
            isOpen.toggle()
        }
        .overlay(alignment: .topTrailing) {
            ZStack {
                if isOpen {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(items) { item in
                            NotchActionMenuRow(item: item) {
                                isOpen = false
                                item.action()
                            }
                        }
                    }
                    .padding(NotchSpace.xxs)
                    .frame(width: menuWidth)
                    .notchFloatingSurface(cornerRadius: NotchRadius.m, useMaterial: false)
                    .offset(y: NotchTheme.controlHeight + NotchSpace.xxs)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)))
                    .zIndex(20)
                }
            }
            .animation(reduceMotion ? nil : NotchMotion.fast, value: isOpen)
            .allowsHitTesting(isOpen)
        }
    }
}

private struct NotchActionMenuRow: View {
    let item: NotchActionMenuItem
    let onTap: () -> Void
    @ViewState private var isHovered = false

    var body: some View {
        let color = item.isDestructive ? NotchPalette.danger : NotchPalette.textPrimary
        Button(action: onTap) {
            HStack(spacing: NotchSpace.xs) {
                Image(systemName: item.symbolName)
                    .font(.system(size: 11.5))
                    .foregroundStyle(item.isDestructive ? NotchPalette.danger : (isHovered ? NotchPalette.textPrimary : NotchPalette.textSecondary))
                    .frame(width: 14)
                Text(item.title)
                    .font(NotchType.callout)
                    .foregroundStyle(color)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, NotchSpace.xs)
            .frame(height: NotchTheme.controlHeight)
            .background(
                isHovered ? NotchPalette.hoverOverlay : Color.clear,
                in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
