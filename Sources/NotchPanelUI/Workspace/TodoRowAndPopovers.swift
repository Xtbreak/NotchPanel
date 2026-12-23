import NotchPanelCore
import SwiftUI

struct TodoRowView: View {
    let item: TodoItem
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovering = false
    @ViewState private var checkScale: CGFloat = 1.0

    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            Button {
                if !reduceMotion {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.55)) {
                        checkScale = 1.18
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) {
                        withAnimation(.easeOut(duration: 0.14)) {
                            checkScale = 1.0
                        }
                    }
                }
                onToggle()
            } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13.5, weight: .light))
                    .foregroundStyle(item.isDone ? NotchTheme.completedCheckMuted : Color.white.opacity(0.32))
                    .scaleEffect(checkScale)
            }
            .buttonStyle(.plain)

            Text(item.text)
                .font(.system(size: 12))
                .foregroundStyle(item.isDone ? NotchTheme.textCompleted : NotchTheme.textPrimary)
                .strikethrough(item.isDone, color: NotchTheme.textCompleted)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if let deadline = item.deadline {
                HStack(spacing: 6) {
                    if !item.isDone {
                        TodoDeadlineStatusBadge(createdAt: item.createdAt, deadline: deadline)
                    }
                    Text(Self.compactDeadlineString(deadline))
                        .font(.system(size: 10.2))
                        .monospacedDigit()
                        .foregroundStyle(item.isDone ? NotchTheme.textCompleted : NotchTheme.textTertiary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }

            if isHovering {
                HStack(spacing: 5) {
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .font(.system(size: 10))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
                    .buttonStyle(.plain)

                    Button(action: onDelete) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            isHovering ? Color.white.opacity(0.045) : Color.clear,
            in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        )
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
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
            .help("已超过截止时间")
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
            .help("剩余时间 \(percent)%")
        }
    }
}

struct DeadlinePickerPopover: View {
    @Binding var deadline: Date?
    let onClose: () -> Void
    @ViewState private var draftDate: Date = TodoItem.defaultDeadline()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("设置截止时间")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(NotchTheme.textPrimary)

            HStack(spacing: 6) {
                quickPreset("今天 23:30") {
                    draftDate = TodoItem.defaultDeadline()
                }
                quickPreset("明天 23:30") {
                    if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()) {
                        draftDate = TodoItem.defaultDeadline(from: tomorrow)
                    }
                }
                quickPreset("1 小时后") {
                    draftDate = Date().addingTimeInterval(3600)
                }
            }

            DatePicker("", selection: $draftDate, displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
                .datePickerStyle(.compact)

            HStack {
                Button("不设截止") {
                    deadline = nil
                    onClose()
                }
                .buttonStyle(NotchPillButtonStyle(prominent: false))
                Spacer()
                Button("确定") {
                    deadline = draftDate
                    onClose()
                }
                .buttonStyle(NotchPillButtonStyle(prominent: true))
            }
        }
        .padding(12)
        .frame(width: 268)
        .background(NotchTheme.popoverGraphite)
        .preferredColorScheme(.dark)
        .onAppear {
            draftDate = deadline ?? TodoItem.defaultDeadline()
        }
    }

    private func quickPreset(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(NotchTheme.textSecondary)
            .padding(.horizontal, 7.5)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(NotchTheme.subtleBorder, lineWidth: 0.6)
            )
            .buttonStyle(.plain)
    }
}

struct TodoItemEditorPopover: View {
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
        _deadlineDate = ViewState(initialValue: item.deadline ?? TodoItem.defaultDeadline())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("编辑待办")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(NotchTheme.textPrimary)
            TextField("待办内容", text: $text)
                .textFieldStyle(.roundedBorder)
            Toggle("启用截止提醒", isOn: $hasDeadline)
                .notchSwitchStyle()
            if hasDeadline {
                DatePicker("", selection: $deadlineDate, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
            }
            HStack {
                Spacer()
                Button("保存") {
                    onSave(text, hasDeadline ? deadlineDate : nil)
                }
                .buttonStyle(NotchPillButtonStyle(prominent: true))
            }
        }
        .padding(12)
        .frame(width: 268)
        .background(NotchTheme.popoverGraphite)
        .preferredColorScheme(.dark)
    }
}
