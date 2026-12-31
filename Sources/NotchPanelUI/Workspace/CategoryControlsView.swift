import AppKit
import NotchPanelCore
import SwiftUI

/// 录音 / 笔记统一的类别筛选状态
public enum CategoryFilterSelection: Hashable {
    case all
    case unassigned
    case named(String)

    public var activeNamedCategory: String? {
        if case .named(let name) = self { return name }
        return nil
    }

    public func matches(groupName: String) -> Bool {
        switch self {
        case .all:
            return true
        case .unassigned:
            return ContentCategoryScope.isUnassigned(groupName)
        case .named(let target):
            return groupName.trimmingCharacters(in: .whitespacesAndNewlines) == target
        }
    }
}

/// 分类较多时横向滚动，管理按钮保留在右侧。
struct CategoryFilterBar: View {
    @Bindable var store: AppStore
    let scope: ContentCategoryScope
    @Binding var selection: CategoryFilterSelection

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.recordingLayout) private var recordingLayout
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var isManagerOpen = false
    @ViewState private var isManagerHovered = false
    @ViewState private var anchorView: NSView?
    @ViewState private var panelController: AnchoredEditorPanelController?

    private var categories: [String] { store.categories(for: scope) }
    private var unassignedCount: Int { store.itemCount(inCategory: "", scope: scope) }

    var body: some View {
        HStack(alignment: .top, spacing: NotchSpace.xxs) {
            ViewThatFits(in: .horizontal) {
                chips.fixedSize(horizontal: true, vertical: false)
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) { chips }
                        .notchScroll(.horizontal)
                        .frame(height: 26)
                        .onChange(of: selection, initial: true) { _, current in
                            proxy.scrollTo(current, anchor: current == .all ? .leading : nil)
                        }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                if isManagerOpen { closeManager() } else { openManager() }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isManagerOpen ? NotchPalette.accent : NotchPalette.textSecondary)
                    .frame(width: 22, height: 22)
                    .background(
                        isManagerOpen ? NotchPalette.selectedTint : (isManagerHovered ? NotchPalette.surface2 : NotchPalette.surface1),
                        in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                            .strokeBorder(
                                isManagerOpen ? NotchPalette.accent.opacity(0.35) : NotchPalette.borderColor(for: contrast),
                                lineWidth: 0.65
                            )
                    )
                .background(EditorPanelAnchor { anchorView = $0 })
                .contentShape(Circle())
            }
            .buttonStyle(NotchPressStyle(scale: NotchMotion.iconPressScale))
            .notchFocusRing(radius: 12)
            .onHover { isManagerHovered = $0 }
            .accessibilityLabel("筛选与管理类别")
            .notchHelp("筛选与管理类别")
            .frame(height: 26)
        }
        .onDisappear { closeManager() }
        .onReceive(NotificationCenter.default.publisher(for: .notchClosePopovers)) { _ in
            if panelController != nil { closeManager() }
        }
        .onChange(of: categories) { _, latest in
            if case .named(let active) = selection, !latest.contains(active) {
                selection = .all
            }
        }
    }

    // 录音列在最窄窗口也显示全部五个预设入口。额外类别继续走原生横向滚动。
    private var recordingChipWidth: CGFloat? {
        guard scope == .recording else { return nil }
        let width = recordingLayout.sidebarWidth - 2 * recordingLayout.padding
        // 分类管理与搜索各占 22 点，各自与分类列表相距 4 点。
        let available = width - 2 * (22 + NotchSpace.xxs)
        return max(25, floor((available - 4 * 2) / 5))
    }

    private var chips: some View {
        HStack(spacing: scope == .recording ? 2 : NotchSpace.xxs) {
            filterChip(title: "全部", isSelected: selection == .all) {
                select(.all)
            }
            .id(CategoryFilterSelection.all)

            ForEach(categories, id: \.self) { category in
                filterChip(title: category, isSelected: selection == .named(category)) {
                    select(.named(category))
                }
                .id(CategoryFilterSelection.named(category))
                .contextMenu {
                    Button("管理类别…") { openManager() }
                    Divider()
                    Button("删除类别", role: .destructive) {
                        deleteCategory(category)
                    }
                }
            }

            if unassignedCount > 0 || selection == .unassigned {
                filterChip(title: "未分类", isSelected: selection == .unassigned) {
                    select(.unassigned)
                }
                .id(CategoryFilterSelection.unassigned)
            }
        }
        .padding(.vertical, 2)
        .padding(.trailing, scope == .recording ? 0 : 4)
    }

    @ViewBuilder
    private func filterChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        let chip = CategoryFilterChipButton(
            title: title,
            recordingWidth: recordingChipWidth,
            isSelected: isSelected,
            reduceMotion: reduceMotion,
            action: action
        )
        chip.notchHelp(title)
    }

    private func select(_ next: CategoryFilterSelection) {
        if next != selection { selection = next }
    }

    private func deleteCategory(_ name: String) {
        if selection == .named(name) { selection = .all }
        store.deleteCategory(name, scope: scope)
    }

    private func openManager() {
        guard let anchor = anchorView, let window = anchor.window else { return }
        let screenRect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let content = CategoryManagerPopoverView(
            store: store,
            scope: scope,
            selection: $selection,
            onDismiss: { closeManager() }
        )
        let controller = AnchoredEditorPanelController(
            anchorScreenRect: screenRect,
            panelWidth: 268,
            maxHeight: 310,
            owner: window,
            rootView: AnyView(content),
            onDismiss: { closeManager() }
        )
        panelController = controller
        isManagerOpen = true
        controller.show()
    }

    private func closeManager() {
        panelController?.close()
        panelController = nil
        isManagerOpen = false
    }
}

private struct CategoryFilterChipButton: View {
    let title: String
    let recordingWidth: CGFloat?
    let isSelected: Bool
    let reduceMotion: Bool
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button(action: action) {
            Text(title)
                .font(isSelected ? NotchType.captionSemibold : NotchType.captionMedium)
                .foregroundStyle(isSelected ? NotchPalette.accent :
                                    (isHovered ? NotchPalette.textPrimary : NotchPalette.textSecondary))
                .lineLimit(1)
                .padding(.horizontal, recordingWidth == nil ? NotchSpace.xs : 2)
                .frame(minWidth: recordingWidth, maxWidth: recordingWidth == nil ? nil : 120)
                .frame(height: 22)
                .background {
                    shape.fill(isSelected ? NotchPalette.selectedTint : NotchPalette.hoverOverlay)
                        .opacity(isSelected || isHovered ? 1 : 0)
                    let strong = contrast == .increased
                    shape.strokeBorder(NotchPalette.accent.opacity(isHovered ? 0.88 : strong ? 0.60 : 0.26), lineWidth: 1)
                        .opacity(isSelected ? 1 : 0)
                }
                .contentShape(shape)
                .animation(reduceMotion ? nil : NotchMotion.fast, value: isHovered)
                .animation(reduceMotion ? nil : NotchMotion.fast, value: isSelected)
        }
        .buttonStyle(NotchPressStyle(scale: 1))
        .notchFocusRing(radius: 12)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 详情页统一 28pt 高墨岩类别选择器：支持单点切类、归入未分类以及浮层内新建类别。
struct CategoryPickerButton: View {
    @Bindable var store: AppStore
    let scope: ContentCategoryScope
    let currentGroupName: String
    let onSelect: (String?) -> Void

    @Environment(\.recordingLayout) private var layout
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isOpen = false
    @ViewState private var isHovered = false
    @ViewState private var anchorView: NSView?
    @ViewState private var panelController: AnchoredEditorPanelController?

    private var activeCategory: String? {
        ContentCategoryScope.normalizedCategoryName(currentGroupName)
    }

    private var displayTitle: String {
        activeCategory ?? "未分类"
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button {
            if isOpen { closePicker() } else { openPicker() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "tag")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(activeCategory == nil ? NotchPalette.textTertiary : NotchPalette.accent)

                Text(displayTitle)
                    .font(NotchType.callout)
                    .foregroundStyle(activeCategory == nil ? NotchPalette.textSecondary : NotchPalette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isOpen ? NotchPalette.textPrimary : NotchPalette.textTertiary)
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: layout.isSmall ? 98 : 132, minHeight: NotchTheme.controlHeight, maxHeight: NotchTheme.controlHeight)
            .fixedSize(horizontal: true, vertical: false)
            .background(
                ZStack {
                    shape.fill(isOpen ? NotchPalette.rowSelection : NotchPalette.surface1)
                    if isHovered && !isOpen {
                        shape.fill(NotchPalette.hoverOverlay)
                    }
                }
            )
            .overlay(
                shape.strokeBorder(
                    isOpen
                        ? NotchPalette.accent.opacity(0.45)
                        : NotchPalette.borderColor(for: contrast, strong: isHovered),
                    lineWidth: 0.75
                )
            )
            .contentShape(shape)
            .background(EditorPanelAnchor { anchorView = $0 })
        }
        .buttonStyle(.plain)
        .notchFocusRing(radius: 14)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isHovered)
        .onHover { isHovered = $0 }
        .onDisappear { closePicker() }
        .onReceive(NotificationCenter.default.publisher(for: .notchClosePopovers)) { _ in
            if panelController != nil { closePicker() }
        }
        .accessibilityLabel("类别，\(displayTitle)")
        .notchHelp("\(displayTitle) · 切换或新建类别")
    }

    private func openPicker() {
        guard let anchor = anchorView, let window = anchor.window else { return }
        let screenRect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let content = CategoryPickerPopoverView(
            store: store,
            scope: scope,
            selectedCategory: activeCategory,
            onChoose: { chosen in
                onSelect(chosen)
                closePicker()
            }
        )
        let controller = AnchoredEditorPanelController(
            anchorScreenRect: screenRect,
            panelWidth: 234,
            maxHeight: 280,
            owner: window,
            rootView: AnyView(content),
            onDismiss: { closePicker() }
        )
        panelController = controller
        isOpen = true
        controller.show()
    }

    private func closePicker() {
        panelController?.close()
        panelController = nil
        isOpen = false
    }
}

/// 列表中日期始终可见。分类和中点一起取舍，避免长时录音出现单独的省略号。
struct CategoryDateLabel: View {
    let category: String?
    let date: Date
    var color: Color = NotchPalette.textSecondary

    var body: some View {
        let label = NotchFormatters.shortRelativeDate(date)
        ViewThatFits(in: .horizontal) {
            if let category {
                HStack(spacing: NotchSpace.xxs) {
                    Text(category).font(NotchType.captionMedium)
                    Text("·")
                    Text(label)
                }
                .fixedSize()
            }
            Text(label)
        }
        .font(NotchType.caption)
        .monospacedDigit()
        .lineLimit(1)
        .foregroundStyle(color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([category, label].compactMap { $0 }.joined(separator: "，"))
    }
}
