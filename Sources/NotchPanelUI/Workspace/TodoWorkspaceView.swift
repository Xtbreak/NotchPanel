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
                    items: sortedItems(for: priority),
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
        .padding(NotchTheme.outerPadding)
    }

    /// 未完成待办置前为主角，已完成项柔和沉底
    private func sortedItems(for priority: TodoPriority) -> [TodoItem] {
        store.todoBoard.items
            .filter { $0.priority == priority }
            .sorted { lhs, rhs in
                if lhs.isDone != rhs.isDone { return !lhs.isDone }
                return lhs.createdAt > rhs.createdAt
            }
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
    @ViewState private var isCardHovered = false
    @ViewState private var isInputHovered = false
    @ViewState private var isTargeted = false
    @ViewState private var editingItem: TodoItem?
    @FocusState private var isInputFocused: Bool

    private var activeCount: Int { items.filter { !$0.isDone }.count }
    private var doneCount: Int { items.filter(\.isDone).count }
    private var accentColor: Color { NotchTheme.priorityColor(priority.rawValue) }

    private var showElevatedInputChrome: Bool {
        isInputFocused || isInputHovered || !newItemText.isEmpty || newItemDeadline != nil || showingDeadlinePicker
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header

            ScrollView {
                LazyVStack(spacing: 2) {
                    if items.isEmpty {
                        Text("暂无待办")
                            .font(.system(size: 11.5))
                            .foregroundStyle(NotchTheme.textTertiary.opacity(0.75))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 10)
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

            quietAddBar
        }
        .padding(NotchTheme.cardPadding)
        .frame(height: 199)
        .obsidianCard(
            cornerRadius: NotchTheme.cardCornerRadius,
            isHovered: isCardHovered || isTargeted,
            isSelected: isTargeted,
            accentGlow: accentColor
        )
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: NotchTheme.cardCornerRadius, style: .continuous)
                    .strokeBorder(accentColor.opacity(0.55), lineWidth: 1)
            }
        }
        .onHover { isCardHovered = $0 }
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
        HStack(spacing: 7) {
            Circle()
                .fill(accentColor.opacity(0.92))
                .frame(width: 6.5, height: 6.5)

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

            if doneCount > 0 && isCardHovered {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        onClearDone()
                    }
                } label: {
                    Text("清理 \(doneCount)")
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(NotchTheme.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }

            // 克制无底色等宽数字计数
            Text("\(activeCount)")
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(activeCount > 0 ? NotchTheme.textSecondary : NotchTheme.textTertiary)
        }
        .padding(.horizontal, 3)
        .padding(.bottom, 2)
        .animation(.easeOut(duration: 0.15), value: isCardHovered)
    }

    /// 降噪隐形底部输入条：默认透明极轻，悬停或聚焦时浮现玻璃框与截止时间按钮
    private var quietAddBar: some View {
        VStack(spacing: 0) {
            if !showElevatedInputChrome {
                Rectangle()
                    .fill(Color.white.opacity(0.045))
                    .frame(height: 0.5)
                    .padding(.bottom, 4)
            }

            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(showElevatedInputChrome ? NotchTheme.textSecondary : NotchTheme.textTertiary.opacity(0.6))

                TextField(
                    "",
                    text: $newItemText,
                    prompt: Text("添加待办")
                        .foregroundStyle(showElevatedInputChrome ? NotchTheme.textTertiary : NotchTheme.textTertiary.opacity(0.55))
                )
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(NotchTheme.textPrimary)
                .focused($isInputFocused)
                .onSubmit { submitNewItem() }

                if showElevatedInputChrome {
                    Button {
                        showingDeadlinePicker.toggle()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: newItemDeadline == nil ? "calendar" : "calendar.badge.clock")
                                .font(.system(size: 11))
                            if let d = newItemDeadline {
                                Text(NotchFormatters.shortRelativeDate(d))
                                    .font(.system(size: 10))
                                    .monospacedDigit()
                            }
                        }
                        .foregroundStyle(newItemDeadline == nil ? NotchTheme.textSecondary : NotchTheme.warningAmber)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showingDeadlinePicker) {
                        DeadlinePickerPopover(deadline: $newItemDeadline) {
                            showingDeadlinePicker = false
                        }
                    }
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, showElevatedInputChrome ? 8 : 4)
            .padding(.vertical, 5)
            .background {
                if showElevatedInputChrome {
                    RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                        .fill(Color.white.opacity(0.055))
                        .overlay(
                            RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                                .strokeBorder(NotchTheme.cardSpecularStroke(highlighted: isInputFocused), lineWidth: 0.7)
                        )
                }
            }
        }
        .onHover { isInputHovered = $0 }
        .animation(.easeOut(duration: 0.16), value: showElevatedInputChrome)
    }

    private func submitNewItem() {
        let trimmed = newItemText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
            onAdd(trimmed, newItemDeadline)
        }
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
    @ViewState private var checkScale: CGFloat = 1.0

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.52)) {
                    checkScale = 1.22
                }
                onToggle()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.72)) {
                        checkScale = 1.0
                    }
                }
            } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13.5, weight: .light))
                    .foregroundStyle(item.isDone ? NotchTheme.completedCheckMuted : Color.white.opacity(0.32))
                    .scaleEffect(checkScale)
            }
            .buttonStyle(.plain)
            .padding(.top, 1.5)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(item.text)
                    .font(.system(size: 12.2, weight: item.isDone ? .regular : .regular))
                    .foregroundStyle(item.isDone ? NotchTheme.textCompleted : NotchTheme.textPrimary)
                    .strikethrough(item.isDone, color: NotchTheme.textCompleted)
                    .lineLimit(2)

                if let deadline = item.deadline {
                    let overdue = !item.isDone && deadline < Date()
                    Text(NotchFormatters.shortRelativeDate(deadline))
                        .font(.system(size: 10.2, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(
                            item.isDone
                                ? NotchTheme.textCompleted
                                : (overdue ? NotchTheme.criticalCoral : NotchTheme.textTertiary)
                        )
                }
            }

            Spacer(minLength: 4)

            if isHovering {
                HStack(spacing: 5) {
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .font(.system(size: 10))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
                    .buttonStyle(.plain)

                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 10))
                            .foregroundStyle(NotchTheme.criticalCoral.opacity(0.82))
                    }
                    .buttonStyle(.plain)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4.5)
        .background(
            isHovering ? Color.white.opacity(0.05) : Color.clear,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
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
