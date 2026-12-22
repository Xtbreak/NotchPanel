import NotchPanelCore
import SwiftUI

public struct TodoWorkspaceView: View {
    @Bindable public var store: AppStore

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10),
        ]
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(TodoPriority.allCases) { priority in
                TodoQuadrantCard(
                    priority: priority,
                    categoryName: store.todoBoard.categoryName(for: priority),
                    items: store.todoBoard.items.filter { $0.priority == priority },
                    onRenameCategory: { store.renameTodoCategory(priority, name: $0) },
                    onAdd: { text, deadline in store.addTodo(priority: priority, text: text, deadline: deadline) },
                    onToggleDone: { store.toggleTodoDone(id: $0) },
                    onUpdate: { id, text, deadline in store.updateTodo(id: id, text: text, deadline: deadline) },
                    onDelete: { store.deleteTodo(id: $0) },
                    onClearDone: { store.clearDoneTodos(in: priority) },
                    onDropTodo: { id in store.moveTodo(id: id, to: priority) }
                )
            }
        }
        .padding(12)
    }
}

private struct TodoQuadrantCard: View {
    let priority: TodoPriority
    let categoryName: String
    let items: [TodoItem]
    let onRenameCategory: (String) -> Void
    let onAdd: (String, Date?) -> Void
    let onToggleDone: (UUID) -> Void
    let onUpdate: (UUID, String, Date?) -> Void
    let onDelete: (UUID) -> Void
    let onClearDone: () -> Void
    let onDropTodo: (UUID) -> Void

    @ViewState private var draftCategory: String = ""
    @ViewState private var isEditingCategory = false
    @ViewState private var newItemText = ""
    @ViewState private var newItemDeadline: Date?
    @ViewState private var showingDeadlinePicker = false
    @ViewState private var isTargeted = false
    @ViewState private var editingItem: TodoItem?

    private var activeCount: Int { items.filter { !$0.isDone }.count }
    private var doneCount: Int { items.filter(\.isDone).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header

            ScrollView {
                LazyVStack(spacing: 4) {
                    if items.isEmpty {
                        Text("暂无待办")
                            .font(.system(size: 11.5))
                            .foregroundStyle(NotchTheme.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(items) { item in
                            TodoRowView(
                                item: item,
                                onToggle: { onToggleDone(item.id) },
                                onEdit: { editingItem = item },
                                onDelete: { onDelete(item.id) }
                            )
                            .draggable(item.id.uuidString)
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)

            quickAddBar
        }
        .padding(10)
        .frame(height: 192)
        .background(
            isTargeted ? NotchTheme.cardSurfaceSelected : NotchTheme.cardSurface,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isTargeted ? NotchTheme.priorityColor(priority.rawValue).opacity(0.65) : NotchTheme.subtleBorder,
                    lineWidth: 1
                )
        }
        .dropDestination(for: String.self) { dropped, _ in
            guard let first = dropped.first, let uuid = UUID(uuidString: first) else { return false }
            onDropTodo(uuid)
            return true
        } isTargeted: { targeted in
            isTargeted = targeted
        }
        .popover(item: $editingItem) { item in
            TodoItemEditorPopover(item: item) { updatedText, updatedDeadline in
                onUpdate(item.id, updatedText, updatedDeadline)
                editingItem = nil
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(NotchTheme.priorityColor(priority.rawValue))
                .frame(width: 7, height: 7)

            if isEditingCategory {
                TextField("分类名称", text: $draftCategory)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(NotchTheme.textPrimary)
                    .onSubmit {
                        onRenameCategory(draftCategory)
                        isEditingCategory = false
                    }
            } else {
                Text(categoryName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(NotchTheme.textPrimary)
                    .onTapGesture(count: 2) {
                        draftCategory = categoryName
                        isEditingCategory = true
                    }
                    .help("双击修改象限名称")
            }

            Spacer()

            if doneCount > 0 {
                Button("清理(\(doneCount))") {
                    onClearDone()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5))
                .foregroundStyle(NotchTheme.textTertiary)
            }

            Text("\(activeCount)")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(NotchTheme.textSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Color.white.opacity(0.08), in: Capsule())
        }
    }

    private var quickAddBar: some View {
        HStack(spacing: 6) {
            TextField("添加待办，回车保存...", text: $newItemText)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(NotchTheme.textPrimary)
                .onSubmit { submitNewItem() }

            Button {
                showingDeadlinePicker.toggle()
            } label: {
                Image(systemName: newItemDeadline == nil ? "calendar.badge.plus" : "calendar.badge.clock")
                    .font(.system(size: 11.5))
                    .foregroundStyle(newItemDeadline == nil ? NotchTheme.textTertiary : NotchTheme.warningAmber)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showingDeadlinePicker) {
                DeadlinePickerPopover(deadline: $newItemDeadline) {
                    showingDeadlinePicker = false
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(NotchTheme.subtleBorder, lineWidth: 1)
        )
    }

    private func submitNewItem() {
        let trimmed = newItemText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onAdd(trimmed, newItemDeadline)
        newItemText = ""
        newItemDeadline = nil
    }
}

private struct TodoRowView: View {
    let item: TodoItem
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @ViewState private var isHovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Button(action: onToggle) {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(item.isDone ? NotchTheme.contextNormal : NotchTheme.textTertiary)
            }
            .buttonStyle(.plain)
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.text)
                    .font(.system(size: 12))
                    .foregroundStyle(item.isDone ? NotchTheme.textTertiary : NotchTheme.textPrimary)
                    .strikethrough(item.isDone)
                    .lineLimit(2)

                if let deadline = item.deadline {
                    let overdue = !item.isDone && deadline < Date()
                    Text(Self.formatDeadline(deadline))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(overdue ? NotchTheme.criticalCoral : NotchTheme.textTertiary)
                }
            }

            Spacer(minLength: 4)

            if isHovering {
                HStack(spacing: 4) {
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .font(.system(size: 10))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
                    .buttonStyle(.plain)

                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 10))
                            .foregroundStyle(NotchTheme.criticalCoral.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(isHovering ? NotchTheme.cardSurfaceHover : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onHover { isHovering = $0 }
    }

    private static func formatDeadline(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "MM-dd HH:mm"
        return fmt.string(from: date)
    }
}

private struct DeadlinePickerPopover: View {
    @Binding var deadline: Date?
    let onClose: () -> Void
    @ViewState private var draftDate: Date = Date().addingTimeInterval(3600)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("设置截止提醒")
                .font(.system(size: 12, weight: .semibold))
            DatePicker("", selection: $draftDate, displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
                .datePickerStyle(.compact)
            HStack {
                Button("清除") {
                    deadline = nil
                    onClose()
                }
                Spacer()
                Button("确定") {
                    deadline = draftDate
                    onClose()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .frame(width: 240)
        .onAppear {
            if let existing = deadline { draftDate = existing }
        }
    }
}

private struct TodoItemEditorPopover: View {
    let item: TodoItem
    let onSave: (String, Date?) -> Void
    @ViewState private var text: String
    @ViewState private var hasDeadline: Bool
    @ViewState private var deadlineDate: Date

    init(item: TodoItem, onSave: @escaping (String, Date?) -> Void) {
        self.item = item
        self.onSave = onSave
        _text = ViewState(initialValue: item.text)
        _hasDeadline = ViewState(initialValue: item.deadline != nil)
        _deadlineDate = ViewState(initialValue: item.deadline ?? Date().addingTimeInterval(3600))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("编辑待办")
                .font(.system(size: 12, weight: .semibold))
            TextField("待办内容", text: $text)
                .textFieldStyle(.roundedBorder)
            Toggle("启用到期提醒", isOn: $hasDeadline)
                .font(.system(size: 11.5))
            if hasDeadline {
                DatePicker("", selection: $deadlineDate, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
            }
            HStack {
                Spacer()
                Button("保存") {
                    onSave(text, hasDeadline ? deadlineDate : nil)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .frame(width: 260)
    }
}
