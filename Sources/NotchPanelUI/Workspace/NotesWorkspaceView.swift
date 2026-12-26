import NotchPanelCore
import SwiftUI

public struct NotesWorkspaceView: View {
    @Bindable public var store: AppStore

    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var searchQuery = ""
    @ViewState private var selectedCategory: CategoryFilterSelection = .all
    @ViewState private var isSourceMode = false
    @ViewState private var isSearchHovered = false
    @ViewState private var isNewNoteHovered = false
    @FocusState private var isTitleFocused: Bool
    @FocusState private var isSearchFocused: Bool

    public init(store: AppStore) {
        self.store = store
    }

    private var filteredNotes: [NoteItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.notes.filter { note in
            guard selectedCategory.matches(groupName: note.groupName) else { return false }
            guard !q.isEmpty else { return true }
            return note.title.localizedCaseInsensitiveContains(q)
                || note.groupName.localizedCaseInsensitiveContains(q)
                || note.content.localizedCaseInsensitiveContains(q)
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
        let visibleNotes = filteredNotes
        let categories = store.noteCategories
        HStack(spacing: 0) {
            sidebar(notes: visibleNotes, categories: categories)
                .frame(width: 260)
                .notchSidebarSurface()
            Rectangle()
                .fill(NotchPalette.separatorColor(for: contrast))
                .frame(width: 1)
            editorArea
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: searchQuery) { _, _ in alignSelection(with: visibleNotes) }
        .onChange(of: selectedCategory) { _, _ in alignSelection(with: visibleNotes) }
        .onChange(of: store.selectedNoteID, initial: true) { _, _ in
            alignSelection(with: visibleNotes)
        }
        .onChange(of: selectedNote?.groupName) { _, _ in
            if selectedCategory != .all { alignSelection(with: visibleNotes) }
        }
    }

    private func alignSelection(with notes: [NoteItem]) {
        guard store.selectedTab == .notes else { return }
        if notes.contains(where: { $0.id == store.selectedNoteID }) { return }
        if let first = notes.first {
            store.selectNote(id: first.id)
        } else if store.selectedNoteID != nil {
            store.flushPendingNoteSaves()
            store.selectedNoteID = nil
        }
    }

    private func createNote() {
        searchQuery = ""
        store.createNote(inCategory: selectedCategory.activeNamedCategory)
        isSourceMode = false
        isTitleFocused = true
    }

    private func sidebar(notes: [NoteItem], categories: [String]) -> some View {
        let searchChrome = isSearchFocused || isSearchHovered || !searchQuery.isEmpty
        let searchShape = Capsule(style: .circular)
        return VStack(spacing: 0) {
            VStack(spacing: NotchSpace.xs) {
                HStack(spacing: NotchSpace.xs) {
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(searchChrome ? NotchPalette.textSecondary : NotchPalette.textTertiary)
                        TextField("搜索笔记", text: $searchQuery)
                            .textFieldStyle(.plain)
                            .font(NotchType.calloutRegular)
                            .foregroundStyle(NotchPalette.textPrimary)
                            .focused($isSearchFocused)
                            .onExitCommand {
                                if searchQuery.isEmpty { isSearchFocused = false } else { searchQuery = "" }
                            }
                            .onSubmit {
                                if let first = notes.first { store.selectNote(id: first.id) }
                            }
                        if !searchQuery.isEmpty {
                            Button {
                                searchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(NotchPalette.textSecondary)
                                    .frame(width: 22, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("清除搜索")
                            .notchFocusRing()
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(
                        isSearchFocused ? NotchPalette.inset : NotchPalette.inset.opacity(0.65),
                        in: searchShape
                    )
                    .overlay(
                        searchShape.strokeBorder(
                            isSearchFocused
                                ? NotchPalette.focusRing
                                : NotchPalette.borderColor(for: contrast, strong: isSearchHovered),
                            lineWidth: isSearchFocused ? 1.0 : 0.75
                        )
                    )
                    .onHover { isSearchHovered = $0 }
                    .iBeamCursor()

                    Button(action: createNote) {
                        NotchMedallion(symbol: "square.and.pencil", isSelected: true, size: 30)
                            .overlay {
                                if isNewNoteHovered { Circle().fill(NotchPalette.accent.opacity(0.23)) }
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(NotchPressStyle(scale: NotchMotion.iconPressScale))
                    .notchFocusRing(radius: 15)
                    .keyboardShortcut("n", modifiers: .command)
                    .accessibilityLabel(newNoteHelpText)
                    .help(newNoteHelpText + " (⌘N)")
                    .onHover { isNewNoteHovered = $0 }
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

            Group {
                if notes.isEmpty {
                    Text(emptyListMessage)
                        .font(NotchType.calloutRegular)
                        .foregroundStyle(NotchPalette.textTertiary)
                        .multilineTextAlignment(.center)
                        .padding(NotchSpace.md)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) {
                            LazyVStack(spacing: NotchSpace.xxs) {
                                ForEach(notes) { note in
                                    NoteListRow(
                                        note: note,
                                        isSelected: store.selectedNoteID == note.id,
                                        showCategoryBadge: selectedCategory == .all,
                                        availableCategories: categories,
                                        onSelect: { store.selectNote(id: note.id) },
                                        onAssignCategory: { cat in store.assignNoteCategory(id: note.id, category: cat) },
                                        onDelete: { store.deleteNote(id: note.id) }
                                    )
                                    .id(note.id)
                                }
                            }
                            .padding(NotchSpace.xs)
                        }
                        .notchScroll()
                        .onChange(of: store.selectedNoteID, initial: true) { _, selectedID in
                            guard let selectedID else { return }
                            proxy.scrollTo(selectedID, anchor: selectedID == notes.first?.id ? .top : nil)
                        }
                    }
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
            createNote()
        }
    }

    @ViewBuilder
    private var editorArea: some View {
        if let note = selectedNote {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: NotchSpace.xs) {
                    VStack(alignment: .leading, spacing: 5) {
                        TextField("笔记标题", text: titleBinding(for: note.id, fallback: note.title))
                            .textFieldStyle(.plain)
                            .focused($isTitleFocused)
                            .font(NotchType.title)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(note.title)
                            .overlay(alignment: .bottom) {
                                Rectangle().fill(isTitleFocused ? NotchPalette.accent : Color.clear)
                                    .frame(height: 1).offset(y: 2)
                            }
                            .foregroundStyle(NotchPalette.textPrimary)
                            .iBeamCursor()

                        Text("更新于 \(NotchFormatters.shortRelativeDate(note.updatedAt))")
                            .lineLimit(1)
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
                            isLoading: store.noteNamingTasks[note.id] != nil,
                            tint: NotchPalette.warning,
                            size: NotchTheme.controlHeight,
                            helpText: "AI 智能命名与归类"
                        ) {
                            store.smartNameNote(id: note.id)
                        }

                        NotchIconButton(
                            systemName: "chevron.left.forwardslash.chevron.right",
                            isSelected: isSourceMode,
                            size: NotchTheme.controlHeight,
                            helpText: isSourceMode ? "退出源码模式 (⌘/)" : "源码模式 (⌘/)"
                        ) {
                            isSourceMode.toggle()
                        }
                    }
                }
                .padding(.leading, NotchSpace.lg)
                .padding(.trailing, NotchSpace.sm)
                .padding(.vertical, 11)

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
                symbolName: "square.and.pencil",
                message: searchQuery.isEmpty ? "选择或新建一条笔记" : "换个关键词试试",
                actionTitle: emptyListActionTitle,
                action: handleEmptyListAction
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
        let activeCategory = ContentCategoryScope.normalizedCategoryName(note.groupName)

        HStack(spacing: 2) {
            Button(action: onSelect) {
                HStack(spacing: NotchSpace.xs) {
                    NotchMedallion(symbol: "doc.text", isSelected: isSelected)
                    VStack(alignment: .leading, spacing: NotchTheme.sidebarLineSpacing) {
                        Text(note.title.isEmpty ? "未命名笔记" : note.title)
                            .font(isSelected ? NotchType.bodySemibold : NotchType.body)
                            .foregroundStyle(NotchPalette.textPrimary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            if showCategoryBadge, let cat = activeCategory {
                                Text(cat)
                                    .font(NotchType.captionMedium)
                                    .foregroundStyle(NotchPalette.textSecondary)
                                    .lineLimit(1)
                                Text("·").foregroundStyle(NotchPalette.textSecondary)
                            }
                            Text(NotchFormatters.shortRelativeDate(note.updatedAt))
                                .font(NotchType.caption)
                                .monospacedDigit()
                                .foregroundStyle(NotchPalette.textSecondary)
                                .fixedSize()
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: NotchTheme.sidebarRowHeight, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .notchFocusRing(radius: 12)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction(named: "删除笔记") { onDelete() }
            .help(note.title)

            ZStack {
                if isHovering || isSelected {
                    NotchIconButton(
                        systemName: "trash",
                        tint: isHovering ? NotchPalette.danger : NotchPalette.textTertiary,
                        size: 24,
                        helpText: "删除笔记",
                        action: onDelete
                    )
                    .transition(.opacity)
                }
            }
            .frame(width: 24, height: 24)
            .animation(reduceMotion ? nil : NotchMotion.fast, value: isHovering || isSelected)
            .allowsHitTesting(isHovering || isSelected)
        }
        .padding(.horizontal, 10)
        .notchSelectionRow(selected: isSelected, hovered: isHovering)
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
