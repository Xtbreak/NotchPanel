import SwiftUI

public struct NotchSegmentedOption<Value: Hashable>: Identifiable {
    public var id: Value { value }
    public let value: Value
    public let title: String
    public let symbolName: String?
    let help: String?

    public init(value: Value, title: String, symbolName: String? = nil, help: String? = nil) {
        self.value = value
        self.title = title
        self.symbolName = symbolName
        self.help = help
    }
}

/// 选区使用实际按钮的锚点，支持不等宽项、图标模式和切换屏幕后的重新布局。
private struct SegmentBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() { value = next }
    }
}

public struct NotchSegmentedControl<Value: Hashable>: View {
    public let options: [NotchSegmentedOption<Value>]
    @Binding public var selection: Value
    public let equalWidth: Bool
    public let height: CGFloat
    let iconsOnly: Bool

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @ViewState private var hoveredValue: Value?
    @FocusState private var focusedValue: Value?
    @FocusState private var trackFocused: Bool
    @Environment(\.layoutDirection) private var direction

    public init(
        options: [NotchSegmentedOption<Value>],
        selection: Binding<Value>,
        equalWidth: Bool = false,
        height: CGFloat = NotchTheme.controlHeight,
        iconsOnly: Bool = false
    ) {
        self.options = options
        self._selection = selection
        self.equalWidth = equalWidth
        self.height = height
        self.iconsOnly = iconsOnly
    }

    public var body: some View {
        let track = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        let hasFocus = isEnabled && focusTarget != nil
        HStack(spacing: 2) {
            ForEach(options) { option in
                let selected = selection == option.value
                let hovered = isEnabled && hoveredValue == option.value
                Button {
                    if !selected { selection = option.value }
                } label: {
                    label(option, highlighted: false)
                        .background(hovered ? NotchPalette.hoverOverlay : Color.clear, in: track)
                        .contentShape(track)
                        .animation(reduceMotion ? nil : NotchMotion.fast, value: hovered)
                }
                .buttonStyle(NotchPressStyle(scale: 1))
                .focused($focusedValue, equals: option.value)
                .focusEffectDisabled()
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .notchHelp(option.help ?? option.title)
                .onHover { inside in
                    hoveredValue = inside ? option.value : (hoveredValue == option.value ? nil : hoveredValue)
                }
                .anchorPreference(key: SegmentBounds.self, value: .bounds) { selected ? $0 : nil }
            }
        }
        .overlayPreferenceValue(SegmentBounds.self) { anchor in
            if let anchor {
                GeometryReader { proxy in
                    selectedLabels(in: proxy[anchor])
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.identity)
            }
        }
        .focusable(isEnabled && !options.isEmpty)
        .focused($trackFocused)
        .focusEffectDisabled()
        .notchNavigationKeys([.leftArrow, .rightArrow, .space, .return], enabled: isEnabled) { key in
            guard let target = focusTarget,
                  let current = options.firstIndex(where: { $0.value == target }) else { return .ignored }
            let offset: Int
            switch key {
            case .leftArrow: offset = direction == .rightToLeft ? 1 : -1
            case .rightArrow: offset = direction == .rightToLeft ? -1 : 1
            default: offset = 0
            }
            guard options.indices.contains(current + offset) else { return .handled }
            let next = options[current + offset].value
            if focusedValue != nil { focusedValue = next }
            if next != selection { selection = next }
            return .handled
        }
        .padding(2)
        .frame(height: height)
        .background(isEnabled ? NotchPalette.surface1 : NotchPalette.inset, in: track)
        .overlay {
            track.strokeBorder(hasFocus ? NotchPalette.focusColor(for: contrast) : NotchPalette.borderColor(for: contrast),
                               lineWidth: hasFocus ? (contrast == .increased ? 1.5 : 1) : contrast == .increased ? 1 : 0.75)
                .allowsHitTesting(false)
        }
    }

    private var focusTarget: Value? {
        if let focusedValue { return focusedValue }
        guard trackFocused else { return nil }
        return options.first { $0.value == selection }?.value ?? options.first?.value
    }

    /// 深灰滑块和浅色选中文字共用同一个动态遮罩，切换过程中始终同步。
    private func selectedLabels(in bounds: CGRect) -> some View {
        let labels = HStack(spacing: 2) {
            ForEach(options) { option in
                label(option, highlighted: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if isEnabled {
                NotchPalette.selectionFill
            } else {
                NotchPalette.surface3
            }
        }

        return SlidingSelection(
            labels: labels,
            bounds: bounds,
            value: selection,
            animate: !reduceMotion && isEnabled
        )
    }

    private func label(_ option: NotchSegmentedOption<Value>, highlighted: Bool) -> some View {
        let hovered = hoveredValue == option.value
        let foreground = !isEnabled ? NotchPalette.textDisabled : highlighted ? NotchPalette.textPrimary
            : (hovered ? NotchPalette.textPrimary : NotchPalette.textSecondary)
        return HStack(spacing: NotchSpace.xxs) {
            if let symbol = option.symbolName {
                Image(systemName: symbol)
                    .renderingMode(.template)
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 11.5, weight: highlighted ? .semibold : .medium))
                    .accessibilityHidden(true)
            }
            if !iconsOnly || option.symbolName == nil {
                Text(option.title)
                    .font(highlighted ? NotchType.calloutSemibold : NotchType.callout)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, equalWidth ? 2 : 10)
        .frame(maxWidth: equalWidth ? .infinity : nil, maxHeight: .infinity)
        .overlay {
            if isEnabled && !highlighted && focusTarget == option.value && selection != option.value {
                RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                    .strokeBorder(NotchPalette.focusColor(for: contrast), lineWidth: 1)
            }
        }
    }
}

/// 只给前景的剪裁层做插值，避免滑块的每一帧都让整页 SwiftUI 参与布局。
/// 交互、焦点、辅助功能继续由原按钮负责。
private struct SlidingSelection<Labels: View, Value: Hashable>: NSViewRepresentable {
    let labels: Labels
    let bounds: CGRect
    let value: Value
    let animate: Bool

    final class Foreground: NSHostingView<Labels> {
        var selected: Value?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Foreground {
        let host = Foreground(rootView: labels)
        host.sizingOptions = []
        host.wantsLayer = true
        host.setAccessibilityHidden(true)
        let mask = CALayer()
        mask.backgroundColor = NSColor.black.cgColor
        host.layer?.mask = mask
        return host
    }

    func updateNSView(_ host: Foreground, context: Context) {
        host.rootView = labels
        guard let mask = host.layer?.mask else { return }
        let changing = host.selected != nil && host.selected != value
        host.selected = value
        if !animate { mask.removeAllAnimations() }
        guard mask.frame != bounds else { return }

        // 反向连按从当前呈现位置接续。首次布局、窗口尺寸变化直接对齐到新按钮。
        let old = mask.presentation()?.frame ?? mask.frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.removeAllAnimations()
        mask.frame = bounds
        mask.cornerRadius = NotchRadius.s - 2
        if animate && changing && host.window != nil && !old.isEmpty {
            let movement = CABasicAnimation(keyPath: "position.x")
            movement.fromValue = old.midX
            movement.toValue = bounds.midX
            let resize = CABasicAnimation(keyPath: "bounds.size.width")
            resize.fromValue = old.width
            resize.toValue = bounds.width
            let group = CAAnimationGroup()
            group.animations = [movement, resize]
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.24, 0.69, 0.22, 1)
            group.duration = 0.19
            mask.add(group, forKey: "selection")
        }
        CATransaction.commit()
    }
}
