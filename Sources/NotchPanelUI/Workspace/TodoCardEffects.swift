import SwiftUI

struct TodoCardSurface: View {
    let hovered: Bool
    let targeted: Bool

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchTheme.cardCornerRadius, style: .continuous)
        ZStack {
            shape.fill(targeted ? NotchPalette.rowSelection : NotchPalette.readingCard)
            if hovered && !targeted { shape.fill(NotchPalette.hoverOverlay) }
            shape.strokeBorder(NotchPalette.borderColor(for: contrast, strong: true), lineWidth: 1)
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
