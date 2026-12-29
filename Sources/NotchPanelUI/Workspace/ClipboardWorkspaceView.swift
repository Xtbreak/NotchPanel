import AppKit
import NotchPanelCore
import SwiftUI

/// 键盘导航和显示网格使用同一组顺序、列数与筛选条件。
public struct ClipboardWorkspaceView: View {
    @Bindable public var store: AppStore

    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var searchQuery = ""
    @ViewState private var filterKind: ClipboardFilter = .all
    @ViewState private var isSearchHovered = false
    @ViewState private var previewingItem: ClipboardItem?
    @ViewState private var editingFavorite: ClipboardItem?
    @ViewState private var removingFavorite: ClipboardItem?
    @ViewState private var focusedItemID: UUID?
    @ViewState private var tilesSuspended = false
    @ViewState private var atGridTop = true
    @ViewState private var gridColumnCount: Int = 5
    @ViewState private var keyMonitor: Any?
    @FocusState private var isSearchFocused: Bool

    public init(store: AppStore) {
        self.store = store
    }

    /// 保持原生卡片密度，键盘上下移动也使用此列数。
    static func columnCount(availableWidth: CGFloat) -> Int {
        max(2, Int((availableWidth + NotchSpace.xs) / 158))
    }

    private enum ClipboardFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case text = "文本"
        case image = "图片"
        case pinned = "已置顶"
        case favorite = "已收藏"
        var id: String { rawValue }
    }

    private struct GridStart: Equatable {
        let query: String
        let filter: ClipboardFilter
        let firstVisible: UUID?
        let firstStored: UUID?
    }

    private var filteredItems: [ClipboardItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = store.clipboardItems.filter { item in
            switch filterKind {
            case .all: break
            case .text: if item.kind != .text { return false }
            case .image: if item.kind != .image { return false }
            case .pinned: if !item.isPinned { return false }
            case .favorite: if !item.isFavorite { return false }
            }
            return item.matchesClipboardSearch(q)
        }
        return matches.filter(\.isPinned) + matches.filter { !$0.isPinned }
    }

    public var body: some View {
        // 在展开的第一帧就恢复卡片，不依赖休眠任务的取消时机。
        let protected = previewingItem != nil || editingFavorite != nil || removingFavorite != nil
        let suspended = tilesSuspended && !protected && !store.isWorkspaceExpanded
        let items = filteredItems
        let start = GridStart(query: searchQuery, filter: filterKind,
                              firstVisible: items.first?.id, firstStored: store.clipboardItems.first?.id)
        VStack(spacing: 10) {
            toolbar(resultCount: items.count)

            if items.isEmpty {
                NotchEmptyStateView(
                    symbolName: filterKind == .favorite ? "star" : (filterKind == .pinned ? "pin" : "doc.on.clipboard"),
                    message: emptyStateMessage,
                    actionTitle: !searchQuery.isEmpty || filterKind != .all ? "清除筛选" : nil,
                    action: !searchQuery.isEmpty || filterKind != .all ? {
                        searchQuery = ""
                        filterKind = .all
                    } : nil
                )
            } else {
                GeometryReader { geo in
                    let cols = Self.columnCount(availableWidth: geo.size.width)
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) {
                            let columns = Array(
                                repeating: GridItem(.flexible(minimum: 132), spacing: NotchSpace.xs),
                                count: cols
                            )
                            // 把行距均分到卡片上下，避免直接跳到底部时网格重估高度多算一段行距。
                            LazyVGrid(columns: columns, spacing: 0) {
                                ForEach(items) { item in
                                    // 保留网格、条目身份和滚动位置，只卸载可重建的卡片内容。
                                    Group {
                                        if suspended {
                                            Color.clear.frame(height: ClipboardGridTile.height)
                                        } else {
                                            tile(for: item)
                                        }
                                    }
                                    .padding(.vertical, NotchSpace.xs / 2)
                                    .id(item.id)
                                }
                            }
                            .padding(.horizontal, 2)
                            .onGeometryChange(for: Bool.self) { geometry in
                                geometry.frame(in: .scrollView(axis: .vertical)).minY >= -2
                            } action: { atGridTop = $0 }
                        }
                        .notchScroll()
                        .onChange(of: focusedItemID) { _, nextID in
                            // 按住方向键时只保证当前项可见，避免上一段滚动追赶下一次按键。
                            if let nextID { proxy.scrollTo(nextID) }
                        }
                        .onChange(of: start) { old, next in
                            guard let first = next.firstVisible else { return }
                            let reset = old.query != next.query || old.filter != next.filter
                            // 置顶只改变展示顺序。浏览旧记录、预览或键盘导航时不抢回滚动位置。
                            let follow = old.firstStored != next.firstStored && first == next.firstStored
                                && atGridTop && focusedItemID == nil && previewingItem == nil && editingFavorite == nil
                            if reset || follow { proxy.scrollTo(first, anchor: .top) }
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
        .modifier(ClipboardTileLifetime(store: store, protected: protected, suspended: $tilesSuspended))
        .onChange(of: searchQuery) { _, _ in focusedItemID = nil }
        .onChange(of: filterKind) { _, _ in focusedItemID = nil }
        .onChange(of: isSearchFocused) { _, focused in
            if focused { focusedItemID = nil }
        }
        .onDisappear { removeKeyboardNavigation() }
        .onChange(of: focusedItemID.map { id in items.contains { $0.id == id } }) { _, stillVisible in
            if stillVisible == false { focusedItemID = nil }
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
        .sheet(item: $editingFavorite) { item in
            ClipboardFavoriteNoteSheet(draft: item.favoriteNote ?? "") { note in
                store.setClipboardFavorite(id: item.id, note: note)
            }
        }
        .alert("取消收藏并移除备注？", isPresented: Binding(
            get: { removingFavorite != nil },
            set: { if !$0 { removingFavorite = nil } }
        ), presenting: removingFavorite) { item in
            Button("取消收藏", role: .destructive) { store.setClipboardFavorite(id: item.id, note: nil) }
            Button("保留收藏", role: .cancel) {}
        } message: { _ in
            Text("剪贴板原内容和置顶状态会保留。")
        }
    }

    private func tile(for item: ClipboardItem) -> some View {
        ClipboardGridTile(
            item: item,
            imageURL: item.imageRelativePath.map { store.services.clipboardStore.imageFileURL(for: $0) },
            isKeyboardFocused: focusedItemID == item.id,
            autoPaste: store.settings.clipboard.autoPasteOnSelect,
            onSelect: {
                isSearchFocused = false
                focusedItemID = item.id
                store.handleClipboardTileSelection(item)
            },
            onPreview: { previewingItem = item },
            onTogglePin: { store.togglePinClipboardItem(id: item.id) },
            onToggleFavorite: {
                if let note = item.favoriteNote, !note.isEmpty {
                    removingFavorite = item
                } else {
                    store.setClipboardFavorite(id: item.id, note: item.isFavorite ? nil : "")
                }
            },
            onEditFavorite: { editingFavorite = item },
            onDelete: { store.deleteClipboardItem(id: item.id) }
        )
    }

    private var emptyStateMessage: String {
        if !searchQuery.isEmpty { return "没有匹配的剪贴板记录" }
        if filterKind == .favorite { return "暂无收藏，点击卡片上的星标即可收藏" }
        return filterKind == .pinned ? "暂无已置顶记录" : "暂无剪贴板记录"
    }

    private func toolbar(resultCount: Int) -> some View {
        let searchChrome = isSearchFocused || isSearchHovered || !searchQuery.isEmpty
        let searchShape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        return HStack(spacing: NotchSpace.xs) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(NotchType.caption)
                    .foregroundStyle(searchChrome ? NotchPalette.textSecondary : NotchPalette.textTertiary)
                TextField("搜索剪贴板...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(NotchType.calloutRegular)
                    .foregroundStyle(NotchPalette.textPrimary)
                    .focused($isSearchFocused)
                    .accessibilityLabel("搜索剪贴板")
                    .notchHelp("搜索内容、来源应用或收藏备注（⌘F）")
                    .onSubmit {
                        guard let first = filteredItems.first else { return }
                        isSearchFocused = false
                        focusedItemID = first.id
                    }
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                        isSearchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(NotchType.caption)
                            .foregroundStyle(NotchPalette.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .notchFocusRing(radius: 10)
                    .notchHelp("清除搜索")
                    .accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 180, maxWidth: 216, minHeight: NotchTheme.controlHeight, maxHeight: NotchTheme.controlHeight)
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

            let ordinary = store.clipboardItems.lazy.filter { !$0.isProtected }.count
            let limit = store.settings.clipboard.maxItems
            let filtering = filterKind != .all || !searchQuery.isEmpty
            // 取消收藏或置顶时不立刻删除旧记录，普通历史可能短暂超额，下一次采集时再清理。
            let capacity = ordinary > limit ? "普通 \(ordinary) 条" : "\(ordinary)/\(limit)"
            let counts = "共 \(store.clipboardItems.count) 条，普通历史 \(ordinary) 条，上限 \(limit) 条。置顶与收藏不占额度。"
                + (ordinary > limit ? "下次复制时清理超额的旧记录。" : "")
            Text(filtering ? "\(resultCount) 条匹配" : capacity)
                .font(NotchType.captionMono)
                .monospacedDigit()
                .foregroundStyle(NotchPalette.textTertiary)
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(filtering ? "\(resultCount) 条匹配" : counts)
                .notchHelp(counts)
        }
    }

    // MARK: - 方向键导航与回车快捷粘贴
    private func installKeyboardNavigation() {
        removeKeyboardNavigation()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard store.isWorkspaceExpanded,
                  store.selectedTab == .clipboard,
                  previewingItem == nil,
                  editingFavorite == nil, removingFavorite == nil,
                  let window = event.window, window === NSApp.keyWindow,
                  window.attachedSheet == nil,
                  !store.isPreviewDrawerOpen,
                  store.summarizingRecordingID == nil,
                  NotchDropdownRegistry.activePanelCount == 0 else {
                return event
            }
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if modifiers == .command, event.charactersIgnoringModifiers == "f" {
                isSearchFocused = true
                return nil
            }
            guard modifiers.isEmpty,
                  [123, 124, 125, 126, 36, 76, 49].contains(event.keyCode),
                  Self.acceptsGridKey(event.keyCode, in: window, searching: isSearchFocused) else { return event }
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
                if let id = focusedItemID, items.prefix(gridColumnCount).contains(where: { $0.id == id }) {
                    isSearchFocused = true
                } else {
                    moveFocus(by: -gridColumnCount, in: items)
                }
                return nil
            case 36, 76: // Enter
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

    /// 仅窗口本身持有焦点时使用网格快捷键。按钮、分段控件和输入法优先处理自己的按键。
    static func acceptsGridKey(_ code: UInt16, in window: NSWindow, searching: Bool) -> Bool {
        let responder = window.firstResponder
        if let editor = responder as? NSTextView {
            return searching && code == 125 && !editor.hasMarkedText()
        }
        guard responder == nil || responder === window else { return false }
        return !searching || code == 125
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

/// 仅在长时间收起后改变网格内容。短暂开合不让页面重新筛选和布局全部记录。
private struct ClipboardTileLifetime: ViewModifier {
    let store: AppStore
    let protected: Bool
    @Binding var suspended: Bool

    func body(content: Content) -> some View {
        let idle = !protected && !store.isWorkspaceExpanded
        content.task(id: idle) {
            if !idle {
                if suspended { suspended = false }
                return
            }
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            guard !Task.isCancelled, !store.isWorkspaceExpanded else { return }
            suspended = true
        }
    }
}
