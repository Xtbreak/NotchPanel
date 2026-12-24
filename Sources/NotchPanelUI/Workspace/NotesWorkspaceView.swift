import NotchPanelCore
import SwiftUI

public struct NotesWorkspaceView: View {
    @Bindable public var store: AppStore

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var searchQuery = ""
    @ViewState private var selectedCategory: CategoryFilterSelection = .all
    @ViewState private var isSourceMode = false
    @ViewState private var isSearchHovered = false
    @ViewState private var isHeaderHovered = false
    @FocusState private var isSearchFocused: Bool

    public init(store: AppStore) {
        self.store = store
    }

    private var filteredNotes: [NoteItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.notes.filter { note in
            guard selectedCategory.matches(groupName: note.groupName) else { return false }
            guard !q.isEmpty else { return true }
            return note.title.lowercased().contains(q)
                || note.groupName.lowercased().contains(q)
                || note.content.lowercased().contains(q)
        }
    }

    private var selectedNote: NoteItem? {
        guard let selectedID = store.selectedNoteID else { return nil }
        return store.notes.first(where: { $0.id == selectedID })
    }

    private func titleBinding(for id: UUID, fallback: String) -> Binding<String> {
        Binding(
            get: { store.notes.first(where: { $0.id == id })?.title ?? fallback },
            set: { store.updateNoteTitle(id: id, title: $0) }
        )
    }

    private func contentBinding(for id: UUID, fallback: String) -> Binding<String> {
        Binding(
            get: { store.notes.first(where: { $0.id == id })?.content ?? fallback },
            set: { store.updateNoteContent(id: id, content: $0) }
        )
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 244)
            Rectangle()
                .fill(NotchPalette.separatorColor(for: contrast))
                .frame(width: 0.5)
            editorArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var sidebar: some View {
        let searchChrome = isSearchFocused || isSearchHovered || !searchQuery.isEmpty
        let searchShape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        return VStack(spacing: 0) {
            VStack(spacing: NotchSpace.xs) {
                HStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(searchChrome ? NotchPalette.textSecondary : NotchPalette.textTertiary)
                        TextField("搜索笔记", text: $searchQuery)
                            .textFieldStyle(.plain)
                            .font(NotchType.calloutRegular)
                            .foregroundStyle(NotchPalette.textPrimary)
                            .focused($isSearchFocused)
                        if !searchQuery.isEmpty {
                            Button {
                                searchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(NotchPalette.textTertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, NotchSpace.xs)
                    .frame(height: NotchTheme.controlHeight)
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
                    .onHover { isSearchHovered = $0 }
                    .iBeamCursor()

                    NotchIconButton(
                        systemName: "square.and.pencil",
                        tint: NotchPalette.textPrimary,
                        size: NotchTheme.controlHeight,
                        helpText: newNoteHelpText
                    ) {
                        searchQuery = ""
                        store.createNote(inCategory: selectedCategory.activeNamedCategory)
                        isSourceMode = false
                    }
                    .background(NotchPalette.surface1, in: searchShape)
                    .overlay(searchShape.strokeBorder(NotchPalette.borderColor(for: contrast), lineWidth: 0.75))
                }

                CategoryFilterBar(
                    store: store,
                    scope: .note,
                    selection: $selectedCategory
                )
            }
            .padding(.horizontal, NotchSpace.sm)
            .padding(.top, NotchSpace.sm)
            .padding(.bottom, NotchSpace.xs)

            Rectangle()
                .fill(NotchPalette.separatorColor(for: contrast))
                .frame(height: 0.5)

            // 使用 ScrollViewReader + 普通 VStack，防止新建笔记插入索引 0 时被顶出可视区
            ZStack(alignment: .bottom) {
                if filteredNotes.isEmpty {
                    NotchEmptyStateView(
                        symbolName: "doc.text",
                        message: emptyListMessage,
                        actionTitle: emptyListActionTitle,
                        action: handleEmptyListAction
                    )
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: NotchSpace.xxs) {
                                ForEach(filteredNotes) { note in
                                    NoteListRow(
                                        note: note,
                                        isSelected: store.selectedNoteID == note.id,
                                        showCategoryBadge: selectedCategory == .all,
                                        availableCategories: store.noteCategories,
                                        onSelect: { store.selectNote(id: note.id) },
                                        onAssignCategory: { cat in store.assignNoteCategory(id: note.id, category: cat) },
                                        onDelete: { store.deleteNote(id: note.id) }
                                    )
                                    .id(note.id)
                                }
                            }
                            .padding(.horizontal, NotchSpace.xs)
                            .padding(.top, NotchSpace.xs)
                            .padding(.bottom, NotchSpace.lg)
                        }
                        .onChange(of: store.notes.first?.id) { _, topID in
                            guard let topID else { return }
                            proxy.scrollTo(topID, anchor: .top)
                        }
                    }

                    LinearGradient(
                        colors: [NotchPalette.canvas.opacity(0.0), NotchPalette.canvas.opacity(0.92)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: NotchSpace.lg)
                    .allowsHitTesting(false)
                }
            }
        }
    }

    private var newNoteHelpText: String {
        if let cat = selectedCategory.activeNamedCategory {
            return "在「\(cat)」下新建笔记"
        }
        return "新建笔记"
    }

    private var emptyListMessage: String {
        if !searchQuery.isEmpty { return "没有匹配的笔记" }
        if let cat = selectedCategory.activeNamedCategory { return "「\(cat)」下还没有笔记" }
        if selectedCategory == .unassigned { return "没有未分类笔记" }
        return "还没有笔记"
    }

    private var emptyListActionTitle: String {
        if !searchQuery.isEmpty { return "清除搜索" }
        if selectedCategory == .unassigned { return "查看全部" }
        return "新建笔记"
    }

    private func handleEmptyListAction() {
        if !searchQuery.isEmpty {
            searchQuery = ""
        } else if selectedCategory == .unassigned {
            selectedCategory = .all
        } else {
            store.createNote(inCategory: selectedCategory.activeNamedCategory)
            isSourceMode = false
        }
    }

    @ViewBuilder
    private var editorArea: some View {
        if let note = selectedNote {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: NotchSpace.xs) {
                    VStack(alignment: .leading, spacing: 2) {
                        TextField("笔记标题", text: titleBinding(for: note.id, fallback: note.title))
                            .textFieldStyle(.plain)
                            .font(NotchType.title)
                            .foregroundStyle(NotchPalette.textPrimary)
                            .iBeamCursor()

                        Text("更新于 \(NotchFormatters.shortRelativeDate(note.updatedAt))")
                            .font(NotchType.caption)
                            .monospacedDigit()
                            .foregroundStyle(NotchPalette.textTertiary)
                    }

                    Spacer(minLength: NotchSpace.xs)

                    HStack(spacing: 6) {
                        CategoryPickerButton(
                            store: store,
                            scope: .note,
                            currentGroupName: note.groupName
                        ) { chosen in
                            store.assignNoteCategory(id: note.id, category: chosen)
                        }

                        NotchIconButton(
                            systemName: "sparkles",
                            tint: NotchPalette.warning,
                            size: NotchTheme.controlHeight,
                            helpText: "AI 智能命名与归类"
                        ) {
                            store.smartNameNote(id: note.id)
                        }
                        .opacity(isHeaderHovered ? 1.0 : 0.78)

                        NotchIconButton(
                            systemName: "chevron.left.forwardslash.chevron.right",
                            isSelected: isSourceMode,
                            size: NotchTheme.controlHeight,
                            helpText: isSourceMode ? "退出源码模式 (⌘/)" : "源码模式 (⌘/)"
                        ) {
                            isSourceMode.toggle()
                        }
                        .opacity(isHeaderHovered || isSourceMode ? 1.0 : 0.78)
                    }
                }
                .padding(.horizontal, NotchSpace.md)
                .padding(.vertical, 10)
                .onHover { hovering in
                    withAnimation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion)) {
                        isHeaderHovered = hovering
                    }
                }

                Rectangle()
                    .fill(NotchPalette.separatorColor(for: contrast))
                    .frame(height: 0.5)

                LiveMarkdownEditorView(
                    noteID: note.id,
                    text: contentBinding(for: note.id, fallback: note.content),
                    isSourceMode: $isSourceMode
                )
            }
        } else {
            NotchEmptyStateView(
                symbolName: "doc.text",
                message: "选择或新建一条笔记",
                actionTitle: "新建笔记",
                action: { store.createNote(inCategory: selectedCategory.activeNamedCategory) }
            )
        }
    }
}

private struct NoteListRow: View {
    let note: NoteItem
    let isSelected: Bool
    let showCategoryBadge: Bool
    let availableCategories: [String]
    let onSelect: () -> Void
    let onAssignCategory: (String?) -> Void
    let onDelete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        let activeCategory = ContentCategoryScope.normalizedCategoryName(note.groupName)

        HStack(spacing: NotchSpace.xs) {
            Capsule(style: .continuous)
                .fill(isSelected ? NotchPalette.accent : Color.clear)
                .frame(width: 2, height: 22)

            VStack(alignment: .leading, spacing: 3) {
                Text(note.title.isEmpty ? "未命名笔记" : note.title)
                    .font(isSelected ? NotchType.bodySemibold : NotchType.body)
                    .foregroundStyle(isSelected ? NotchPalette.textPrimary : NotchPalette.textPrimary.opacity(0.86))
                    .lineLimit(1)

                HStack(spacing: 5) {
                    if showCategoryBadge, let cat = activeCategory {
                        Text(cat)
                            .font(NotchType.captionMedium)
                            .foregroundStyle(NotchPalette.textSecondary)
                        Text("·")
                            .font(NotchType.caption)
                            .foregroundStyle(NotchPalette.textTertiary)
                    }
                    Text(NotchFormatters.shortRelativeDate(note.updatedAt))
                        .font(NotchType.caption)
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textTertiary)
                }
            }

            Spacer(minLength: NotchSpace.xxs)

            if isHovering {
                NotchIconButton(
                    systemName: "trash",
                    tint: NotchPalette.danger,
                    size: 24,
                    helpText: "删除笔记",
                    action: onDelete
                )
                .transition(.opacity)
            }
        }
        .padding(.leading, NotchSpace.xxs)
        .padding(.trailing, NotchSpace.xs)
        .padding(.vertical, NotchSpace.xs)
        .background(
            isSelected
                ? NotchPalette.surface2
                : (isHovering ? NotchPalette.hoverOverlay : Color.clear),
            in: shape
        )
        .contentShape(shape)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isHovering)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isSelected)
        .onTapGesture { onSelect() }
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
            Button("删除笔记", role: .destructive) { onDelete() }
        }
    }
}
