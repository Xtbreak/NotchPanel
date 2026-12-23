import NotchPanelCore
import SwiftUI

/// 丝滑低干扰待办行：
/// - 左侧细微分类强调条 + 悬停微右移，右侧删除键固定占位彻底消除悬停跳动
/// - 勾选态采用分类语义色填充并带轻弹反馈；双击文本直接行内编辑；点击日期直接展开深色浮层日历
struct TodoRowView: View {
    let item: TodoItem
    let accentColor: Color
    let categoryNames: [TodoPriority: String]
    let onToggle: () -> Void
    let onUpdate: (String, Date?) -> Void
    let onMove: (TodoPriority) -> Void
    let onDelete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovering = false
    @ViewState private var isCheckHovered = false
    @ViewState private var isDateHovered = false
    @ViewState private var isDeleteHovered = false
    @ViewState private var checkScale: CGFloat = 1.0
    @ViewState private var isEditingInline = false
    @ViewState private var draftText = ""
    @FocusState private var isTextFieldFocused: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            // 左侧分类微光竖线（悬停平滑亮起）
            Capsule(style: .continuous)
                .fill(accentColor.opacity(isHovering && !item.isDone ? 0.85 : 0.0))
                .frame(width: 2, height: isHovering ? 14 : 6)
                .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82), value: isHovering)

            // 1. 勾选圆圈（完成后呈分类主题色实心圆 + 白勾）
            Button {
                triggerCheckAnimation()
                onToggle()
            } label: {
                ZStack {
                    if item.isDone {
                        Circle()
                            .fill(accentColor.opacity(0.92))
                            .frame(width: 14.5, height: 14.5)
                        Image(systemName: "checkmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(Color.white)
                    } else {
                        Circle()
                            .strokeBorder(
                                isCheckHovered ? accentColor.opacity(0.85) : Color.white.opacity(0.32),
                                lineWidth: isCheckHovered ? 1.4 : 1.1
                            )
                            .background(
                                Circle().fill(isCheckHovered ? accentColor.opacity(0.14) : Color.clear)
                            )
                            .frame(width: 14.5, height: 14.5)
                    }
                }
                .frame(width: 18, height: 18)
                .contentShape(Circle())
                .scaleEffect(checkScale)
            }
            .buttonStyle(.plain)
            .onHover { isCheckHovered = $0 }

            // 2. 待办文本（双击直接行内编辑）
            if isEditingInline {
                TextField("待办内容", text: $draftText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(NotchTheme.textPrimary)
                    .focused($isTextFieldFocused)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(NotchTheme.surfaceHover, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(accentColor.opacity(0.45), lineWidth: 0.7)
                    )
                    .iBeamCursor()
                    .onSubmit { commitInlineEdit() }
                    .onExitCommand { cancelInlineEdit() }
                    .onChange(of: isTextFieldFocused) { _, focused in
                        if !focused && isEditingInline { commitInlineEdit() }
                    }
            } else {
                Text(item.text)
                    .font(.system(size: 12))
                    .foregroundStyle(item.isDone ? NotchTheme.textCompleted : NotchTheme.textPrimary)
                    .strikethrough(item.isDone, color: NotchTheme.textCompleted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { beginInlineEdit() }
                    .help("双击编辑待办内容")
            }

            // 3. 右侧截止进度徽章与时间（点击直接唤出深色浮层日历，悬停绝不跳动）
            if !isEditingInline {
                TodoDateTrigger(deadline: item.deadline) { updatedDeadline in
                    onUpdate(item.text, updatedDeadline)
                } label: { isOpen in
                    HStack(spacing: 6) {
                        if let deadline = item.deadline {
                            if !item.isDone {
                                TodoDeadlineStatusBadge(createdAt: item.createdAt, deadline: deadline)
                            }
                            Text(Self.compactDeadlineString(deadline))
                                .font(.system(size: 10.2))
                                .monospacedDigit()
                                .foregroundStyle(
                                    item.isDone
                                        ? NotchTheme.textCompleted
                                        : ((isDateHovered || isOpen) ? NotchTheme.textPrimary : NotchTheme.textTertiary)
                                )
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        } else if isHovering || isOpen {
                            Image(systemName: "calendar.badge.plus")
                                .font(.system(size: 10.5))
                                .foregroundStyle(isDateHovered || isOpen ? NotchTheme.textPrimary : NotchTheme.textTertiary)
                                .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(
                        (isDateHovered || isOpen) ? Color.white.opacity(0.06) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
                }
                .onHover { isDateHovered = $0 }
                .help("点击修改截止时间")
            }

            // 4. 固定占位删除按钮（零位移，静默淡显、悬停清晰）
            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(
                        isDeleteHovered
                            ? NotchTheme.criticalCoral
                            : NotchTheme.textSecondary.opacity(isHovering ? 0.85 : 0.24)
                    )
                    .frame(width: 18, height: 18)
                    .background(
                        isDeleteHovered ? NotchTheme.criticalCoral.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isDeleteHovered = $0 }
            .help("删除待办")
        }
        .padding(.leading, 2)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(
                    isHovering
                        ? LinearGradient(
                            colors: [Color.white.opacity(0.065), Color.white.opacity(0.028)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        : LinearGradient(colors: [.clear, .clear], startPoint: .top, endPoint: .bottom)
                )
        }
        .offset(x: isHovering && !isEditingInline && !reduceMotion ? 1.5 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovering)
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

    private func triggerCheckAnimation() {
        guard !reduceMotion else { return }
        withAnimation(.spring(response: 0.20, dampingFraction: 0.55)) {
            checkScale = 1.20
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.72)) {
                checkScale = 1.0
            }
        }
    }

    private func beginInlineEdit() {
        draftText = item.text
        isEditingInline = true
        DispatchQueue.main.async {
            isTextFieldFocused = true
        }
    }

    private func commitInlineEdit() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != item.text {
            onUpdate(trimmed, item.deadline)
        }
        isEditingInline = false
        isTextFieldFocused = false
    }

    private func cancelInlineEdit() {
        isEditingInline = false
        isTextFieldFocused = false
    }

    private static func compactDeadlineString(_ date: Date) -> String {
        let cal = Calendar.current
        let month = cal.component(.month, from: date)
        let day = cal.component(.day, from: date)
        let hour = cal.component(.hour, from: date)
        let minute = cal.component(.minute, from: date)
        return String(format: "%d/%d %02d:%02d", month, day, hour, minute)
    }
}

/// 仿 TO-DO Panel 截止进度胶囊：未到期显示剩余时间百分比进度条，已逾期显示珊瑚红感叹号徽章
private struct TodoDeadlineStatusBadge: View {
    let createdAt: Date
    let deadline: Date

    var body: some View {
        let now = Date()
        if deadline < now {
            ZStack {
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                NotchTheme.criticalCoral,
                                Color(red: 0.86, green: 0.28, blue: 0.34),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                    )
                Text("!")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Color.white)
            }
            .frame(width: 34, height: 14.5)
        } else {
            let total = max(60, deadline.timeIntervalSince(createdAt))
            let remaining = max(0, deadline.timeIntervalSince(now))
            let ratio = min(1, max(0, remaining / total))
            let percent = Int((ratio * 100).rounded())
            let fillColor: Color = {
                if ratio >= 0.55 { return Color(red: 0.88, green: 0.72, blue: 0.24) }
                if ratio >= 0.25 { return Color(red: 0.93, green: 0.55, blue: 0.25) }
                return NotchTheme.criticalCoral
            }()

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.08))
                Capsule(style: .continuous)
                    .fill(fillColor.opacity(0.88))
                    .frame(width: max(8, 38 * CGFloat(ratio)))
                Text("\(percent)%")
                    .font(.system(size: 8.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.95))
                    .frame(maxWidth: .infinity)
            }
            .frame(width: 38, height: 14.5)
            .clipShape(Capsule(style: .continuous))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
            )
        }
    }
}
