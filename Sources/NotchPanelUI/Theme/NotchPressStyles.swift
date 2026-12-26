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
    @FocusState private var hasFocus: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .focused($hasFocus)
            .focusEffectDisabled()
            .overlay {
                if hasFocus && isEnabled {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(NotchPalette.focusRing, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    func notchFocusRing(radius: CGFloat = NotchRadius.s) -> some View {
        modifier(ControlFocusRing(radius: radius))
    }
}

/// 旧页面立即释放焦点和事件监听。新页面从可读的亮度淡入，避免连按时叠放多份内容。
private struct PageBrightness: ViewModifier {
    let opacity: Double

    func body(content: Content) -> some View {
        content.opacity(opacity)
    }
}

private struct PageChange<ID: Hashable>: ViewModifier {
    let id: ID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        ZStack {
            content
                .id(id)
                .transition(.asymmetric(
                    insertion: .modifier(active: PageBrightness(opacity: 0.72), identity: PageBrightness(opacity: 1)),
                    removal: .identity
                ))
        }
        .animation(reduceMotion ? nil : NotchMotion.fast, value: id)
    }
}

extension View {
    func notchPageChange<ID: Hashable>(id: ID) -> some View {
        modifier(PageChange(id: id))
    }
}
