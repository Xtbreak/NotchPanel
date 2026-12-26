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
    @ViewState private var newItemText = ""
    @ViewState private var newItemDeadline: Date? = TodoItem.defaultDeadline()
    @ViewState private var hasCustomDeadline = false
    @ViewState private var defaultDayKey: String = Self.dayKey(for: Date())
    @ViewState private var confirmClear = false
    @ViewState private var isCardHovered = false
    @ViewState private var isInputHovered = false
    @ViewState private var isDeadlineButtonHovered = false
    @ViewState private var isTargeted = false
    @FocusState private var isCategoryFocused: Bool
    @FocusState private var isInputFocused: Bool

    private var accentColor: Color { NotchTheme.priorityColor(priority.rawValue) }

    private var showElevatedInputChrome: Bool {
        isInputFocused || isInputHovered || !newItemText.isEmpty
    }

    var body: some View {
        let doneCount = items.lazy.filter(\.isDone).count
        VStack(alignment: .leading, spacing: NotchSpace.xxs) {
            header(doneCount: doneCount)

            GeometryReader { viewport in
                // 紧凑高度下优先保留两条记录和各自的截止状态。
                let compact = viewport.size.height < 120 && items.count > 1
                let limitTitle = compact && items.prefix(2).allSatisfy { $0.deadline != nil }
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
                                    limitTitle: limitTitle,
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
                .notchScroll(trailingGutter: NotchSpace.xs)
            }

            quietAddBar
        }
        .padding(.horizontal, NotchSpace.sm)
        .padding(.vertical, NotchSpace.xs)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .obsidianCard(
            cornerRadius: NotchTheme.cardCornerRadius,
            isHovered: isCardHovered || isTargeted,
            isSelected: isTargeted,
            accentGlow: accentColor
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
        .onAppear { refreshDefaultDeadlineIfNeeded() }
        .onChange(of: workspaceExpanded) { _, expanded in
            if expanded { refreshDefaultDeadlineIfNeeded() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            refreshDefaultDeadlineIfNeeded()
        }
    }

    /// 计数、勾选、添加共用同一轴线。计数超过两位时自然扩为胶囊。
    private func header(doneCount: Int) -> some View {
        let activeCount = items.count - doneCount
        return HStack(spacing: 6) {
            Text("\(activeCount)")
                .font(NotchType.captionSemibold)
                .monospacedDigit()
                .foregroundStyle(accentColor)
                .padding(.horizontal, activeCount > 99 ? 6 : 0)
                .frame(minWidth: 20, minHeight: 20)
                .background {
                    // 固定深色底，卡片悬停提亮时仍保留数字对比度。
                    let badge = Capsule(style: .circular)
                    badge.fill(NotchPalette.surface1)
                    badge.fill(accentColor.opacity(activeCount > 0 ? 0.16 : 0.08))
                    badge.strokeBorder(accentColor.opacity(contrast == .increased ? 0.65 : 0.24), lineWidth: 1)
                }
                .frame(minWidth: 24)
                .fixedSize()
                .accessibilityLabel("\(activeCount) 项未完成")
                .help("\(activeCount) 项未完成")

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
                .help("点击修改分类名称")
            }

            Spacer()

            if doneCount > 0 && !isEditingCategory {
                Button {
                    confirmClear = true
                } label: {
                    Text("清理已完成 \(doneCount)")
                        .font(NotchType.captionMedium)
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textSecondary)
                        .padding(.horizontal, NotchSpace.xs)
                        .frame(height: 22)
                        .background(isCardHovered ? NotchPalette.hoverOverlay : Color.clear, in: Capsule(style: .circular))
                }
                .buttonStyle(.plain)
                .notchFocusRing(radius: 11)
                .fixedSize()
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 2)
        .frame(height: 22)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isCardHovered)
    }

    /// 单一输入栏将新增和截止时间放在同一条基线上。
    private var quietAddBar: some View {
        HStack(spacing: 7) {
            Button {
                if newItemText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { isInputFocused = true }
                else { submitNewItem() }
            } label: {
                NotchMedallion(symbol: "plus", isSelected: showElevatedInputChrome, tint: accentColor, size: 20)
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .notchFocusRing(radius: 11)
            .accessibilityLabel("添加到\(categoryName)")

            TextField(
                "为\(categoryName)添加待办",
                text: $newItemText,
                prompt: Text("添加待办")
                    .foregroundStyle(showElevatedInputChrome ? NotchPalette.textSecondary : NotchPalette.textTertiary)
            )
            .textFieldStyle(.plain)
            .font(NotchType.calloutRegular)
            .foregroundStyle(NotchPalette.textPrimary)
            .focused($isInputFocused)
            .onSubmit { submitNewItem() }
            .help("按回车或点加号添加")
            .iBeamCursor()

            TodoDateTrigger(deadline: newItemDeadline) { picked in
                newItemDeadline = picked
                hasCustomDeadline = true
            } label: { isOpen in
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                    Text(composerDeadlineLabel).monospacedDigit()
                }
                .font(NotchType.captionMedium)
                .foregroundStyle(
                    hasCustomDeadline ? NotchPalette.warning
                        : ((isDeadlineButtonHovered || isOpen) ? NotchPalette.textPrimary : NotchPalette.textSecondary)
                )
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(
                    isDeadlineButtonHovered || isOpen ? NotchPalette.pressedOverlay : NotchPalette.hoverOverlay,
                    in: Capsule(style: .circular)
                )
                .contentShape(Capsule(style: .circular))
            }
            .onHover { isDeadlineButtonHovered = $0 }
            .help("设置截止时间")
        }
        .padding(.horizontal, 3)
        .frame(height: NotchTheme.controlHeight)
        .background(isInputFocused ? NotchPalette.inset : NotchPalette.inset.opacity(0.64), in: Capsule(style: .circular))
        .overlay {
            Capsule(style: .circular).strokeBorder(
                isInputFocused ? NotchPalette.focusRing : NotchPalette.borderColor(for: contrast, strong: isInputHovered),
                lineWidth: isInputFocused ? 1.25 : 0.75
            )
            .animation(reduceMotion ? nil : NotchMotion.fast, value: isInputHovered)
            .allowsHitTesting(false)
        }
        .onHover { isInputHovered = $0 }
    }

    private var composerDeadlineLabel: String {
        guard let deadline = newItemDeadline else { return "无截止" }
        return NotchFormatters.shortRelativeDate(deadline)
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
        onAdd(trimmed, deadlineToUse)
        newItemText = ""
        hasCustomDeadline = false
        let now = Date()
        defaultDayKey = Self.dayKey(for: now)
        newItemDeadline = TodoItem.defaultDeadline(from: now)
    }
}
