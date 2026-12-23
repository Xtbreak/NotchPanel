import NotchPanelCore
import SwiftUI

public struct NotesWorkspaceView: View {
    @Bindable public var store: AppStore

    @ViewState private var searchQuery = ""
    @ViewState private var isSourceMode = false
    @ViewState private var isSearchHovered = false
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
                .frame(width: 234)
            Rectangle()
                .fill(NotchTheme.subtleBorder)
                .frame(width: 0.5)
            editorArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var sidebar: some View {
        let searchChrome = isSearchFocused || isSearchHovered || !searchQuery.isEmpty
        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5))
                        .foregroundStyle(searchChrome ? NotchTheme.textSecondary : NotchTheme.textTertiary)
                    TextField("搜索笔记", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(NotchTheme.textPrimary)
                        .focused($isSearchFocused)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    searchChrome ? NotchTheme.surfaceHover : NotchTheme.surfaceGraphite.opacity(0.75),
                    in: RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                        .strokeBorder(NotchTheme.cardSpecularStroke(highlighted: isSearchFocused), lineWidth: 0.65)
                )
                .onHover { isSearchHovered = $0 }
                .iBeamCursor()

                Button {
                    searchQuery = ""
                    store.createNote()
                    isSourceMode = false
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 11.5))
                        .foregroundStyle(NotchTheme.textPrimary)
                        .frame(width: 26, height: 26)
                        .background(NotchTheme.surfaceGraphite, in: RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                                .strokeBorder(NotchTheme.cardSpecularStroke(), lineWidth: 0.65)
                        )
                }
                .buttonStyle(.plain)
                .help("新建笔记")
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)

            // 使用 ScrollViewReader + 普通 VStack，修复新建笔记在索引 0 插入时被推到首行上方消失的 bug
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 3) {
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
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
                }
                .onChange(of: store.notes.first?.id) { _, topID in
                    guard let topID else { return }
                    proxy.scrollTo(topID, anchor: .top)
                }
            }
        }
    }

    @ViewBuilder
    private var editorArea: some View {
        if let note = selectedNote {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    TextField("笔记标题", text: titleBinding(for: note.id, fallback: note.title))
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(NotchTheme.textPrimary)

                    TextField("分组", text: groupBinding(for: note.id, fallback: note.groupName))
                        .textFieldStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(NotchTheme.textSecondary)
                        .frame(width: 58, height: 24)
                        .padding(.horizontal, 8)
                        .background(NotchTheme.surfaceGraphite, in: Capsule())
                        .overlay(Capsule().strokeBorder(NotchTheme.subtleBorder, lineWidth: 0.6))

                    Button {
                        store.smartNameNote(id: note.id)
                    } label: {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10.5))
                            .foregroundStyle(NotchTheme.warningAmber)
                            .frame(width: 24, height: 24)
                            .background(NotchTheme.surfaceGraphite, in: Circle())
                            .overlay(Circle().strokeBorder(NotchTheme.subtleBorder, lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .help("AI 智能命名与分组")

                    Button {
                        isSourceMode.toggle()
                    } label: {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(isSourceMode ? NotchTheme.controlAccent : NotchTheme.textSecondary)
                            .frame(width: 24, height: 24)
                            .background(
                                isSourceMode ? NotchTheme.controlAccent.opacity(0.15) : NotchTheme.surfaceGraphite,
                                in: Circle()
                            )
                            .overlay(
                                Circle().strokeBorder(
                                    isSourceMode ? NotchTheme.controlAccent.opacity(0.35) : NotchTheme.subtleBorder,
                                    lineWidth: 0.6
                                )
                            )
                    }
                    .buttonStyle(.plain)
                    .help(isSourceMode ? "退出源码模式 (⌘/)" : "源码模式 (⌘/)")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Rectangle()
                    .fill(NotchTheme.subtleBorder)
                    .frame(height: 0.5)

                LiveMarkdownEditorView(
                    noteID: note.id,
                    text: contentBinding(for: note.id, fallback: note.content),
                    isSourceMode: $isSourceMode
                )
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "doc.text")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(NotchTheme.textTertiary)
                Text("选择或新建笔记")
                    .font(.system(size: 12))
                    .foregroundStyle(NotchTheme.textSecondary)
                Button("新建笔记") { store.createNote() }
                    .buttonStyle(NotchPillButtonStyle(prominent: true))
            }
        }
    }
}

private struct NoteListRow: View {
    let note: NoteItem
    let isSelected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    @ViewState private var isHovering = false

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                Text(note.title.isEmpty ? "未命名笔记" : note.title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? NotchTheme.textPrimary : NotchTheme.textPrimary.opacity(0.84))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    let group = note.groupName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !group.isEmpty && group != "默认" {
                        Text(group)
                            .font(.system(size: 9.5))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
                    Text(NotchFormatters.shortRelativeDate(note.updatedAt))
                        .font(.system(size: 9.5))
                        .monospacedDigit()
                        .foregroundStyle(NotchTheme.textTertiary)
                }
            }
            Spacer()
            if isHovering {
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                        .foregroundStyle(NotchTheme.criticalCoral.opacity(0.85))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            isSelected
                ? NotchTheme.surfaceGraphite
                : (isHovering ? Color.white.opacity(0.035) : Color.clear),
            in: RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
        )
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                    .strokeBorder(NotchTheme.cardSpecularStroke(), lineWidth: 0.65)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
        .onHover { isHovering = $0 }
    }
}
