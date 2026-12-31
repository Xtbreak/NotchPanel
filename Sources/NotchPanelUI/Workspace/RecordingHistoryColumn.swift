import NotchPanelCore
import SwiftUI

struct RecordingHistoryColumn: View {
    @Bindable var store: AppStore
    @Binding var selectedCategory: CategoryFilterSelection
    let onDelete: (UUID) -> Void

    @Environment(\.recordingLayout) private var layout
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var isSearching = false
    @ViewState private var query = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = store.recordings.filter { item in
            selectedCategory.matches(groupName: item.groupName)
                && (term.isEmpty || item.title.localizedStandardContains(term)
                    || item.transcript.localizedStandardContains(term))
        }
        VStack(spacing: layout.gap) {
            RecorderControlDeckView(store: store)
            HStack(spacing: 4) {
                if isSearching {
                    searchField
                        .background(NotchPalette.inset, in: RoundedRectangle(cornerRadius: NotchRadius.s))
                        .notchFocusRing(searchFocused, cornerRadius: NotchRadius.s)
                } else {
                    CategoryFilterBar(store: store, scope: .recording, selection: $selectedCategory)
                    NotchIconButton(systemName: "magnifyingglass", size: 22, helpText: "搜索录音") {
                        selectedCategory = .all
                        isSearching = true
                    }
                }
            }
            .frame(height: 26)
            Rectangle()
                .fill(NotchPalette.separatorColor(for: contrast))
                .frame(height: 0.5)
                .padding(.horizontal, -layout.padding)
            recordingsList(visible, hasQuery: !term.isEmpty)
                .padding(.horizontal, NotchSpace.xs - layout.padding)
        }
        .padding(.horizontal, layout.padding)
        .padding(.top, layout.topInset)
        .padding(.bottom, NotchSpace.xs)
        .onChange(of: visible.map(\.id), initial: true) { _, ids in
            if let selected = store.selectedRecordingID, ids.contains(selected) { return }
            if store.selectedRecordingID != ids.first { store.selectedRecordingID = ids.first }
        }
        .onChange(of: store.selectedRecordingID) { _, id in
            // 新保存或撤销恢复的条目若在筛选范围外，明确回到全部。
            if let id, !visible.contains(where: { $0.id == id }), store.recordings.contains(where: { $0.id == id }) {
                resetFilter()
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(NotchPalette.textTertiary)
                .accessibilityHidden(true)
            TextField("搜索标题或转写", text: $query)
                .notchHelp("搜索录音标题或转写正文")
                .textFieldStyle(.plain)
                .foregroundStyle(NotchPalette.textPrimary)
                .focused($searchFocused)
                .onAppear { searchFocused = true }
                .onExitCommand { endSearch() }
                .onSubmit { searchFocused = false }
            NotchIconButton(systemName: "xmark", size: 26, helpText: "结束搜索", action: endSearch)
        }
        .font(NotchType.body)
        .padding(.leading, 11)
        .padding(.trailing, 3)
    }

    private func endSearch() {
        searchFocused = false
        query = ""
        isSearching = false
    }

    private func resetFilter() {
        endSearch()
        selectedCategory = .all
    }

    @ViewBuilder
    private func recordingsList(_ recordings: [RecordingItem], hasQuery: Bool) -> some View {
        let categories = store.recordingCategories
        if recordings.isEmpty && selectedCategory == .all && !hasQuery {
            NotchEmptyStateView(symbolName: "waveform", message: "还没有录音",
                                actionTitle: "开始录音", action: { Task { await store.startRecording() } })
                .disabled(store.isRecording || store.isStartingRecording || store.isSavingRecording)
        } else if recordings.isEmpty {
            VStack(spacing: NotchSpace.xs) {
                Text(hasQuery ? "未找到匹配的录音" : emptyRecordingsMessage)
                    .font(NotchType.calloutRegular)
                    .foregroundStyle(NotchPalette.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Button("查看全部", action: resetFilter)
                    .buttonStyle(NotchButtonStyle(role: .secondary))
            }
            .padding(.horizontal, NotchSpace.sm)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { geometry in
                let height = rowHeight(in: geometry.size.height)
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 3) {
                            ForEach(recordings) { item in
                                RecordingRowView(
                                    item: item,
                                    height: height,
                                    isSelected: store.selectedRecordingID == item.id && !store.isRecording,
                                    showCategoryBadge: selectedCategory == .all,
                                    availableCategories: categories,
                                    onSelect: { store.selectedRecordingID = item.id },
                                    onAssignCategory: { cat in store.assignRecordingCategory(id: item.id, category: cat) },
                                    onDelete: { onDelete(item.id) }
                                )
                                .id(item.id)
                            }
                        }
                    }
                    .notchScroll()
                    .onChange(of: store.selectedRecordingID, initial: true) { _, selectedID in
                        guard let selectedID else { return }
                        proxy.scrollTo(selectedID, anchor: selectedID == recordings.first?.id ? .top : nil)
                    }
                }
            }
        }
    }

    // 选择接近目标行高的完整行数，避免首屏底部只露出半行日期。
    private func rowHeight(in available: CGFloat) -> CGFloat {
        let minimum: CGFloat = layout.isCompact ? 38 : 43
        let target: CGFloat = layout.isCompact ? 42 : 48
        let rows = max(1, min(floor((available + 3) / (minimum + 3)), ((available + 3) / (target + 3)).rounded()))
        return max(minimum, ((available + 3) / rows * 2).rounded(.down) / 2 - 3)
    }

    private var emptyRecordingsMessage: String {
        if let cat = selectedCategory.activeNamedCategory { return "「\(cat)」下还没有录音" }
        if selectedCategory == .unassigned { return "没有未分类录音" }
        return "还没有录音"
    }
}

private struct RecordingRowView: View {
    let item: RecordingItem
    let height: CGFloat
    let isSelected: Bool
    let showCategoryBadge: Bool
    let availableCategories: [String]
    let onSelect: () -> Void
    let onAssignCategory: (String?) -> Void
    let onDelete: () -> Void

    @Environment(\.recordingLayout) private var layout
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovering = false

    var body: some View {
        let activeCategory = ContentCategoryScope.normalizedCategoryName(item.groupName)
        let duration = NotchFormatters.clockDuration(item.durationSeconds)
        let style = ReadingSidebarStyle(selected: isSelected, hovered: isHovering, contrast: contrast)
        HStack(spacing: 2) {
            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: NotchTheme.sidebarLineSpacing) {
                        Text(item.title)
                            .font(isSelected ? NotchType.bodySemibold : NotchType.body)
                            .foregroundStyle(style.title)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            if item.processingStatus != .ready {
                                Text(item.processingStatus.displayLabel)
                                    .font(NotchType.caption)
                                    .foregroundStyle(NotchPalette.warning)
                                    .lineLimit(1)
                                    .layoutPriority(1)
                            }
                            CategoryDateLabel(
                                category: showCategoryBadge && item.processingStatus == .ready ? activeCategory : nil,
                                date: item.createdAt, color: style.metadata
                            )
                        Text("·").foregroundStyle(style.metadata)
                        Text(duration)
                            .font(NotchType.captionMono)
                            .foregroundStyle(style.metadata)
                            .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: height)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .notchFocusRing(radius: 12, outset: 0)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction(named: "删除录音") { onDelete() }
            .accessibilityHint(Text(verbatim: [item.title, activeCategory, duration].compactMap { $0 }.joined(separator: " · ")))

            // 预留原有删除入口的位置，悬停和 Tab 导航均不会挤动标题或时长。
            if isHovering {
                NotchIconButton(
                    systemName: "trash",
                    tint: NotchPalette.danger,
                    size: 24,
                    helpText: "删除录音",
                    action: onDelete
                )
            } else {
                Color.clear.frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onSelect)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, layout.isCompact ? 4 : 8)
        .readingSidebarRow(style)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isSelected)
        .onHover { isHovering = $0 }
        .contextMenu {
            Menu("移动到类别") {
                Button("未分类") { onAssignCategory(nil) }
                if !availableCategories.isEmpty { Divider() }
                ForEach(availableCategories, id: \.self) { category in
                    Button(category) { onAssignCategory(category) }
                }
            }
            Divider()
            Button("删除录音", role: .destructive) { onDelete() }
        }
    }
}
