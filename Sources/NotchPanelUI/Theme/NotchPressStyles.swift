import SwiftUI

struct NotchPressStyle: ButtonStyle {
    let scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = isEnabled && configuration.isPressed
        configuration.label
            .animation(reduceMotion ? nil : NotchMotion.press) { label in
                label
                    .scaleEffect(pressed && !reduceMotion ? scale : 1)
                    .opacity(pressed && (reduceMotion || scale == 1) ? 0.80 : 1)
            }
    }
}

extension Notification.Name {
    static let notchClosePopovers = Notification.Name("NotchPanel.closePopovers")
}

private struct ControlFocusRing: ViewModifier {
    let radius: CGFloat
    let outset: CGFloat
    @FocusState private var hasFocus: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .focused($hasFocus)
            .focusEffectDisabled()
            .modifier(NotchFocusRingModifier(isFocused: hasFocus && isEnabled, cornerRadius: radius, outset: outset))
    }
}

extension View {
    func notchFocusRing(radius: CGFloat = NotchRadius.s, outset: CGFloat = 0) -> some View {
        modifier(ControlFocusRing(radius: radius, outset: outset))
    }

    /// 弹层出现后 AppKit 仍可能保留原响应者。自定义方向键要显式服从禁用状态。
    func notchNavigationKeys(_ keys: Set<KeyEquivalent>, enabled: Bool,
                             action: @escaping (KeyEquivalent) -> KeyPress.Result) -> some View {
        onKeyPress(keys: keys) { press in
            guard enabled, press.modifiers.intersection([.command, .control, .option, .shift]).isEmpty
            else { return .ignored }
            return action(press.key)
        }
    }
}

extension NotchMotion {
    static let layerChange = Animation.timingCurve(0.20, 0.68, 0.28, 1, duration: 0.17)

    static func arrival(reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        return .asymmetric(insertion: .opacity.combined(with: .offset(y: 5)), removal: .opacity)
    }
}

/// 新旧页面在同一位置直接交接。动效只施加在常驻外层，避免快速换页时
/// SwiftUI 反播尚未结束的插入过渡，令两个页面同时可见、同时接收事件。
private struct PageChange<ID: Hashable & Sendable>: ViewModifier {
    let id: ID
    let index: Int
    let axis: Axis
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @ViewState private var direction: CGFloat = 1

    func body(content: Content) -> some View {
        let delta = reduceMotion ? 0 : direction
        let dx = axis == .horizontal ? (layoutDirection == .rightToLeft ? -7 : 7) * delta : 0
        let dy = axis == .vertical ? 5 * delta : 0
        let dim: CGFloat = reduceMotion ? 0 : 0.16
        return content
            .id(id)
            .transition(.identity)
            .transaction(value: id) { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
            .onChange(of: index) { prior, next in direction = next > prior ? 1 : -1 }
            .keyframeAnimator(initialValue: CGFloat.zero, trigger: reduceMotion ? nil : id) { page, amount in
                page.offset(x: dx * amount, y: dy * amount)
                    .opacity(1 - dim * amount)
            } keyframes: { _ in
                MoveKeyframe(1)
                CubicKeyframe(0, duration: 0.16, startVelocity: -14, endVelocity: 0)
            }
    }
}

extension View {
    func notchPageChange<ID: Hashable & Sendable>(id: ID, index: Int?, axis: Axis = .horizontal) -> some View {
        modifier(PageChange(id: id, index: index ?? 0, axis: axis))
    }
}

struct NotchLinkStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @ViewState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NotchType.captionMedium)
            .foregroundStyle(enabled ? NotchPalette.accent : NotchPalette.textDisabled)
            .underline(enabled && (hovered || configuration.isPressed))
            .onHover { hovered = $0 }
    }
}
