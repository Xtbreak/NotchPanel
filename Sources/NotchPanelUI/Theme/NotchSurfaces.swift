import SwiftUI

extension NotchPalette {
    static let ink = rgb(0x082127)
    static let porcelain = rgb(0xB0EBE9)
    static let selectionEdge = rgb(0x8BDBDE)
    static let switchOn = rgb(0x229190)
    static let switchOff = rgb(0x536476)
    static let buttonBlue = accent
    static let buttonHover = rgb(0x8AE7E2)
    static let buttonPressed = rgb(0x51BFBD)
    static let cardTop = rgb(0x212B39)
    static let raised = rgb(0x2C394A)
    static let rowSelection = rgb(0x193F46)

    static var selectionFill: LinearGradient {
        LinearGradient(colors: [porcelain, selectionEdge], startPoint: .top, endPoint: .bottom)
    }

    static var cardFill: LinearGradient {
        LinearGradient(colors: [cardTop, surface1], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Mask SF Symbols with a solid ink color so multicolor variants keep contrast on light controls.
struct NotchSymbol: View {
    let name: String
    let color: Color

    var body: some View {
        let glyph = Image(systemName: name).renderingMode(.template).symbolRenderingMode(.monochrome)
        glyph.hidden().overlay { color.mask { glyph } }
            .accessibilityHidden(true)
    }
}

/// A single aligned symbol well. The enclosing control owns its label and action.
struct NotchMedallion: View {
    let symbol: String
    var isSelected: Bool = false
    var tint: Color = NotchPalette.accent
    var size: CGFloat = 24
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        NotchSymbol(name: symbol, color: isSelected ? NotchPalette.ink : tint)
            .font(.system(size: (size * 0.46).rounded(), weight: .semibold))
            .frame(width: size, height: size)
            .background {
                Circle().fill(isSelected ? NotchPalette.selectionFill : LinearGradient(
                    colors: [NotchPalette.raised, NotchPalette.surface3],
                    startPoint: .top, endPoint: .bottom
                ))
            }
            .overlay {
                Circle().strokeBorder(NotchTheme.cardSpecularStroke(highlighted: true, contrast: contrast), lineWidth: 1)
            }
            .accessibilityHidden(true)
    }
}

private struct SidebarSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque

    func body(content: Content) -> some View {
        content.background {
            LinearGradient(
                colors: [NotchPalette.cardTop, NotchPalette.surface1],
                startPoint: .topLeading, endPoint: .bottom
            )
            .opacity(opaque ? 1 : 0.89)
        }
    }
}

private struct SelectionRow: ViewModifier {
    let selected: Bool
    let hovered: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .circular)
        content
            .background {
                shape.fill(NotchPalette.rowSelection)
                    .opacity(selected ? 1 : 0)
                    .animation(reduceMotion ? nil : NotchMotion.fast, value: selected)
                shape.fill(NotchPalette.highlight.opacity(hovered ? (selected ? 0.045 : 0.09) : 0))
                    .animation(reduceMotion ? nil : NotchMotion.fast, value: hovered)
            }
            .overlay {
                shape.strokeBorder(
                    selected ? NotchPalette.accent.opacity(contrast == .increased ? 1 : 0.50)
                        : NotchPalette.borderColor(for: contrast),
                    lineWidth: 1
                )
                .opacity(selected || hovered ? 1 : 0)
                .animation(reduceMotion ? nil : NotchMotion.fast, value: hovered)
                .animation(reduceMotion ? nil : NotchMotion.fast, value: selected)
                .allowsHitTesting(false)
            }
            .contentShape(shape)
    }
}

extension View {
    func notchSelectionRow(selected: Bool, hovered: Bool) -> some View {
        modifier(SelectionRow(selected: selected, hovered: hovered))
    }

    func notchSidebarSurface() -> some View {
        modifier(SidebarSurface())
    }
}
