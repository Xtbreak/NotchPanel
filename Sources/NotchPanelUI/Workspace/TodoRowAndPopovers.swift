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
        HStack(alignment: .top, spacing: 8) {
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
            .padding(.top, 1.5)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(item.text)
                    .font(.system(size: 12.2))
                    .foregroundStyle(item.isDone ? NotchTheme.textCompleted : NotchTheme.textPrimary)
                    .strikethrough(item.isDone, color: NotchTheme.textCompleted)
                    .lineLimit(2)

                if let deadline = item.deadline {
                    let overdue = !item.isDone && deadline < Date()
                    Text(NotchFormatters.shortRelativeDate(deadline))
                        .font(.system(size: 10.2))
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
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4.5)
        .background(
            isHovering ? Color.white.opacity(0.045) : Color.clear,
            in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        )
        .onHover { isHovering = $0 }
    }
}

struct DeadlinePickerPopover: View {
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
