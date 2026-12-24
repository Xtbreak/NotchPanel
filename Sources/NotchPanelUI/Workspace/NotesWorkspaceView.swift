import NotchPanelCore
import SwiftUI

public struct NotesWorkspaceView: View {
    @Bindable public var store: AppStore

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var searchQuery = ""
    @ViewState private var isSourceMode = false
    @ViewState private var isSearchHovered = false
    @ViewState private var isHeaderHovered = false
    @FocusState private var isSearchFocused: Bool

    public init(store: AppStore) {
        self.store = store
    }

    private var filteredNotes: [NoteItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.notes }
        return store.notes.filter {
            $0.title.lowercased().contains(q)
                || $0.groupName.lowercased().contains(q)
                || $0.content.lowercased().contains(q)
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

    private func groupBinding(for id: UUID, fallback: String) -> Binding<String> {
        Binding(
            get: { store.notes.first(where: { $0.id == id })?.groupName ?? fallback },
            set: { store.updateNoteGroup(id: id, groupName: $0) }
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
                .frame(width: 240)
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
        return VStack(spacing: NotchSpace.xs) {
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
                    helpText: "新建笔记"
                ) {
                    searchQuery = ""
                    store.createNote()
                    isSourceMode = false
                }
                .background(NotchPalette.surface1, in: searchShape)
                .overlay(searchShape.strokeBorder(NotchPalette.borderColor(for: contrast), lineWidth: 0.75))
            }
            .padding(.horizontal, NotchSpace.sm)
            .padding(.top, NotchSpace.sm)

            // 使用 ScrollViewReader + 普通 VStack，防止新建笔记插入索引 0 时被顶出可视区
            ZStack(alignment: .bottom) {
                if filteredNotes.isEmpty {
                    NotchEmptyStateView(
                        symbolName: "doc.text",
                        message: searchQuery.isEmpty ? "还没有笔记" : "没有匹配的笔记",
                        actionTitle: searchQuery.isEmpty ? "新建笔记" : "清除搜索",
                        action: {
                            if searchQuery.isEmpty {
                                store.createNote()
                            } else {
                                searchQuery = ""
                            }
                        }
                    )
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: NotchSpace.xxs) {
                                ForEach(filteredNotes) { note in
                                    NoteListRow(
                                        note: note,
                                        isSelected: store.selectedNoteID == note.id,
                                        onSelect: { store.selectNote(id: note.id) },
                                        onDelete: { store.deleteNote(id: note.id) }
                                    )
                                    .id(note.id)
                                }
                            }
                            .padding(.horizontal, NotchSpace.xs)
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

    @ViewBuilder
    private var editorArea: some View {
        if let note = selectedNote {
            let groupShape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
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
                        TextField("分组", text: groupBinding(for: note.id, fallback: note.groupName))
                            .textFieldStyle(.plain)
                            .font(NotchType.captionMedium)
                            .foregroundStyle(NotchPalette.textSecondary)
                            .frame(width: 66, height: NotchTheme.controlHeight)
                            .padding(.horizontal, NotchSpace.xs)
                            .background(NotchPalette.surface1, in: groupShape)
                            .overlay(groupShape.strokeBorder(NotchPalette.borderColor(for: contrast), lineWidth: 0.75))
                            .iBeamCursor()

                        NotchIconButton(
                            systemName: "sparkles",
                            tint: NotchPalette.warning,
                            size: NotchTheme.controlHeight,
                            helpText: "AI 智能命名与分组"
                        ) {
                            store.smartNameNote(id: note.id)
                        }
                        .opacity(isHeaderHovered ? 1.0 : 0.72)

                        NotchIconButton(
                            systemName: "chevron.left.forwardslash.chevron.right",
                            isSelected: isSourceMode,
                            size: NotchTheme.controlHeight,
                            helpText: isSourceMode ? "退出源码模式 (⌘/)" : "源码模式 (⌘/)"
                        ) {
                            isSourceMode.toggle()
                        }
                        .opacity(isHeaderHovered || isSourceMode ? 1.0 : 0.72)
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
                action: { store.createNote() }
            )
        }
    }
}

private struct NoteListRow: View {
    let note: NoteItem
    let isSelected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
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
                    let group = note.groupName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !group.isEmpty && group != "默认" {
                        Text(group)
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
    }
}
