import NotchPanelCore
import SwiftUI

/// 低干扰待办行：
/// - 16pt 勾选框，勾选完成先画勾并划掉文本，320ms 后平滑归档（减少动态效果时立即归档）
/// - 逾期标签改用克制语义微徽章，避免大面积实心红抢焦点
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
    @ViewState private var pendingComplete = false
    @ViewState private var pendingToggleTask: Task<Void, Never>?
    @ViewState private var isEditingInline = false
    @ViewState private var draftText = ""
    @FocusState private var isTextFieldFocused: Bool

    private var visualDone: Bool {
        item.isDone || pendingComplete
    }

    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            Capsule(style: .continuous)
                .fill(accentColor.opacity(isHovering && !visualDone ? 0.85 : 0.0))
                .frame(width: 2, height: isHovering ? 14 : 6)
                .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isHovering)

            // 1. 16pt 勾选圆框
            Button {
                handleCheckTap()
            } label: {
                ZStack {
                    if visualDone {
                        Circle()
                            .fill(accentColor)
                            .frame(width: 16, height: 16)
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(Color.white)
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                    } else {
                        Circle()
                            .strokeBorder(
                                isCheckHovered ? accentColor : NotchPalette.borderStrong,
                                lineWidth: isCheckHovered ? 1.5 : 1.2
                            )
                            .background(
                                Circle().fill(isCheckHovered ? accentColor.opacity(0.14) : Color.clear)
                            )
                            .frame(width: 16, height: 16)
                    }
                }
                .frame(width: 20, height: 20)
                .contentShape(Circle())
                .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: visualDone)
            }
            .buttonStyle(.plain)
            .onHover { isCheckHovered = $0 }

            // 2. 待办文本（双击直接行内编辑）
            if isEditingInline {
                TextField("待办内容", text: $draftText)
                    .textFieldStyle(.plain)
                    .font(NotchType.body)
                    .foregroundStyle(NotchPalette.textPrimary)
                    .focused($isTextFieldFocused)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(NotchPalette.surface2, in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                            .strokeBorder(NotchPalette.accent.opacity(0.55), lineWidth: 0.75)
                    )
                    .iBeamCursor()
                    .onSubmit { commitInlineEdit() }
                    .onExitCommand { cancelInlineEdit() }
                    .onChange(of: isTextFieldFocused) { _, focused in
                        if !focused && isEditingInline { commitInlineEdit() }
                    }
            } else {
                Text(item.text)
                    .font(NotchType.body)
                    .foregroundStyle(visualDone ? NotchPalette.textDisabled : NotchPalette.textPrimary)
                    .strikethrough(visualDone, color: NotchPalette.textDisabled)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { beginInlineEdit() }
                    .help(item.text)
            }

            // 3. 右侧截止状态徽章与时间
            if !isEditingInline {
                TodoDateTrigger(deadline: item.deadline) { updatedDeadline in
                    onUpdate(item.text, updatedDeadline)
                } label: { isOpen in
                    HStack(spacing: 6) {
                        if let deadline = item.deadline {
                            if !visualDone {
                                TodoDeadlineStatusBadge(createdAt: item.createdAt, deadline: deadline)
                            }
                            Text(Self.compactDeadlineString(deadline))
                                .font(NotchType.captionMono)
                                .monospacedDigit()
                                .foregroundStyle(
                                    visualDone
                                        ? NotchPalette.textDisabled
                                        : ((isDateHovered || isOpen) ? NotchPalette.textPrimary : NotchPalette.textTertiary)
                                )
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        } else if isHovering || isOpen {
                            Image(systemName: "calendar.badge.plus")
                                .font(.system(size: 11))
                                .foregroundStyle(isDateHovered || isOpen ? NotchPalette.textPrimary : NotchPalette.textTertiary)
                                .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, NotchSpace.xxs)
                    .padding(.vertical, 2)
                    .background(
                        (isDateHovered || isOpen) ? NotchPalette.hoverOverlay : Color.clear,
                        in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                    )
                }
                .onHover { isDateHovered = $0 }
                .help("点击修改截止时间")
            }

            // 4. 固定占位删除按钮（零位移，保持默认可辨识度）
            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(
                        isDeleteHovered
                            ? NotchPalette.danger
                            : NotchPalette.textSecondary.opacity(isHovering ? 0.98 : 0.68)
                    )
                    .frame(width: 20, height: 20)
                    .background(
                        isDeleteHovered ? NotchPalette.danger.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isDeleteHovered = $0 }
            .help("删除待办")
        }
        .padding(.leading, 2)
        .padding(.trailing, NotchSpace.xxs)
        .frame(minHeight: 30)
        .background {
            RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                .fill(isHovering ? NotchPalette.hoverOverlay : Color.clear)
        }
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isHovering)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onChange(of: item.isDone) { _, _ in
            pendingToggleTask?.cancel()
            pendingToggleTask = nil
            pendingComplete = false
        }
        .onDisappear {
            pendingToggleTask?.cancel()
            pendingToggleTask = nil
        }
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

    private func handleCheckTap() {
        if item.isDone || reduceMotion {
            onToggle()
            return
        }
        if pendingComplete {
            pendingToggleTask?.cancel()
            pendingToggleTask = nil
            pendingComplete = false
            return
        }
        withAnimation(NotchMotion.fast) {
            pendingComplete = true
        }
        pendingToggleTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }
            pendingComplete = false
            onToggle()
        }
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

/// 截止状态微徽章：已逾期以克制的暗红语义标签呈现，未到期展示细腻剩余进度条，不喧宾夺主。
private struct TodoDeadlineStatusBadge: View {
    let createdAt: Date
    let deadline: Date

    var body: some View {
        let now = Date()
        if deadline < now {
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
                Text("剩 \(percent)%")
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
