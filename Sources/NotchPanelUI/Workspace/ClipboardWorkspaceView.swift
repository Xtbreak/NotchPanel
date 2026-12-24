import AppKit
import NotchPanelCore
import SwiftUI

/// 自适应紧凑网格剪贴板：
/// - 统一分段筛选、底部渐隐防硬裁、去除图片尺寸噪声，支持方向键移动焦点与回车快捷粘贴
public struct ClipboardWorkspaceView: View {
    @Bindable public var store: AppStore

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var searchQuery = ""
    @ViewState private var filterKind: ClipboardFilter = .all
    @ViewState private var isSearchHovered = false
    @ViewState private var previewingItem: ClipboardItem?
    @ViewState private var focusedItemID: UUID?
    @ViewState private var gridColumnCount: Int = 5
    @ViewState private var keyMonitor: Any?
    @FocusState private var isSearchFocused: Bool

    public init(store: AppStore) {
        self.store = store
    }

    private enum ClipboardFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case text = "文本"
        case image = "图片"
        case pinned = "已置顶"
        var id: String { rawValue }
    }

    private var filteredItems: [ClipboardItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.clipboardItems.filter { item in
            switch filterKind {
            case .all: break
            case .text: if item.kind != .text { return false }
            case .image: if item.kind != .image { return false }
            case .pinned: if !item.isPinned { return false }
            }
            guard !q.isEmpty else { return true }
            return item.previewTitle.lowercased().contains(q)
                || (item.sourceAppName?.lowercased().contains(q) ?? false)
        }
    }

    public var body: some View {
        VStack(spacing: NotchSpace.sm) {
            toolbar

            if filteredItems.isEmpty {
                NotchEmptyStateView(
                    symbolName: filterKind == .pinned ? "pin" : "doc.on.clipboard",
                    message: emptyStateMessage,
                    actionTitle: !searchQuery.isEmpty || filterKind != .all ? "清除筛选" : nil,
                    action: !searchQuery.isEmpty || filterKind != .all ? {
                        searchQuery = ""
                        filterKind = .all
                    } : nil
                )
            } else {
                GeometryReader { geo in
                    let cols = max(2, Int(floor((geo.size.width + NotchSpace.xs) / 158)))
                    ScrollViewReader { proxy in
                        ZStack(alignment: .bottom) {
                            ScrollView(.vertical, showsIndicators: false) {
                                let columns = Array(
                                    repeating: GridItem(.flexible(minimum: 136), spacing: NotchSpace.xs),
                                    count: cols
                                )
                                LazyVGrid(columns: columns, spacing: NotchSpace.xs) {
                                    ForEach(filteredItems) { item in
                                        ClipboardGridTile(
                                            item: item,
                                            imageURL: item.imageRelativePath.map {
                                                store.services.clipboardStore.imageFileURL(for: $0)
                                            },
                                            isKeyboardFocused: focusedItemID == item.id,
                                            onSelect: {
                                                focusedItemID = item.id
                                                store.handleClipboardTileSelection(item)
                                            },
                                            onPreview: { previewingItem = item },
                                            onTogglePin: { store.togglePinClipboardItem(id: item.id) },
                                            onDelete: { store.deleteClipboardItem(id: item.id) }
                                        )
                                        .id(item.id)
                                    }
                                }
                                .padding(.horizontal, 2)
                                .padding(.top, 2)
                                .padding(.bottom, NotchSpace.lg)
                            }

                            // 底部 24pt 墨岩渐隐，消除末行卡片硬裁切感
                            LinearGradient(
                                colors: [NotchPalette.canvas.opacity(0.0), NotchPalette.canvas.opacity(0.94)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: NotchSpace.xl)
                            .allowsHitTesting(false)
                        }
                        .onChange(of: focusedItemID) { _, nextID in
                            guard let nextID else { return }
                            withAnimation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion)) {
                                proxy.scrollTo(nextID, anchor: .center)
                            }
                        }
                    }
                    .onAppear { gridColumnCount = cols }
                    .onChange(of: cols) { _, newCols in gridColumnCount = newCols }
                }
            }
        }
        .padding(.horizontal, NotchTheme.outerPadding)
        .padding(.top, NotchSpace.xs)
        .padding(.bottom, NotchTheme.outerPadding)
        .onAppear { installKeyboardNavigation() }
        .onDisappear { removeKeyboardNavigation() }
        .onChange(of: filteredItems.map(\.id)) { _, ids in
            if let current = focusedItemID, !ids.contains(current) {
                focusedItemID = nil
            }
        }
        .sheet(item: $previewingItem) { item in
            ClipboardFullPreviewSheet(
                item: item,
                imageURL: item.imageRelativePath.map { store.services.clipboardStore.imageFileURL(for: $0) },
                onCopy: { store.copyClipboardItemOnly(item) },
                onPaste: {
                    previewingItem = nil
                    store.pasteClipboardItem(item)
                }
            )
        }
    }

    private var emptyStateMessage: String {
        if !searchQuery.isEmpty { return "没有匹配的剪贴板记录" }
        return filterKind == .pinned ? "暂无已置顶记录" : "暂无剪贴板记录"
    }

    private var toolbar: some View {
        let searchChrome = isSearchFocused || isSearchHovered || !searchQuery.isEmpty
        let searchShape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        return HStack(spacing: NotchSpace.xs) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(searchChrome ? NotchPalette.textSecondary : NotchPalette.textTertiary)
                TextField("搜索剪贴板...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(NotchType.calloutRegular)
                    .foregroundStyle(NotchPalette.textPrimary)
                    .focused($isSearchFocused)
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(NotchPalette.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 216, height: NotchTheme.controlHeight)
            .background(
                isSearchFocused ? NotchPalette.surface2 : NotchPalette.surface1,
                in: searchShape
            )
            .overlay(
                searchShape.strokeBorder(
                    isSearchFocused
                        ? NotchPalette.accent.opacity(0.65)
                        : NotchPalette.borderColor(for: contrast, strong: isSearchHovered),
                    lineWidth: isSearchFocused ? 1.0 : 0.75
                )
            )
            .notchFocusRing(isSearchFocused, cornerRadius: NotchRadius.s)
            .onHover { isSearchHovered = $0 }
            .iBeamCursor()

            NotchSegmentedControl(
                options: ClipboardFilter.allCases.map {
                    NotchSegmentedOption(value: $0, title: $0.rawValue)
                },
                selection: $filterKind
            )

            Spacer()

            Text("\(store.clipboardItems.count)/\(store.settings.clipboard.maxItems)")
                .font(NotchType.captionMono)
                .monospacedDigit()
                .foregroundStyle(NotchPalette.textTertiary)
        }
    }

    // MARK: - 方向键导航与回车快捷粘贴
    private func installKeyboardNavigation() {
        removeKeyboardNavigation()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard store.isWorkspaceExpanded,
                  store.selectedTab == .clipboard,
                  previewingItem == nil,
                  !store.isAPIConfigSheetPresented,
                  store.summarizingRecordingID == nil,
                  NotchDropdownRegistry.activePanelCount == 0 else {
                return event
            }
            if isSearchFocused && event.keyCode != 125 {
                return event
            }
            let items = filteredItems
            guard !items.isEmpty else { return event }

            switch event.keyCode {
            case 123: // Left
                moveFocus(by: -1, in: items)
                return nil
            case 124: // Right
                moveFocus(by: 1, in: items)
                return nil
            case 125: // Down
                isSearchFocused = false
                moveFocus(by: gridColumnCount, in: items)
                return nil
            case 126: // Up
                moveFocus(by: -gridColumnCount, in: items)
                return nil
            case 36: // Enter
                if let id = focusedItemID, let item = items.first(where: { $0.id == id }) {
                    store.handleClipboardTileSelection(item)
                    return nil
                }
                return event
            case 49: // Space -> 预览
                if !isSearchFocused, let id = focusedItemID, let item = items.first(where: { $0.id == id }) {
                    previewingItem = item
                    return nil
                }
                return event
            default:
                return event
            }
        }
    }

    private func moveFocus(by delta: Int, in items: [ClipboardItem]) {
        guard let current = focusedItemID,
              let idx = items.firstIndex(where: { $0.id == current }) else {
            focusedItemID = items.first?.id
            return
        }
        let target = max(0, min(items.count - 1, idx + delta))
        focusedItemID = items[target].id
    }

    private func removeKeyboardNavigation() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}
