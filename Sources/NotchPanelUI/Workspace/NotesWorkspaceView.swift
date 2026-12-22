import NotchPanelCore
import SwiftUI

public struct NotesWorkspaceView: View {
    @Bindable public var store: AppStore

    @ViewState private var searchQuery = ""
    @ViewState private var isPreviewMode = false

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

    private var selectedNoteBinding: Binding<NoteItem>? {
        guard let selectedID = store.selectedNoteID,
              let current = store.notes.first(where: { $0.id == selectedID }) else {
            return nil
        }
        return Binding(
            get: { store.notes.first(where: { $0.id == selectedID }) ?? current },
            set: { store.updateNote($0) }
        )
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 228)
            Divider().overlay(NotchTheme.subtleBorder)
            editorArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var sidebar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(NotchTheme.textTertiary)
                    TextField("搜索笔记", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                Button {
                    store.createNote()
                    isPreviewMode = false
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 12.5))
                        .foregroundStyle(NotchTheme.textPrimary)
                        .frame(width: 26, height: 26)
                        .background(NotchTheme.cardSurfaceSelected, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("新建笔记")
            }
            .padding(.horizontal, 8)
            .padding(.top, 9)

            ScrollView {
                LazyVStack(spacing: 5) {
                    ForEach(filteredNotes) { note in
                        NoteListRow(
                            note: note,
                            isSelected: store.selectedNoteID == note.id,
                            onSelect: { store.selectedNoteID = note.id },
                            onDelete: { store.deleteNote(id: note.id) }
                        )
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
        }
    }

    @ViewBuilder
    private var editorArea: some View {
        if let binding = selectedNoteBinding {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    TextField("笔记标题", text: binding.title)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(NotchTheme.textPrimary)

                    TextField("分组", text: binding.groupName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(NotchTheme.quotaNormal)
                        .frame(width: 66)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(NotchTheme.quotaNormal.opacity(0.12), in: Capsule())

                    Button {
                        store.smartNameNote(id: binding.wrappedValue.id)
                    } label: {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5))
                            .foregroundStyle(NotchTheme.warningAmber)
                            .frame(width: 24, height: 24)
                            .background(NotchTheme.cardSurface, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("AI 智能命名与分组")

                    Picker("", selection: $isPreviewMode) {
                        Text("编辑").tag(false)
                        Text("预览").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 100)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                Divider().overlay(NotchTheme.subtleBorder)

                if isPreviewMode {
                    NativeMarkdownPreviewView(markdown: binding.wrappedValue.content)
                } else {
                    NativeMarkdownTextView(text: binding.content)
                }
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "doc.text")
                    .font(.system(size: 26))
                    .foregroundStyle(NotchTheme.textTertiary)
                Text("选择或新建一篇纯原生 Markdown 笔记")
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
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(NotchTheme.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Text(note.groupName)
                        .font(.system(size: 9.5))
                        .foregroundStyle(NotchTheme.quotaNormal)
                    Text(Self.formatDate(note.updatedAt))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(NotchTheme.textTertiary)
                }
            }
            Spacer()
            if isHovering {
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                        .foregroundStyle(NotchTheme.criticalCoral)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            isSelected ? NotchTheme.cardSurfaceSelected : (isHovering ? NotchTheme.cardSurfaceHover : NotchTheme.cardSurface),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
        .onHover { isHovering = $0 }
    }

    private static func formatDate(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "MM-dd HH:mm"
        return fmt.string(from: date)
    }
}
