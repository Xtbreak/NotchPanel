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

/// 左侧栏顶部单行紧凑类别筛选条（高 28pt）：
/// - 横向无滚动条微胶囊支持触控板横滑，胶囊右键可快捷重命名/删除
/// - 右侧固定迷你管理按钮，点开墨岩浮层可一键切换、创建空类别、重命名或删除类别
struct CategoryFilterBar: View {
    @Bindable var store: AppStore
    let scope: ContentCategoryScope
    @Binding var selection: CategoryFilterSelection

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isManagerOpen = false
    @ViewState private var anchorView: NSView?
    @ViewState private var panelController: CategoryFloatingPanelController?

    private var categories: [String] { store.categories(for: scope) }
    private var unassignedCount: Int { store.itemCount(inCategory: "", scope: scope) }

    var body: some View {
        HStack(spacing: NotchSpace.xxs) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: NotchSpace.xxs) {
                    filterChip(title: "全部", isSelected: selection == .all) {
                        select(.all)
                    }

                    ForEach(categories, id: \.self) { category in
                        filterChip(title: category, isSelected: selection == .named(category)) {
                            select(.named(category))
                        }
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
                    }
                }
                .padding(.vertical, 2)
                .padding(.trailing, 10)
            }
            .mask(
                HStack(spacing: 0) {
                    Color.white
                    LinearGradient(
                        colors: [Color.white, Color.clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 14)
                }
            )

            Button {
                if isManagerOpen { closeManager() } else { openManager() }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isManagerOpen ? NotchPalette.accent : NotchPalette.textSecondary)
                    .frame(width: 22, height: 22)
                    .background(
                        isManagerOpen ? NotchPalette.selectedTint : NotchPalette.surface1,
                        in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                            .strokeBorder(
                                isManagerOpen ? NotchPalette.accent.opacity(0.35) : NotchPalette.borderColor(for: contrast),
                                lineWidth: 0.65
                            )
                    )
                    .background(CategoryAnchorFinder { anchorView = $0 })
            }
            .buttonStyle(.plain)
            .help("筛选与管理类别")
        }
        .frame(height: 26)
        .onDisappear { closeManager() }
        .onChange(of: categories) { _, latest in
            if case .named(let active) = selection, !latest.contains(active) {
                selection = .all
            }
        }
    }

    private func filterChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        CategoryFilterChipButton(
            title: title,
            isSelected: isSelected,
            reduceMotion: reduceMotion,
            action: action
        )
    }

    private func select(_ next: CategoryFilterSelection) {
        withAnimation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion)) {
            selection = next
        }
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
        let controller = CategoryFloatingPanelController(
            anchorScreenRect: screenRect,
            panelWidth: 236,
            maxHeight: 310,
            alignTrailing: true,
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
    let isSelected: Bool
    let reduceMotion: Bool
    let action: () -> Void

    @ViewState private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
        Button(action: action) {
            Text(title)
                .font(isSelected ? NotchType.captionSemibold : NotchType.captionMedium)
                .foregroundStyle(
                    isSelected
                        ? NotchPalette.accent
                        : (isHovered ? NotchPalette.textPrimary : NotchPalette.textSecondary)
                )
                .lineLimit(1)
                .padding(.horizontal, NotchSpace.xs)
                .frame(height: 22)
                .background(
                    isSelected
                        ? NotchPalette.selectedTint
                        : (isHovered ? NotchPalette.hoverOverlay : Color.clear),
                    in: shape
                )
                .overlay {
                    if isSelected {
                        shape.strokeBorder(NotchPalette.accent.opacity(0.32), lineWidth: 0.65)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isHovered)
        .onHover { isHovered = $0 }
    }
}

/// 详情页统一 28pt 高墨岩类别选择器：支持单点切类、归入未分类以及浮层内新建类别。
struct CategoryPickerButton: View {
    @Bindable var store: AppStore
    let scope: ContentCategoryScope
    let currentGroupName: String
    let onSelect: (String?) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isOpen = false
    @ViewState private var isHovered = false
    @ViewState private var anchorView: NSView?
    @ViewState private var panelController: CategoryFloatingPanelController?

    private var activeCategory: String? {
        ContentCategoryScope.normalizedCategoryName(currentGroupName)
    }

    private var displayTitle: String {
        activeCategory ?? "未分类"
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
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
            .frame(maxWidth: 132, minHeight: NotchTheme.controlHeight, maxHeight: NotchTheme.controlHeight)
            .fixedSize(horizontal: true, vertical: false)
            .background(
                ZStack {
                    shape.fill(isOpen ? NotchPalette.surface2 : NotchPalette.surface1)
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
            .background(CategoryAnchorFinder { anchorView = $0 })
        }
        .buttonStyle(.plain)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isHovered)
        .onHover { isHovered = $0 }
        .onDisappear { closePicker() }
        .help("切换或新建类别")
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
        let controller = CategoryFloatingPanelController(
            anchorScreenRect: screenRect,
            panelWidth: 196,
            maxHeight: 280,
            alignTrailing: true,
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
