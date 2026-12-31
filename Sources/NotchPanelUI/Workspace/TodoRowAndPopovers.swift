import NotchPanelCore
import SwiftUI

/// 勾选当下提交，只有列表位置随动画变化。截止状态与正文同一行。
struct TodoRowView: View {
    let store: AppStore
    let item: TodoItem
    let compact: Bool
    let accentColor: Color
    let onCompletion: (CGPoint) -> Void

    private var edit: TodoInlineDraft? {
        guard let draft = store.editingTodo, draft.id == item.id else { return nil }
        return draft
    }
    private var isEditingInline: Bool { edit != nil }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var isHovering = false
    @ViewState private var isCheckHovered = false
    @ViewState private var isDateHovered = false
    @ViewState private var isDeleteHovered = false
    @FocusState private var isTextFieldFocused: Bool
    @FocusState private var dateFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            GeometryReader { proxy in
                checkButton(in: proxy)
            }
            .frame(width: 24, height: 24)
            Text(item.text)
                .font(NotchType.body)
                .foregroundStyle(item.isDone ? NotchPalette.textTertiary : NotchPalette.textPrimary)
                .strikethrough(item.isDone, color: NotchPalette.textSecondary)
                .lineLimit(1)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { beginInlineEdit() }
                .notchHelp(isEditingInline ? nil : item.text)
                .accessibilityAction(named: "编辑内容") { beginInlineEdit() }
                .opacity(isEditingInline ? 0 : 1)
                .allowsHitTesting(!isEditingInline)
                .accessibilityHidden(isEditingInline)
                .overlay(alignment: .topLeading) {
                    if let edit { inlineField(edit) }
                }
            if let deadline = item.deadline {
                deadlineButton(deadline)
            }

            if item.deadline == nil {
                TodoDateTrigger(deadline: nil) { store.updateTodoDeadline(id: item.id, deadline: $0) } label: { isOpen in
                    Image(systemName: "calendar.badge.plus")
                        .font(NotchType.callout)
                        .foregroundStyle(isOpen || isDateHovered ? NotchPalette.actionText : NotchPalette.textTertiary)
                        .frame(width: 24, height: 24)
                        .background(isOpen || isDateHovered ? NotchPalette.selectedTint : Color.clear, in: Circle())
                        .contentShape(Rectangle())
                }
                .focused($dateFocused)
                .opacity(isHovering || isDateHovered || dateFocused ? 1 : 0)
                .onHover { isDateHovered = $0 }
                .accessibilityLabel("设置截止时间，\(item.text)")
                .notchHelp("设置截止时间")
            }
            NotchIconButton(
                systemName: "xmark",
                tint: isDeleteHovered ? NotchPalette.danger : NotchPalette.textTertiary,
                size: 24,
                helpText: "删除待办",
                action: { store.deleteTodo(id: item.id) }
            )
                .onHover { isDeleteHovered = $0 }
                .accessibilityLabel("删除待办，\(item.text)")
        }
        .padding(.vertical, compact ? 1 : 2.5)
        .padding(.leading, compact ? 2 : 9)
        .padding(.trailing, 2)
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
                Button("清除截止时间") { store.updateTodoDeadline(id: item.id, deadline: nil) }
            }
            Divider()
            Menu("移动到分类") {
                ForEach(TodoPriority.allCases.filter { $0 != item.priority }) { target in
                    let title = store.todoBoard.categoryName(for: target)
                    Button(title) { store.moveTodo(id: item.id, to: target) }
                }
            }
            Divider()
            Button("删除", role: .destructive) { store.deleteTodo(id: item.id) }
        }
    }

    private func checkButton(in proxy: GeometryProxy) -> some View {
        Button {
            let frame = proxy.frame(in: .named(item.priority))
            store.toggleTodoDone(id: item.id)
            guard !reduceMotion, !item.isDone,
                  store.todoBoard.items.first(where: { $0.id == item.id })?.isDone == true else { return }
            onCompletion(CGPoint(x: frame.midX, y: frame.midY))
        } label: {
            ZStack {
                if item.isDone {
                    Circle().fill(accentColor)
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.white)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.90).combined(with: .opacity))
                } else {
                    Circle()
                        .strokeBorder(
                            isCheckHovered ? accentColor : (contrast == .increased ? NotchPalette.textPrimary : NotchPalette.borderContrast),
                            lineWidth: isCheckHovered ? 1.5 : 1.0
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
        .notchHelp(item.isDone ? "标为未完成" : "标为已完成")
    }

    private func inlineField(_ draft: TodoInlineDraft) -> some View {
        @Bindable var draft = draft
        return TextField("待办内容", text: $draft.text)
            .textFieldStyle(.plain)
            .font(NotchType.body)
            .foregroundStyle(NotchPalette.textPrimary)
            .focused($isTextFieldFocused)
            .frame(height: 24)
            .background {
                RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                    .fill(NotchPalette.inset)
                    .strokeBorder(NotchPalette.focusColor(for: contrast), lineWidth: 1)
                    .background(InlineEditRegion().allowsHitTesting(false).accessibilityHidden(true))
                    .padding(.horizontal, -6)
            }
            .iBeamCursor()
            .onSubmit { store.finishTodoEdit(draft) }
            .onExitCommand { store.finishTodoEdit(draft, save: false) }
            .onChange(of: isTextFieldFocused) { _, focused in
                if !focused { store.finishTodoEdit(draft) }
            }
            .onDisappear { store.finishTodoEdit(draft) }
    }

    private func deadlineButton(_ date: Date) -> some View {
        TodoDateTrigger(deadline: date) { store.updateTodoDeadline(id: item.id, deadline: $0) } label: { isOpen in
            HStack(spacing: 6) {
                if !item.isDone {
                    TodoDeadlineStatusBadge(createdAt: item.createdAt, deadline: date)
                }
                Text(Self.compactDeadlineString(date))
                    .font(NotchType.captionMono)
                    .monospacedDigit()
            }
            .font(NotchType.captionMedium)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(isDateHovered || isOpen ? NotchPalette.accent : NotchPalette.textSecondary)
            .frame(minHeight: 21)
            .contentShape(Rectangle())
        }
        .onHover { isDateHovered = $0 }
        .notchHelp("修改截止时间")
    }

    private static func compactDeadlineString(_ date: Date) -> String {
        let cal = Calendar.current
        let month = cal.component(.month, from: date)
        let day = cal.component(.day, from: date)
        let hour = cal.component(.hour, from: date)
        let minute = cal.component(.minute, from: date)
        return String(format: "%d/%d %02d:%02d", month, day, hour, minute)
    }

    private func beginInlineEdit() {
        let draft = store.beginTodoEdit(item)
        DispatchQueue.main.async {
            if edit === draft { isTextFieldFocused = true }
        }
    }
}

/// 用完整的编辑框做命中范围，保留框内选字和光标移动。仅编辑期间存在。
private struct InlineEditRegion: NSViewRepresentable {
    final class Region: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            (window as? NonActivatingPanel)?.inlineEditRegion = self
        }

        override func viewWillMove(toWindow window: NSWindow?) {
            if let panel = self.window as? NonActivatingPanel, panel.inlineEditRegion === self {
                panel.inlineEditRegion = nil
            }
            super.viewWillMove(toWindow: window)
        }
    }

    func makeNSView(context: Context) -> Region { Region() }
    func updateNSView(_ view: Region, context: Context) {}
}

private struct TodoDeadlineStatusBadge: View {
    let createdAt: Date
    let deadline: Date

    var body: some View {
        let now = Date()
        if deadline <= now {
            HStack(spacing: 3) {
                Circle()
                    .fill(NotchPalette.danger)
                    .frame(width: 4.5, height: 4.5)
                Text("逾期")
                    .font(NotchType.captionMedium)
                    .foregroundStyle(NotchPalette.danger)
            }
            .padding(.horizontal, 6)
            .frame(height: 17)
            .background(
                NotchPalette.danger.opacity(0.14),
                in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                    .strokeBorder(NotchPalette.danger.opacity(0.30), lineWidth: 0.6)
            )
        } else {
            let total = max(60, deadline.timeIntervalSince(createdAt))
            let remaining = max(0, deadline.timeIntervalSince(now))
            let ratio = min(1, max(0, remaining / total))
            let percent = Int((ratio * 100).rounded())
            let semanticColor: Color = {
                if ratio >= 0.55 { return NotchPalette.success }
                if ratio >= 0.25 { return NotchPalette.warning }
                return NotchPalette.danger
            }()

            // 明确标注「剩 XX%」并与逾期标签保持同源柔和微徽章风格，避免误读为完成率
            VStack(spacing: 0) {
                Text(percent == 0 ? "剩 <1%" : "剩 \(percent)%")
                    .font(.system(size: 9.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(semanticColor)
                    .padding(.horizontal, 5)
                    .frame(height: 15)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(semanticColor.opacity(0.16))
                        Rectangle()
                            .fill(semanticColor.opacity(0.85))
                            .frame(width: max(2, geo.size.width * CGFloat(ratio)))
                    }
                }
                .frame(height: 2)
                .accessibilityHidden(true)
            }
            .fixedSize(horizontal: true, vertical: false)
            .background(semanticColor.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                    .strokeBorder(semanticColor.opacity(0.28), lineWidth: 0.6)
            )
        }
    }
}
