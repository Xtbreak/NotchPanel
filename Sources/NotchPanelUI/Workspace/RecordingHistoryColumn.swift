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
            header
            RecorderControlDeckView(store: store)
            CategoryFilterBar(store: store, scope: .recording, selection: $selectedCategory)
                .padding(.horizontal, 3)
                .padding(.vertical, 2)
                .disabled(isSearching)
                .opacity(isSearching ? 0 : 1)
                .accessibilityHidden(isSearching)
                .allowsHitTesting(!isSearching)
                .overlay(alignment: .top) {
                    if isSearching { searchField.frame(height: 32) }
                }
                .background(alignment: .top) {
                    Capsule().fill(NotchPalette.inset).frame(height: 32)
                }
                .overlay(alignment: .top) {
                    Capsule().strokeBorder(
                        searchFocused ? NotchPalette.focusColor(for: contrast) : NotchPalette.borderColor(for: contrast),
                        lineWidth: searchFocused ? 1 : 0.75
                    )
                    .frame(height: 32)
                    .allowsHitTesting(false)
                }
            recordingsList(visible, hasQuery: !term.isEmpty)
                .padding(.horizontal, layout.isCompact ? -3 : -5)
        }
        .padding(.horizontal, layout.padding)
        .padding(.top, layout.topInset)
        .padding(.bottom, layout.padding)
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

    private var header: some View {
        HStack(spacing: 6) {
            Text("录音")
                .font(.system(size: layout.isCompact ? 16 : 18, weight: .semibold))
                .foregroundStyle(NotchPalette.textPrimary)
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            NotchIconButton(
                systemName: "magnifyingglass",
                isSelected: isSearching,
                tint: NotchPalette.textSecondary,
                size: layout.isCompact ? 27 : 30,
                helpText: isSearching ? "结束搜索" : "搜索录音"
            ) {
                if isSearching {
                    endSearch()
                } else {
                    selectedCategory = .all
                    isSearching = true
                }
            }
        }
        .frame(height: layout.isCompact ? 27 : 30)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(NotchPalette.textTertiary)
                .accessibilityHidden(true)
            TextField("搜索标题或转写", text: $query)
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
            Spacer(minLength: 0)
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
                    .notchScroll(trailingGutter: layout.isCompact ? 6 : 12)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovering = false

    private var sourceSymbol: String {
        switch item.sourceMode {
        case .dual: return "waveform"
        case .systemAudio: return "speaker.wave.2.fill"
        case .microphone: return "mic.fill"
        }
    }

    var body: some View {
        let activeCategory = ContentCategoryScope.normalizedCategoryName(item.groupName)
        let duration = NotchFormatters.clockDuration(item.durationSeconds)
        HStack(spacing: 2) {
            Button(action: onSelect) {
                HStack(spacing: layout.isCompact ? 5 : 8) {
                    if !layout.isSmall {
                        NotchMedallion(
                            symbol: sourceSymbol,
                            isSelected: isSelected,
                            tint: NotchPalette.textTertiary,
                            size: layout.isCompact ? 26 : 30
                        )
                    }
                    VStack(alignment: .leading, spacing: layout.isCompact ? 2 : 4) {
                        Text(item.title)
                            .font(isSelected ? NotchType.bodySemibold : NotchType.bodyMedium)
                            .foregroundStyle(NotchPalette.textPrimary)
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
                                date: item.createdAt
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(duration)
                        .font(NotchType.caption)
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textSecondary)
                        .fixedSize()
                }
                .frame(minHeight: height)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .notchFocusRing(radius: 12, outset: 0)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction(named: "删除录音") { onDelete() }
            .help([item.title, activeCategory, duration].compactMap { $0 }.joined(separator: " · "))

            // 预留原有删除入口的位置，悬停和 Tab 导航均不会挤动标题或时长。
            if isHovering || isSelected {
                NotchIconButton(
                    systemName: "trash",
                    tint: isHovering ? NotchPalette.danger : NotchPalette.textTertiary,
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
        .padding(.horizontal, layout.isCompact ? 7 : 10)
        .notchSelectionRow(selected: isSelected, hovered: isHovering)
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
