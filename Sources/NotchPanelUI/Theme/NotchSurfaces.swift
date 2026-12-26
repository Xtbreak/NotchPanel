import SwiftUI

extension NotchPalette {
    static let ink = Color(red: 0.048, green: 0.075, blue: 0.108)
    static let porcelain = Color(red: 0.949, green: 0.961, blue: 0.98)
    static let buttonBlue = Color(red: 0.474, green: 0.741, blue: 1.0)
    static let buttonHover = Color(red: 0.624, green: 0.819, blue: 1.0)
    static let buttonPressed = Color(red: 0.342, green: 0.656, blue: 0.953)
    static let cardTop = Color(red: 0.132, green: 0.137, blue: 0.153)
    static let raised = Color(red: 0.172, green: 0.18, blue: 0.201)
    static let rowSelection = Color(red: 0.145, green: 0.206, blue: 0.271)

    static var selectionFill: LinearGradient {
        LinearGradient(colors: [.white, porcelain], startPoint: .top, endPoint: .bottom)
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
                shape.fill(Color.white.opacity(hovered ? (selected ? 0.04 : 0.075) : 0))
                    .animation(reduceMotion ? nil : NotchMotion.fast, value: hovered)
            }
            .overlay {
                shape.strokeBorder(
                    selected ? NotchPalette.accent.opacity(contrast == .increased ? 0.95 : 0.42)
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
