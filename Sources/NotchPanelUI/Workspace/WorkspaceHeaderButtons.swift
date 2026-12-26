import NotchPanelCore
import SwiftUI

enum HeaderTabLayout {
    case icons, titles, full

    init(wing: CGFloat) {
        // Both wings are measured from the physical notch, including its fixed 28pt strip.
        self = wing >= 280 ? .full : (wing >= 196 ? .titles : .icons)
    }
}

struct HeaderSegmentButton: View {
    let tab: WorkspaceTab
    let layout: HeaderTabLayout
    let isSelected: Bool
    let reduceMotion: Bool
    let action: () -> Void

    @ViewState private var isHovered = false

    var body: some View {
        let innerShape = Capsule(style: .circular)
        let fgColor = isSelected
            ? NotchPalette.ink
            : (isHovered ? NotchPalette.textPrimary.opacity(0.88) : NotchPalette.textSecondary)

        Button(action: action) {
            HStack(spacing: NotchSpace.xxs) {
                if layout != .titles {
                    NotchSymbol(name: tab.symbolName, color: fgColor)
                        .font(.system(size: 12, weight: .medium))
                }
                if layout != .icons {
                    Text(tab.title)
                        .font(isSelected ? NotchType.calloutSemibold : NotchType.callout)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(fgColor)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if isSelected {
                    innerShape
                        .fill(NotchPalette.selectionFill)
                        .overlay(innerShape.strokeBorder(Color.white.opacity(0.75), lineWidth: 1))
                } else if isHovered {
                    innerShape.fill(NotchPalette.hoverOverlay)
                }
            }
            .contentShape(innerShape)
            .animation(reduceMotion ? nil : NotchMotion.fast, value: isHovered)
            .notchPageChange(id: isSelected)
        }
        .buttonStyle(NotchPressStyle(scale: 1))
        .notchFocusRing(radius: 12)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(tab.title + "  ⌘" + String((WorkspaceTab.defaultLandingCandidates.firstIndex(of: tab) ?? 0) + 1))
        .onHover { isHovered = $0 }
    }
}

struct SettingsHeaderButton: View {
    let compact: Bool
    let isSelected: Bool
    let reduceMotion: Bool
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var isHovered = false

    var body: some View {
        let shape = Capsule(style: .circular)
        let fgColor = isSelected
            ? NotchPalette.ink
            : (isHovered ? NotchPalette.textPrimary : NotchPalette.textSecondary)

        Button(action: action) {
            HStack(spacing: 5) {
                NotchSymbol(name: WorkspaceTab.settings.symbolName, color: fgColor)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                if !compact {
                    Text(WorkspaceTab.settings.title)
                        .font(isSelected ? NotchType.calloutSemibold : NotchType.callout)
                }
            }
            .foregroundStyle(fgColor)
            .padding(.horizontal, 10)
            .frame(height: NotchTheme.controlHeight)
            .background(
                isSelected
                    ? NotchPalette.porcelain
                    : (isHovered ? NotchPalette.surface2 : NotchPalette.surface1),
                in: shape
            )
            .overlay(
                shape.strokeBorder(
                    isSelected
                        ? NotchPalette.accent.opacity(0.35)
                        : NotchPalette.borderColor(for: contrast, strong: isHovered),
                    lineWidth: 0.75
                )
            )
            .contentShape(shape)
            .animation(reduceMotion ? nil : NotchMotion.fast, value: isHovered)
            .notchPageChange(id: isSelected)
        }
        .buttonStyle(NotchPressStyle(scale: 1))
        .notchFocusRing(radius: NotchRadius.pill)
        .accessibilityLabel("设置")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help("设置  ⌘,")
        .onHover { isHovered = $0 }
    }
}
