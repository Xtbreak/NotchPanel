import NotchPanelCore
import SwiftUI

public struct TodoWorkspaceView: View {
    @Bindable public var store: AppStore

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        // 固定 2×2 同步布局，确保四象限卡片在展开与收起动画中与外窗完全同步，零惰性滞后
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                quadrantView(for: .p0)
                quadrantView(for: .p1)
            }
            HStack(spacing: 10) {
                quadrantView(for: .p2)
                quadrantView(for: .p3)
            }
        }
        .padding(NotchTheme.outerPadding)
    }

    private func quadrantView(for priority: TodoPriority) -> some View {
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
        .frame(maxWidth: .infinity)
    }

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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var draftCategory: String = ""
    @ViewState private var isEditingCategory = false
    @ViewState private var isCategoryHovered = false
    @ViewState private var newItemText = ""
    @ViewState private var newItemDeadline: Date?
    @ViewState private var showingDeadlinePicker = false
    @ViewState private var isCardHovered = false
    @ViewState private var isInputHovered = false
    @ViewState private var isTargeted = false
    @ViewState private var editingItem: TodoItem?
    @FocusState private var isCategoryFocused: Bool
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

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 2) {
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
                    .strokeBorder(accentColor.opacity(0.50), lineWidth: 1)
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

    /// 分类标题单击即可编辑，回车或失焦自动保存
    private var header: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(accentColor.opacity(0.90))
                .frame(width: 6.5, height: 6.5)

            if isEditingCategory {
                TextField("分类名称", text: $draftCategory)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(NotchTheme.textPrimary)
                    .focused($isCategoryFocused)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(NotchTheme.surfaceHover, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
                    )
                    .onSubmit { commitCategoryRename() }
                    .onExitCommand { cancelCategoryRename() }
                    .onChange(of: isCategoryFocused) { _, focused in
                        if !focused && isEditingCategory {
                            commitCategoryRename()
                        }
                    }
            } else {
                Button {
                    startCategoryRename()
                } label: {
                    HStack(spacing: 4) {
                        Text(categoryName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(NotchTheme.textPrimary)
                            .lineLimit(1)

                        if isCategoryHovered || isCardHovered {
                            Image(systemName: "pencil")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(NotchTheme.textTertiary)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(
                        isCategoryHovered ? Color.white.opacity(0.06) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .onHover { isCategoryHovered = $0 }
                .help("点击修改分类名称")
            }

            Spacer()

            if doneCount > 0 && isCardHovered {
                Button {
                    onClearDone()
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

            Text("\(activeCount)")
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(activeCount > 0 ? NotchTheme.textSecondary : NotchTheme.textTertiary)
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 2)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isCardHovered)
    }

    private var quietAddBar: some View {
        VStack(spacing: 0) {
            if !showElevatedInputChrome {
                Rectangle()
                    .fill(Color.white.opacity(0.032))
                    .frame(height: 0.5)
                    .padding(.bottom, 4)
            }

            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(showElevatedInputChrome ? NotchTheme.textPrimary.opacity(0.78) : NotchTheme.textSecondary.opacity(0.75))

                TextField(
                    "",
                    text: $newItemText,
                    prompt: Text("添加待办")
                        .foregroundStyle(showElevatedInputChrome ? NotchTheme.textSecondary : NotchTheme.textSecondary.opacity(0.68))
                )
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(NotchTheme.textPrimary)
                .focused($isInputFocused)
                .onSubmit { submitNewItem() }
                .iBeamCursor()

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
                }
            }
            .padding(.horizontal, showElevatedInputChrome ? 8 : 4)
            .padding(.vertical, 5)
            .background {
                if showElevatedInputChrome {
                    RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                        .fill(NotchTheme.surfaceHover.opacity(0.85))
                        .overlay(
                            RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                                .strokeBorder(NotchTheme.cardSpecularStroke(highlighted: isInputFocused), lineWidth: 0.7)
                        )
                }
            }
        }
        .onHover { isInputHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: showElevatedInputChrome)
    }

    private func startCategoryRename() {
        draftCategory = categoryName
        isEditingCategory = true
        DispatchQueue.main.async {
            isCategoryFocused = true
        }
    }

    private func commitCategoryRename() {
        let trimmed = draftCategory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            onRenameCategory(trimmed)
        }
        isEditingCategory = false
        isCategoryFocused = false
    }

    private func cancelCategoryRename() {
        isEditingCategory = false
        isCategoryFocused = false
    }

    private func submitNewItem() {
        let trimmed = newItemText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onAdd(trimmed, newItemDeadline)
        newItemText = ""
        newItemDeadline = nil
    }
}
