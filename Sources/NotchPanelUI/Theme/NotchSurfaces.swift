import SwiftUI

extension NotchPalette {
    static let ink = rgb(0x080D15)
    static let switchOn = accent
    static let switchOff = Color.white.opacity(0.14)
    static let buttonBlue = accent
    static let cardTop = surface1
    static let raised = surface2
    static let rowSelection = surface2

    static let selectionFill = surface2
    static let cardFill = surface1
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
    var tint: Color = NotchPalette.accent
    var size: CGFloat = 24
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        NotchSymbol(name: symbol, color: tint)
            .font(.system(size: (size * 0.46).rounded(), weight: .semibold))
            .frame(width: size, height: size)
            .background {
                Circle().fill(LinearGradient(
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

private struct SelectionRow: ViewModifier {
    let selected: Bool
    let hovered: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        content
            .background {
                shape.fill(NotchPalette.rowSelection)
                    .opacity(selected ? 1 : 0)
                    .animation(reduceMotion ? nil : NotchMotion.fast, value: selected)
                shape.fill(NotchPalette.highlight.opacity(hovered ? (selected ? 0.045 : 0.09) : 0))
                    .animation(reduceMotion ? nil : NotchMotion.fast, value: hovered)
            }
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(NotchPalette.accent)
                        .frame(width: 2, height: 22)
                        .padding(.leading, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(shape)
    }
}

extension View {
    func notchSelectionRow(selected: Bool, hovered: Bool) -> some View {
        modifier(SelectionRow(selected: selected, hovered: hovered))
    }

    func notchSidebarSurface() -> some View {
        background(Color.clear)
    }
}
