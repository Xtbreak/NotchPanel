import NotchPanelCore
import SwiftUI

/// 用未筛选列表的首项和条数判断新增，正文编辑不参与比较。
struct NotesArrival: Equatable {
    let firstID: UUID?
    let count: Int

    init(_ notes: [NoteItem]) {
        firstID = notes.first?.id
        count = notes.count
    }

    func shouldAnimate(after previous: Self?, visibleFirst: UUID?, reduceMotion: Bool) -> Bool {
        guard !reduceMotion, let previous, let firstID, firstID == visibleFirst else { return false }
        return count > previous.count && firstID != previous.firstID
    }
}

public struct NotesWorkspaceView: View {
    @Bindable public var store: AppStore

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var previousList: NotesArrival?
    @ViewState private var createdID: UUID?
    @ViewState private var searchQuery = ""
    @ViewState private var selectedCategory: CategoryFilterSelection = .all
    @ViewState private var isSourceMode = false
    @ViewState private var isSearchHovered = false
    @ViewState private var renamingID: UUID?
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
                .frame(width: 244)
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
        .onChange(of: store.isWorkspaceExpanded) { _, expanded in
            if !expanded { renamingID = nil }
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
        let prior = store.selectedNoteID
        store.createNote(inCategory: selectedCategory.activeNamedCategory)
        if !reduceMotion, store.selectedNoteID != prior { createdID = store.selectedNoteID }
        isSourceMode = false
        if store.selectedNoteID != prior { renamingID = store.selectedNoteID }
    }

    private func sidebar(notes: [NoteItem], categories: [String]) -> some View {
        let list = NotesArrival(store.notes)
        let animate = list.shouldAnimate(after: previousList, visibleFirst: notes.first?.id,
                                         reduceMotion: reduceMotion || !store.isWorkspaceExpanded)
        let rowStep = NotchTheme.sidebarRowHeight + NotchSpace.xxs
        let arrival: AnyTransition = .asymmetric(
            insertion: .offset(y: notes.count > 1 ? -rowStep : -5).combined(with: .opacity),
            removal: .identity
        )
        let searchChrome = isSearchFocused || isSearchHovered || !searchQuery.isEmpty
        let searchShape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        return VStack(spacing: 0) {
            VStack(spacing: NotchSpace.xs) {
                HStack(spacing: NotchSpace.xs) {
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(searchChrome ? NotchPalette.textSecondary : NotchPalette.textTertiary)
                        TextField("搜索笔记", text: $searchQuery)
                            .notchHelp("搜索笔记标题、分类或正文")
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
                            .notchHelp("清除搜索")
                            .notchFocusRing()
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: NotchTheme.controlHeight)
                    .background(
                        isSearchFocused ? NotchPalette.surface2 : NotchPalette.surface1,
                        in: searchShape
                    )
                    .overlay(
                        searchShape.strokeBorder(
                            isSearchFocused
                                ? NotchPalette.focusColor(for: contrast)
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
                        helpText: newNoteHelpText + " (⌘N)"
                    ) {
                        createNote()
                    }
                    .background(NotchPalette.surface1, in: searchShape)
                    .overlay(searchShape.strokeBorder(NotchPalette.borderColor(for: contrast), lineWidth: 0.75))
                    .keyboardShortcut("n", modifiers: .command)
                    .accessibilityLabel(newNoteHelpText)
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

            // 空列表也保留滚动容器，首条笔记和后续插入共用相同过渡。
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
                                onRename: {
                                    store.selectNote(id: note.id)
                                    renamingID = note.id
                                },
                                onAssignCategory: { cat in store.assignNoteCategory(id: note.id, category: cat) },
                                onDelete: { store.deleteNote(id: note.id) }
                            )
                            // 标题和日期整行移动。长列表从底部回顶时新行才挂载，补一次淡入。
                            .geometryGroup()
                            .opacity(note.id == createdID && !reduceMotion ? 0.25 : 1)
                            .onAppear {
                                guard note.id == createdID else { return }
                                withAnimation(reduceMotion ? nil : NotchMotion.layerChange) { createdID = nil }
                            }
                            .transition(note.id == list.firstID && !reduceMotion ? arrival : .identity)
                            .id(note.id)
                        }
                    }
                    .animation(animate ? NotchMotion.layerChange : nil, value: list)
                    .onChange(of: list, initial: true) { _, current in previousList = current }
                    .padding(NotchSpace.xs)
                    .id("notesTop")
                }
                .notchScroll()
                .overlay(alignment: .top) {
                    if notes.isEmpty {
                        Text(emptyListMessage)
                            .font(NotchType.calloutRegular)
                            .foregroundStyle(NotchPalette.textTertiary)
                            .multilineTextAlignment(.center)
                            .padding(NotchSpace.md)
                    }
                }
                .onChange(of: store.selectedNoteID, initial: true) { _, selectedID in
                    guard let selectedID else { return }
                    if selectedID == notes.first?.id {
                        proxy.scrollTo("notesTop", anchor: .top)
                    } else {
                        proxy.scrollTo(selectedID)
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
                    if renamingID == note.id {
                        NoteRenameControl(title: note.title) { title in
                            if let title { store.updateNoteTitle(id: note.id, title: title) }
                            if renamingID == note.id { renamingID = nil }
                        }
                        .id(note.id)
                    } else {
                        CategoryPickerButton(
                            store: store,
                            scope: .note,
                            currentGroupName: note.groupName
                        ) { chosen in
                            store.assignNoteCategory(id: note.id, category: chosen)
                        }

                        Spacer(minLength: NotchSpace.xs)

                        NotchIconButton(systemName: "pencil", helpText: "重命名笔记") {
                            renamingID = note.id
                        }
                        .accessibilityLabel("重命名笔记")
                    }

                    HStack(spacing: 6) {
                        NotchIconButton(
                            systemName: "folder",
                            tint: store.noteFiles?.failed.contains(note.id) == true ? NotchPalette.warning : nil,
                            size: NotchTheme.controlHeight,
                            helpText: "在访达中显示 Markdown 文件"
                        ) {
                            store.revealNoteInFinder(id: note.id)
                        }
                        .accessibilityLabel("在访达中显示笔记文件")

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
                .padding(.leading, NotchSpace.md)
                .padding(.trailing, NotchSpace.sm)
                .frame(height: NotchTheme.controlHeight + 2 * NotchSpace.sm)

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
    let onRename: () -> Void
    let onAssignCategory: (String?) -> Void
    let onDelete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovering = false

    var body: some View {
        let activeCategory = ContentCategoryScope.normalizedCategoryName(note.groupName)

        HStack(spacing: 2) {
            Button(action: onSelect) {
                HStack(spacing: NotchSpace.xs) {
                    VStack(alignment: .leading, spacing: NotchTheme.sidebarLineSpacing) {
                        Text(note.title.isEmpty ? "未命名笔记" : note.title)
                            .font(isSelected ? NotchType.bodySemibold : NotchType.body)
                            .foregroundStyle(NotchPalette.textPrimary)
                            .lineLimit(1)
                        CategoryDateLabel(category: showCategoryBadge ? activeCategory : nil, date: note.updatedAt)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: NotchTheme.sidebarRowHeight, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .notchFocusRing(radius: 12)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction(named: "重命名笔记") { onRename() }
            .accessibilityAction(named: "删除笔记") { onDelete() }
            .notchHelp([note.title, activeCategory].compactMap { $0 }.joined(separator: " · "))

            ZStack {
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
            .frame(width: 24, height: 24)
            .animation(reduceMotion ? nil : NotchMotion.fast, value: isHovering)
            .allowsHitTesting(isHovering)
        }
        .padding(.leading, 14)
        .padding(.trailing, NotchSpace.xs)
        .notchSelectionRow(selected: isSelected, hovered: isHovering)
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("重命名笔记", action: onRename)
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
