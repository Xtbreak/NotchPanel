import NotchPanelCore
import SwiftUI

public struct TodoWorkspaceView: View {
    @Bindable public var store: AppStore

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        // 固定 2×2 同步布局，确保四象限卡片在展开与收起动画中与外窗完全同步，零惰性滞后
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
        TodoQuadrantCard(
            priority: priority,
            categoryName: store.todoBoard.categoryName(for: priority),
            categoryNames: store.todoBoard.categoryNames,
            items: sortedItems(for: priority),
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
        .frame(maxWidth: .infinity)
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
    let categoryName: String
    let categoryNames: [TodoPriority: String]
    let items: [TodoItem]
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
    @ViewState private var newItemText = ""
    @ViewState private var newItemDeadline: Date? = TodoItem.defaultDeadline()
    @ViewState private var hasCustomDeadline = false
    @ViewState private var defaultDayKey: String = Self.dayKey(for: Date())
    @ViewState private var isCardHovered = false
    @ViewState private var isInputHovered = false
    @ViewState private var isDeadlineButtonHovered = false
    @ViewState private var isTargeted = false
    @FocusState private var isCategoryFocused: Bool
    @FocusState private var isInputFocused: Bool

    private var activeCount: Int { items.filter { !$0.isDone }.count }
    private var doneCount: Int { items.filter(\.isDone).count }
    private var accentColor: Color { NotchTheme.priorityColor(priority.rawValue) }

    private var showElevatedInputChrome: Bool {
        isInputFocused || isInputHovered || !newItemText.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 2) {
                    if items.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "checklist")
                                .font(.system(size: 13, weight: .light))
                                .foregroundStyle(NotchPalette.textTertiary)
                            Text("暂无待办")
                                .font(NotchType.calloutRegular)
                                .foregroundStyle(NotchPalette.textTertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, NotchSpace.xs)
                        .padding(.vertical, NotchSpace.sm)
                        .transition(.opacity)
                    } else {
                        ForEach(items) { item in
                            TodoRowView(
                                item: item,
                                accentColor: accentColor,
                                categoryNames: categoryNames,
                                onToggle: {
                                    withAnimation(NotchMotion.resolve(NotchMotion.base, reduceMotion: reduceMotion)) {
                                        onToggleDone(item.id)
                                    }
                                },
                                onUpdate: { text, deadline in
                                    withAnimation(NotchMotion.resolve(NotchMotion.base, reduceMotion: reduceMotion)) {
                                        onUpdate(item.id, text, deadline)
                                    }
                                },
                                onMove: { target in
                                    withAnimation(NotchMotion.resolve(NotchMotion.base, reduceMotion: reduceMotion)) {
                                        onMove(item.id, target)
                                    }
                                },
                                onDelete: {
                                    withAnimation(NotchMotion.resolve(NotchMotion.base, reduceMotion: reduceMotion)) {
                                        onDelete(item.id)
                                    }
                                }
                            )
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .asymmetric(
                                        insertion: .opacity.combined(with: .offset(y: -6)),
                                        removal: .opacity.combined(with: .scale(scale: 0.97))
                                    )
                            )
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
                .animation(NotchMotion.resolve(NotchMotion.base, reduceMotion: reduceMotion), value: items)
            }
            .frame(maxHeight: .infinity)

            quietAddBar
        }
        .padding(NotchSpace.sm)
        .frame(height: 202)
        .obsidianCard(
            cornerRadius: NotchRadius.m,
            isHovered: isCardHovered || isTargeted,
            isSelected: isTargeted,
            accentGlow: accentColor
        )
        .overlay {
            RoundedRectangle(cornerRadius: NotchRadius.m, style: .continuous)
                .strokeBorder(accentColor.opacity(isTargeted ? 0.62 : 0.0), lineWidth: 1.25)
                .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isTargeted)
        }
        .onHover { isCardHovered = $0 }
        .dropDestination(for: String.self) { dropped, _ in
            guard let first = dropped.first, let uuid = UUID(uuidString: first) else { return false }
            withAnimation(NotchMotion.resolve(NotchMotion.base, reduceMotion: reduceMotion)) {
                onDropTodo(uuid)
            }
            return true
        } isTargeted: { targeted in
            isTargeted = targeted
        }
        .onAppear { refreshDefaultDeadlineIfNeeded() }
        .onChange(of: workspaceExpanded) { _, expanded in
            if expanded { refreshDefaultDeadlineIfNeeded() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            refreshDefaultDeadlineIfNeeded()
        }
    }

    /// 分类标题：Headline 级，单击编辑时呈现底缘 Signal Blue 下划线
    private var header: some View {
        HStack(spacing: NotchSpace.xs) {
            Circle()
                .fill(accentColor)
                .frame(width: 6.5, height: 6.5)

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
                    .padding(.horizontal, NotchSpace.xxs)
                    .padding(.vertical, 2)
                    .background(
                        isCategoryHovered ? NotchPalette.hoverOverlay : Color.clear,
                        in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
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
                        .font(NotchType.captionMedium)
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textSecondary)
                        .padding(.horizontal, NotchSpace.xs)
                        .padding(.vertical, 2)
                        .background(NotchPalette.hoverOverlay, in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous))
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }

            Text("\(activeCount)")
                .font(NotchType.captionMono)
                .monospacedDigit()
                .foregroundStyle(activeCount > 0 ? NotchPalette.textSecondary : NotchPalette.textTertiary)
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 2)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isCardHovered)
    }

    /// 融入卡片底部的 28pt 新增输入栏
    private var quietAddBar: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        return HStack(spacing: 6) {
            HStack(spacing: 6) {
                TextField(
                    "",
                    text: $newItemText,
                    prompt: Text("添加待办，回车保存...")
                        .foregroundStyle(showElevatedInputChrome ? NotchPalette.textSecondary : NotchPalette.textTertiary)
                )
                .textFieldStyle(.plain)
                .font(NotchType.calloutRegular)
                .foregroundStyle(NotchPalette.textPrimary)
                .focused($isInputFocused)
                .onSubmit { submitNewItem() }
                .iBeamCursor()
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

            TodoDateTrigger(deadline: newItemDeadline) { picked in
                newItemDeadline = picked
                hasCustomDeadline = true
            } label: { isOpen in
                Text(composerDeadlineLabel)
                    .font(NotchType.captionMono)
                    .monospacedDigit()
                    .foregroundStyle(
                        hasCustomDeadline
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
                            hasCustomDeadline
                                ? NotchPalette.warning.opacity(0.36)
                                : NotchPalette.borderColor(for: contrast, strong: isDeadlineButtonHovered || isOpen),
                            lineWidth: 0.75
                        )
                    )
            }
            .onHover { isDeadlineButtonHovered = $0 }
        }
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: showElevatedInputChrome)
    }

    private var composerDeadlineLabel: String {
        guard let deadline = newItemDeadline else { return "无截止" }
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

    private func refreshDefaultDeadlineIfNeeded() {
        let now = Date()
        let key = Self.dayKey(for: now)
        if !hasCustomDeadline && (key != defaultDayKey || newItemDeadline == nil) {
            defaultDayKey = key
            newItemDeadline = TodoItem.defaultDeadline(from: now)
        }
    }

    private static func dayKey(for date: Date) -> String {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(comps.year ?? 0)-\(comps.month ?? 0)-\(comps.day ?? 0)"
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

    private func submitNewItem() {
        let trimmed = newItemText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let deadlineToUse = hasCustomDeadline ? newItemDeadline : TodoItem.defaultDeadline()
        withAnimation(NotchMotion.resolve(NotchMotion.base, reduceMotion: reduceMotion)) {
            onAdd(trimmed, deadlineToUse)
        }
        newItemText = ""
        hasCustomDeadline = false
        let now = Date()
        defaultDayKey = Self.dayKey(for: now)
        newItemDeadline = TodoItem.defaultDeadline(from: now)
    }
}
