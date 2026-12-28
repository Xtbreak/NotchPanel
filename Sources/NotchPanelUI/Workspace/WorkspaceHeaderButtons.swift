import NotchPanelCore
import SwiftUI

enum HeaderTabLayout {
    case menu, icons, titles, full

    init(wing: CGFloat) {
        // 四个图标各保留 24pt 点击宽度，放不下时使用原生菜单，避开刘海中区。
        switch wing {
        case 280...: self = .full
        case 196...: self = .titles
        case 116...: self = .icons
        default: self = .menu
        }
    }
}

private extension WorkspaceTab {
    var navigationSymbol: String { self == .recordings ? "mic.fill" : symbolName }
}

struct HeaderTabs: View {
    let selection: WorkspaceTab
    let layout: HeaderTabLayout
    let action: (WorkspaceTab) -> Void

    var body: some View {
        let options = WorkspaceTab.defaultLandingCandidates.enumerated().map { index, tab in
            NotchSegmentedOption(
                value: tab,
                title: tab.title,
                symbolName: layout == .titles ? nil : tab.navigationSymbol,
                help: tab.title + "  ⌘" + String(index + 1)
            )
        }
        if layout == .menu {
            Menu {
                ForEach(options) { option in
                    Button { action(option.value) } label: {
                        Label(option.title, systemImage: selection == option.value ? "checkmark" : option.value.navigationSymbol)
                    }
                }
            } label: {
                Image(systemName: selection == .settings ? "square.grid.2x2" : selection.navigationSymbol)
                    .font(.system(size: 12, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.visible)
            .fixedSize()
            .frame(width: 46, height: NotchTheme.controlHeight)
            .background(NotchPalette.surface2, in: Capsule(style: .circular))
            .accessibilityLabel("切换页面")
            .accessibilityValue(selection.title)
            .help("切换页面 · " + selection.title)
        } else {
            NotchSegmentedControl(
                options: options,
                selection: Binding(get: { selection }, set: { action($0) }),
                equalWidth: true,
                iconsOnly: layout == .icons
            )
        }
    }
}

struct SettingsHeaderButton: View {
    let compact: Bool
    let isSelected: Bool
    let reduceMotion: Bool
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled
    @ViewState private var isHovered = false
    @FocusState private var focused: Bool

    var body: some View {
        let shape = Capsule(style: .circular)
        let fgColor = isSelected
            ? NotchPalette.actionText
            : (isHovered ? NotchPalette.textPrimary : NotchPalette.textSecondary)

        let angle: Double = reduceMotion ? 0 : (isHovered ? 4 : 0)

        Button(action: action) {
            HStack(spacing: 5) {
                NotchSymbol(name: "slider.horizontal.3", color: fgColor)
                    .font(.system(size: 11.5, weight: .medium))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18)) { glyph in
                        glyph.rotationEffect(.degrees(angle))
                    }
                if !compact {
                    Text(WorkspaceTab.settings.title)
                        .font(NotchType.callout)
                }
            }
            .foregroundStyle(fgColor)
            .padding(.horizontal, 10)
            .frame(height: NotchTheme.controlHeight)
            .background {
                if isSelected {
                    shape.fill(NotchPalette.selectionFill)
                } else {
                    shape.fill(isHovered ? NotchPalette.surface3 : NotchPalette.surface1)
                        .animation(reduceMotion ? nil : NotchMotion.fast, value: isHovered)
                }
            }
            .overlay {
                if focused && isEnabled {
                    shape.inset(by: isSelected ? 1.5 : 0)
                        .strokeBorder(isSelected ? NotchPalette.actionText : NotchPalette.focusColor(for: contrast), lineWidth: 1.5)
                } else {
                    shape.strokeBorder(NotchPalette.borderColor(for: contrast, strong: isHovered),
                                       lineWidth: contrast == .increased ? 1 : 0.75)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(NotchPressStyle(scale: NotchMotion.tabPressScale))
        .focused($focused)
        .focusEffectDisabled()
        .accessibilityLabel("设置")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help("设置  ⌘,")
        .onHover { isHovered = $0 }
    }
}
