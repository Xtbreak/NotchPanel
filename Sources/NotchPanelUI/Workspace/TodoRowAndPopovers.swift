import NotchPanelCore
import SwiftUI

/// 勾选当下提交，只有列表位置随动画变化。日期单独一行，避免挤压正文。
struct TodoRowView: View {
    let item: TodoItem
    let compact: Bool
    let limitTitle: Bool
    let accentColor: Color
    let categoryNames: [TodoPriority: String]
    let onToggle: () -> Void
    let onUpdate: (String, Date?) -> Void
    let onMove: (TodoPriority) -> Void
    let onDelete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var isHovering = false
    @ViewState private var isCheckHovered = false
    @ViewState private var isDateHovered = false
    @ViewState private var isDeleteHovered = false
    @ViewState private var isEditingInline = false
    @ViewState private var draftText = ""
    @FocusState private var isTextFieldFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            checkButton
            VStack(alignment: .leading, spacing: 0) {
                // 让原文继续参与布局。两行待办切到单行编辑时，下方日期和下一行保持原位。
                Text(item.text)
                    .font(NotchType.body)
                    .foregroundStyle(item.isDone ? NotchPalette.textTertiary : NotchPalette.textPrimary)
                    .strikethrough(item.isDone, color: NotchPalette.textSecondary)
                    .lineLimit(limitTitle && item.deadline != nil ? 1 : 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { beginInlineEdit() }
                    .help(item.text)
                    .accessibilityAction(named: "编辑内容") { beginInlineEdit() }
                    .opacity(isEditingInline ? 0 : 1)
                    .allowsHitTesting(!isEditingInline)
                    .accessibilityHidden(isEditingInline)
                    .overlay(alignment: .topLeading) {
                        if isEditingInline { inlineField }
                    }
                if let deadline = item.deadline {
                    deadlineButton(deadline)
                        .disabled(isEditingInline)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            if item.deadline == nil {
                TodoDateTrigger(deadline: nil) { onUpdate(item.text, $0) } label: { isOpen in
                    Image(systemName: "calendar.badge.plus")
                        .font(NotchType.callout)
                        .foregroundStyle(isOpen || isDateHovered ? NotchPalette.actionText : NotchPalette.textTertiary)
                        .frame(width: 24, height: 24)
                        .background(isOpen || isDateHovered ? NotchPalette.selectedTint : Color.clear, in: Circle())
                        .contentShape(Rectangle())
                }
                .disabled(isEditingInline)
                .onHover { isDateHovered = $0 }
                .accessibilityLabel("设置截止时间，\(item.text)")
                .help("设置截止时间")
            }
            NotchIconButton(
                systemName: "trash",
                tint: isDeleteHovered ? NotchPalette.danger : NotchPalette.textTertiary,
                size: 24,
                helpText: "删除待办",
                action: onDelete
            )
                .onHover { isDeleteHovered = $0 }
                .accessibilityLabel("删除待办，\(item.text)")
        }
        .padding(.vertical, compact ? 1 : 3)
        .padding(.horizontal, 2)
        .background {
            RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                .fill(isHovering ? NotchPalette.hoverOverlay : Color.clear)
                .animation(reduceMotion ? nil : NotchMotion.fast, value: isHovering)
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("编辑内容") { beginInlineEdit() }
            if item.deadline != nil {
                Button("清除截止时间") { onUpdate(item.text, nil) }
            }
            Divider()
            Menu("移动到分类") {
                ForEach(TodoPriority.allCases.filter { $0 != item.priority }) { target in
                    let title = categoryNames[target] ?? target.defaultCategoryName
                    Button(title) { onMove(target) }
                }
            }
            Divider()
            Button("删除", role: .destructive) { onDelete() }
        }
    }

    private var checkButton: some View {
        Button(action: onToggle) {
            ZStack {
                if item.isDone {
                    Circle().fill(accentColor)
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(NotchPalette.ink)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.90).combined(with: .opacity))
                } else {
                    Circle()
                        .strokeBorder(
                            isCheckHovered ? accentColor : (contrast == .increased ? NotchPalette.textPrimary : NotchPalette.textTertiary),
                            lineWidth: isCheckHovered ? 1.8 : 1.4
                        )
                        .background(Circle().fill(isCheckHovered ? accentColor.opacity(0.14) : NotchPalette.inset.opacity(0.50)))
                }
            }
            .frame(width: 15, height: 15)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
            .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: item.isDone)
        }
        .buttonStyle(.plain)
        .notchFocusRing(radius: 12)
        .onHover { isCheckHovered = $0 }
        .accessibilityLabel(item.text)
        .accessibilityValue(item.isDone ? "已完成" : "未完成")
        .accessibilityHint(item.isDone ? "标为未完成" : "标为已完成")
        .accessibilityAction(named: "编辑内容") { beginInlineEdit() }
        .help(item.isDone ? "标为未完成" : "标为已完成")
    }

    private var inlineField: some View {
        TextField("待办内容", text: $draftText)
            .textFieldStyle(.plain)
            .font(NotchType.body)
            .foregroundStyle(NotchPalette.textPrimary)
            .focused($isTextFieldFocused)
            .frame(height: 24)
            .background {
                Capsule(style: .circular)
                    .fill(NotchPalette.inset)
                    .strokeBorder(NotchPalette.focusColor(for: contrast), lineWidth: 1)
                    .padding(.horizontal, -6)
            }
            .iBeamCursor()
            .onSubmit { commitInlineEdit() }
            .onExitCommand { cancelInlineEdit() }
            .onChange(of: isTextFieldFocused) { _, focused in
                if !focused && isEditingInline { commitInlineEdit() }
            }
    }

    private func deadlineButton(_ date: Date) -> some View {
        TodoDateTrigger(deadline: date) { onUpdate(item.text, $0) } label: { isOpen in
            HStack(spacing: 6) {
                Image(systemName: "clock")
                Text(NotchFormatters.shortRelativeDate(date))
                    .monospacedDigit()
                if !item.isDone {
                    TodoDeadlineStatusBadge(createdAt: item.createdAt, deadline: date)
                }
            }
            .font(NotchType.captionMedium)
            .lineLimit(1)
            .foregroundStyle(isDateHovered || isOpen ? NotchPalette.accent : NotchPalette.textSecondary)
            .frame(minHeight: 21)
            .contentShape(Rectangle())
        }
        .onHover { isDateHovered = $0 }
        .help("修改截止时间")
    }

    private func beginInlineEdit() {
        draftText = item.text
        isEditingInline = true
        DispatchQueue.main.async { isTextFieldFocused = true }
    }

    private func commitInlineEdit() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != item.text {
            onUpdate(trimmed, item.deadline)
        }
        cancelInlineEdit()
    }

    private func cancelInlineEdit() {
        isEditingInline = false
        isTextFieldFocused = false
    }
}

private struct TodoDeadlineStatusBadge: View {
    let createdAt: Date
    let deadline: Date

    var body: some View {
        let remaining = deadline.timeIntervalSinceNow
        if remaining <= 0 {
            Text("已逾期")
                .foregroundStyle(NotchPalette.destructiveText)
                .padding(.horizontal, 5)
                .frame(height: 17)
                .background {
                    let badge = Capsule(style: .circular)
                    badge.fill(NotchPalette.surface1)
                    badge.fill(NotchPalette.danger.opacity(0.16))
                }
        } else {
            let ratio = min(1, remaining / max(60, deadline.timeIntervalSince(createdAt)))
            let percent = Int((ratio * 100).rounded())
            let color = ratio >= 0.55 ? NotchPalette.success : ratio >= 0.25 ? NotchPalette.warning : NotchPalette.danger
            Capsule(style: .circular)
                .fill(color.opacity(0.2))
                .frame(width: 32, height: 3)
                .overlay(alignment: .leading) { Capsule(style: .circular).fill(color).frame(width: max(2, 32 * ratio)) }
                .accessibilityHidden(true)
            Text(percent == 0 ? "剩 <1%" : "剩 \(percent)%")
                .monospacedDigit()
                .foregroundStyle(color)
                .padding(.horizontal, 5)
                .frame(height: 17)
                .background(NotchPalette.inset.opacity(0.64), in: Capsule(style: .circular))
        }
    }
}
