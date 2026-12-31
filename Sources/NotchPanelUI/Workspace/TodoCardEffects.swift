import SwiftUI

/// 只为待办四格增加明暗层次，不改变共享卡片的样式或尺寸。
struct TodoCardSurface: View {
    let hovered: Bool
    let targeted: Bool

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let face = LinearGradient(
        stops: [
            .init(color: NotchPalette.rgb(0x202227), location: 0),
            .init(color: NotchPalette.rgb(0x191B1F), location: 0.48),
            .init(color: NotchPalette.rgb(0x131417), location: 1),
        ],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    private var edge: LinearGradient {
        if contrast == .increased || targeted {
            return NotchTheme.cardSpecularStroke(highlighted: hovered || targeted, contrast: contrast)
        }
        return LinearGradient(
            stops: [
                .init(color: Color.white.opacity(hovered ? 0.23 : 0.18), location: 0),
                .init(color: Color.white.opacity(hovered ? 0.13 : 0.09), location: 0.5),
                .init(color: Color.white.opacity(hovered ? 0.065 : 0.04), location: 1),
            ],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchTheme.cardCornerRadius, style: .continuous)
        ZStack {
            if targeted {
                shape.fill(NotchPalette.rowSelection)
            } else {
                shape.fill(Self.face)
                shape.fill(NotchPalette.hoverOverlay).opacity(hovered ? 1 : 0)
                shape.inset(by: 1).strokeBorder(
                    LinearGradient(colors: [.clear, .black.opacity(0.25)],
                                   startPoint: UnitPoint(x: 0.5, y: 0.94), endPoint: .bottom),
                    lineWidth: 1
                )
            }
            shape.strokeBorder(edge, lineWidth: 1)
        }
        .animation(reduceMotion ? nil : NotchMotion.fast, value: hovered)
        .animation(reduceMotion ? nil : NotchMotion.fast, value: targeted)
    }
}

/// 在列表视口中记录勾选位置。任务重排、滚动或复用行时，波纹留在原处。
struct TodoCheckRipple: View {
    struct Event: Identifiable {
        let id = UUID()
        let center: CGPoint
    }

    let event: Event
    let color: Color
    let finished: () -> Void
    @ViewState private var expanded = false

    var body: some View {
        Circle()
            .fill(color.opacity(expanded ? 0 : 0.32))
            .strokeBorder(color, lineWidth: 1.5)
            .frame(width: 26, height: 26)
            .scaleEffect(expanded ? 1 : 12.0 / 26.0)
            .opacity(expanded ? 0 : 1)
            .position(event.center)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(.easeOut(duration: 0.24), completionCriteria: .removed) {
                    expanded = true
                } completion: {
                    finished()
                }
            }
    }
}
