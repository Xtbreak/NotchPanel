import NotchPanelCore
import SwiftUI

public struct TodoWorkspaceView: View {
    @Bindable public var store: AppStore

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        // 只让四格内部的列表滚动，格高由顶栏下实际可用高度均分。
        VStack(spacing: NotchSpace.xs) {
            HStack(spacing: NotchSpace.xs) {
                quadrantView(for: .p0)
                quadrantView(for: .p1)
            }
            HStack(spacing: NotchSpace.xs) {
                quadrantView(for: .p2)
                quadrantView(for: .p3)
            }
        }
        .padding(NotchTheme.outerPadding)
    }

    private func quadrantView(for priority: TodoPriority) -> some View {
        let items = sortedItems(for: priority)
        return TodoQuadrantCard(
            priority: priority,
            draft: store.todoDrafts[priority, default: TodoComposerDraft()],
            categoryName: store.todoBoard.categoryName(for: priority),
            categoryNames: store.todoBoard.categoryNames,
            items: items,
            itemOrder: items.map(\.id),
            workspaceExpanded: store.isWorkspaceExpanded,
            onRenameCategory: { store.renameTodoCategory(priority, name: $0) },
            onAdd: { text, deadline in store.addTodo(priority: priority, text: text, deadline: deadline) },
            onToggleDone: { store.toggleTodoDone(id: $0) },
            onUpdate: { id, text, deadline in store.updateTodo(id: id, text: text, deadline: deadline) },
            onMove: { id, target in store.moveTodo(id: id, to: target) },
            onDelete: { store.deleteTodo(id: $0) },
            onClearDone: { store.clearDoneTodos(in: priority) },
            onDropTodo: { id in store.moveTodo(id: id, to: priority) }
        )
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
    }

    private func sortedItems(for priority: TodoPriority) -> [TodoItem] {
        store.todoBoard.items
            .filter { $0.priority == priority }
            .sorted { lhs, rhs in
                if lhs.isDone != rhs.isDone { return !lhs.isDone }
                switch (lhs.deadline, rhs.deadline) {
                case let (l?, r?) where l != r:
                    return l < r
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                default:
                    return lhs.createdAt > rhs.createdAt
                }
            }
    }
}

private struct TodoQuadrantCard: View {
    let priority: TodoPriority
    @Bindable var draft: TodoComposerDraft
    let categoryName: String
    let categoryNames: [TodoPriority: String]
    let items: [TodoItem]
    let itemOrder: [UUID]
    let workspaceExpanded: Bool
    let onRenameCategory: (String) -> Void
    let onAdd: (String, Date?) -> Void
    let onToggleDone: (UUID) -> Void
    let onUpdate: (UUID, String, Date?) -> Void
    let onMove: (UUID, TodoPriority) -> Void
    let onDelete: (UUID) -> Void
    let onClearDone: () -> Void
    let onDropTodo: (UUID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var draftCategory: String = ""
    @ViewState private var isEditingCategory = false
    @ViewState private var isCategoryHovered = false
    @ViewState private var confirmClear = false
    @ViewState private var isCardHovered = false
    @ViewState private var isInputHovered = false
    @ViewState private var isDeadlineButtonHovered = false
    @ViewState private var isTargeted = false
    @FocusState private var clearFocused: Bool
    @FocusState private var isCategoryFocused: Bool
    @FocusState private var isInputFocused: Bool

    private var accentColor: Color { NotchTheme.priorityColor(priority.rawValue) }

    private var showElevatedInputChrome: Bool {
        isInputFocused || isInputHovered || !draft.text.isEmpty
    }

    var body: some View {
        let doneCount = items.lazy.filter(\.isDone).count
        VStack(alignment: .leading, spacing: NotchSpace.xxs) {
            header(doneCount: doneCount)

            GeometryReader { viewport in
                // 紧凑高度下优先保留两条记录和各自的截止状态。
                let compact = viewport.size.height < 120 && items.count > 1
                ScrollView(.vertical) {
                    LazyVStack(spacing: compact ? 2 : 3) {
                        if items.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "checklist")
                                    .font(NotchType.body)
                                    .foregroundStyle(NotchPalette.textTertiary)
                                    .frame(width: 24)
                                    .accessibilityHidden(true)
                                Text("暂无待办")
                                    .font(NotchType.calloutRegular)
                                    .foregroundStyle(NotchPalette.textTertiary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 2)
                            .padding(.vertical, NotchSpace.xs)
                            .transition(.opacity)
                        } else {
                            ForEach(items) { item in
                                TodoRowView(
                                    item: item,
                                    compact: compact,
                                    accentColor: accentColor,
                                    categoryNames: categoryNames,
                                    onToggle: { onToggleDone(item.id) },
                                    onUpdate: { onUpdate(item.id, $0, $1) },
                                    onMove: { onMove(item.id, $0) },
                                    onDelete: { onDelete(item.id) }
                                )
                                .transition(.opacity)
                                .draggable(item.id.uuidString) {
                                    HStack(spacing: 6) {
                                        Circle().fill(accentColor).frame(width: 6, height: 6)
                                        Text(item.text)
                                            .font(NotchType.callout)
                                            .foregroundStyle(NotchPalette.textPrimary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .notchFloatingSurface(cornerRadius: NotchRadius.s, useMaterial: false)
                                }
                            }
                        }
                    }
                    .animation(reduceMotion ? nil : NotchMotion.fast, value: itemOrder)
                }
                .notchScroll()
            }

            quietAddBar
        }
        .padding(.horizontal, NotchSpace.sm)
        .padding(.vertical, NotchSpace.sm)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .obsidianCard(
            cornerRadius: NotchTheme.cardCornerRadius,
            isHovered: isCardHovered || isTargeted,
            isSelected: isTargeted
        )
        .overlay {
            RoundedRectangle(cornerRadius: NotchTheme.cardCornerRadius, style: .continuous)
                .strokeBorder(accentColor.opacity(isTargeted ? 0.62 : 0.0), lineWidth: 1.25)
                .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isTargeted)
        }
        .onHover { isCardHovered = $0 }
        .alert("清理「\(categoryName)」中已完成的 \(doneCount) 项待办？", isPresented: $confirmClear) {
            Button("取消", role: .cancel) {}
            Button("清理", role: .destructive) { onClearDone() }
        }
        .dropDestination(for: String.self) { dropped, _ in
            guard let first = dropped.first, let uuid = UUID(uuidString: first) else { return false }
            onDropTodo(uuid)
            return true
        } isTargeted: { targeted in
            isTargeted = targeted
        }
        .onAppear { draft.refreshDefault() }
        .onChange(of: workspaceExpanded) { _, expanded in
            if expanded { draft.refreshDefault() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            draft.refreshDefault()
        }
    }

    private func header(doneCount: Int) -> some View {
        let activeCount = items.count - doneCount
        return HStack(spacing: NotchSpace.xs) {
            Circle()
                .fill(accentColor)
                .frame(width: 6.5, height: 6.5)
                .padding(.trailing, 4)

            if isEditingCategory {
                VStack(alignment: .leading, spacing: 2) {
                    TextField("分类名称", text: $draftCategory)
                        .textFieldStyle(.plain)
                        .font(NotchType.headline)
                        .foregroundStyle(NotchPalette.textPrimary)
                        .focused($isCategoryFocused)
                        .iBeamCursor()
                        .onSubmit { commitCategoryRename() }
                        .onExitCommand { cancelCategoryRename() }
                        .onChange(of: isCategoryFocused) { _, focused in
                            if !focused && isEditingCategory {
                                commitCategoryRename()
                            }
                        }

                    Rectangle()
                        .fill(NotchPalette.accent)
                        .frame(height: 1.5)
                }
            } else {
                Button {
                    startCategoryRename()
                } label: {
                    HStack(spacing: NotchSpace.xxs) {
                        Text(categoryName)
                            .font(NotchType.headline)
                            .foregroundStyle(NotchPalette.textPrimary)
                            .lineLimit(1)

                        Image(systemName: "pencil")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(NotchPalette.textTertiary)
                            .opacity(isCategoryHovered || isCardHovered ? 1 : 0)
                    }
                    .frame(height: 22)
                    .background(
                        isCategoryHovered ? NotchPalette.hoverOverlay : Color.clear,
                        in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .notchFocusRing(radius: NotchRadius.xs)
                .onHover { isCategoryHovered = $0 }
                .accessibilityLabel("\(priority.rawValue) \(categoryName)，修改分类名称")
                .notchHelp("点击修改分类名称")
            }

            Spacer()

            if doneCount > 0 && !isEditingCategory {
                Button {
                    confirmClear = true
                } label: {
                    Text("清理 \(doneCount)")
                        .font(NotchType.captionMedium)
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textSecondary)
                        .padding(.horizontal, NotchSpace.xs)
                        .frame(height: 22)
                        .background(isCardHovered ? NotchPalette.hoverOverlay : Color.clear, in: RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous))
                }
                .buttonStyle(.plain)
                .notchFocusRing(radius: NotchRadius.s)
                .focused($clearFocused)
                .opacity(isCardHovered || clearFocused ? 1 : 0)
                .fixedSize()
                .transition(.opacity)
            }
            Text("\(activeCount)")
                .font(NotchType.captionMono)
                .monospacedDigit()
                .foregroundStyle(activeCount > 0 ? NotchPalette.textSecondary : NotchPalette.textTertiary)
                .accessibilityLabel("\(activeCount) 项未完成")
                .notchHelp("\(activeCount) 项未完成")
        }
        .padding(.horizontal, 2)
        .frame(height: 22)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isCardHovered)
    }

    /// 融入卡片底部的 28pt 新增输入栏
    private var quietAddBar: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        return HStack(spacing: 6) {
            HStack(spacing: 6) {
                TextField(
                    "为\(categoryName)添加待办",
                    text: $draft.text,
                    prompt: Text("添加待办，回车保存...")
                        .foregroundStyle(showElevatedInputChrome ? NotchPalette.textSecondary : NotchPalette.textTertiary)
                )
                .textFieldStyle(.plain)
                .font(NotchType.calloutRegular)
                .foregroundStyle(NotchPalette.textPrimary)
                .focused($isInputFocused)
                .onSubmit { draft.submit(add: onAdd) }
                .iBeamCursor()
                if !draft.text.isEmpty {
                    NotchIconButton(systemName: "plus", tint: accentColor, size: 22,
                                    helpText: "添加到\(categoryName)") { draft.submit(add: onAdd) }
                }
            }
            .padding(.horizontal, 10)
            .frame(height: NotchTheme.controlHeight)
            .background(
                isInputFocused ? NotchPalette.surface2 : (showElevatedInputChrome ? NotchPalette.hoverOverlay : NotchPalette.inset.opacity(0.65)),
                in: shape
            )
            .overlay(
                shape.strokeBorder(
                    isInputFocused
                        ? NotchPalette.accent.opacity(0.60)
                        : NotchPalette.borderColor(for: contrast, strong: isInputHovered),
                    lineWidth: isInputFocused ? 1.0 : 0.75
                )
            )
            .onHover { isInputHovered = $0 }

            TodoDateTrigger(deadline: draft.deadline) { picked in
                draft.chooseDeadline(picked)
            } label: { isOpen in
                Text(composerDeadlineLabel)
                    .font(NotchType.captionMono)
                    .monospacedDigit()
                    .foregroundStyle(
                        draft.hasCustomDeadline
                            ? NotchPalette.warning
                            : ((isDeadlineButtonHovered || isOpen) ? NotchPalette.textPrimary : NotchPalette.textSecondary)
                    )
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, NotchSpace.xs)
                    .frame(height: NotchTheme.controlHeight)
                    .background(
                        isDeadlineButtonHovered || isOpen ? NotchPalette.surface2 : NotchPalette.inset.opacity(0.65),
                        in: shape
                    )
                    .overlay(
                        shape.strokeBorder(
                            draft.hasCustomDeadline
                                ? NotchPalette.warning.opacity(0.36)
                                : NotchPalette.borderColor(for: contrast, strong: isDeadlineButtonHovered || isOpen),
                            lineWidth: 0.75
                        )
                    )
            }
            .onHover { isDeadlineButtonHovered = $0 }
            .notchHelp("设置截止时间")
        }
    }

    private var composerDeadlineLabel: String {
        guard let deadline = draft.deadline else { return "无截止" }
        let cal = Calendar.current
        let day = cal.component(.day, from: deadline)
        let hour = cal.component(.hour, from: deadline)
        let minute = cal.component(.minute, from: deadline)
        if cal.isDateInToday(deadline) {
            return String(format: "%d日 %02d:%02d", day, hour, minute)
        }
        let month = cal.component(.month, from: deadline)
        return String(format: "%d/%d %02d:%02d", month, day, hour, minute)
    }

    private func startCategoryRename() {
        draftCategory = categoryName
        isEditingCategory = true
        DispatchQueue.main.async { isCategoryFocused = true }
    }

    private func commitCategoryRename() {
        let trimmed = draftCategory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { onRenameCategory(trimmed) }
        isEditingCategory = false
        isCategoryFocused = false
    }

    private func cancelCategoryRename() {
        isEditingCategory = false
        isCategoryFocused = false
    }
}
