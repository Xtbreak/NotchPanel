import SwiftUI

extension NotchDropdownOption {
    var rowHeight: CGFloat { subtitle?.isEmpty == false ? 46 : 30 }
}

enum DropdownPlacement {
    static func frame(for size: CGSize, at anchor: CGRect, visible: CGRect) -> CGRect {
        let bounds = visible.insetBy(dx: 8, dy: 8)
        let below = floor(anchor.minY - 4 - bounds.minY)
        let above = floor(bounds.maxY - anchor.maxY - 4)
        let width = min(ceil(size.width), bounds.width)
        let height = min(ceil(size.height), 260, bounds.height, max(1, below, above))
        let x = width > anchor.width + 1 ? anchor.maxX - width : anchor.minX
        let y = below >= height ? anchor.minY - height - 4 : anchor.maxY + 4
        return CGRect(
            x: max(bounds.minX, min(round(x), bounds.maxX - width)),
            y: max(bounds.minY, min(round(y), bounds.maxY - height)),
            width: width,
            height: height
        )
    }
}

struct DropdownMenuListView<Value: Hashable>: View {
    private struct RowID: Hashable { let index: Int }
    let options: [NotchDropdownOption<Value>]
    let selectedValue: Value
    @ObservedObject var state: DropdownMenuState<Value>
    let menuWidth: CGFloat
    let menuHeight: CGFloat
    let onSelect: (Value) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                rows
            }
            .notchScroll()
            .onAppear { proxy.scrollTo(RowID(index: state.focusedIndex), anchor: .center) }
            .onChange(of: state.scrollRequest) { _, _ in
                proxy.scrollTo(RowID(index: state.focusedIndex))
            }
        }
        .padding(NotchSpace.xxs)
        .frame(width: menuWidth, height: menuHeight)
        .background {
            ZStack {
                if !reduceTransparency {
                    VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                }
                NotchPalette.surface3.opacity(reduceTransparency ? 1.0 : 0.96)
            }
            .clipShape(RoundedRectangle(cornerRadius: NotchRadius.m, style: .continuous))
        }
        .overlay {
            RoundedRectangle(cornerRadius: NotchRadius.m, style: .continuous)
                .strokeBorder(NotchPalette.borderColor(for: contrast, strong: true), lineWidth: 0.75)
        }
        .preferredColorScheme(.dark)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                let isSelected = option.value == selectedValue
                let isHighlighted = state.focusedIndex == index

                Button {
                    onSelect(option.value)
                } label: {
                    HStack(spacing: NotchSpace.xs) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title)
                                .font(isSelected ? NotchType.calloutSemibold : NotchType.calloutRegular)
                                .foregroundStyle(isSelected ? NotchPalette.textPrimary : NotchPalette.textPrimary.opacity(0.88))
                                .lineLimit(1)
                                .truncationMode(.middle)

                            if let subtitle = option.subtitle, !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(NotchType.caption)
                                    .foregroundStyle(NotchPalette.popoverMetadata)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: NotchSpace.xs)

                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(NotchPalette.accent)
                            .opacity(isSelected ? 1 : 0)
                            .frame(width: 12)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: option.rowHeight)
                    .background(
                        isHighlighted ? NotchPalette.selectedTintHover : Color.clear,
                        in: RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .id(RowID(index: index))
                .notchHelp([option.title, option.subtitle].compactMap { $0 }.joined(separator: " · "))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .onContinuousHover { phase in
                    if case .active = phase { state.highlightUnderPointer(index) }
                }
            }
        }
    }
}
