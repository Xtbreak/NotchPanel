import AppKit
import NotchPanelCore
import SwiftUI

/// 无边框深色浮层日历触发器：彻底替代系统 NSPopover 与系统 DatePicker，兼容非激活悬浮窗
struct TodoDateTrigger<Label: View>: View {
    let deadline: Date?
    let onSelect: (Date?) -> Void
    @ViewBuilder let label: (_ isOpen: Bool) -> Label

    @ViewState private var isOpen = false
    @ViewState private var anchorView: NSView?
    @ViewState private var panelController: AnchoredEditorPanelController?

    var body: some View {
        Button {
            if isOpen { close() } else { open() }
        } label: {
            label(isOpen)
                .background(EditorPanelAnchor { anchorView = $0 })
        }
        .buttonStyle(.plain)
        .notchFocusRing(radius: 12)
        .accessibilityHint("选择或清除截止时间")
        .onDisappear { close() }
        .onReceive(NotificationCenter.default.publisher(for: .notchClosePopovers)) { _ in
            if panelController != nil { close() }
        }
    }

    private func open() {
        guard let anchor = anchorView, let window = anchor.window else { return }
        let screenRect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let calendarView = TodoObsidianCalendarView(initialDate: deadline) { chosen in
            onSelect(chosen)
            close()
        }
        let controller = AnchoredEditorPanelController(
            anchorScreenRect: screenRect,
            panelWidth: TodoObsidianCalendarView.width,
            maxHeight: 352,
            owner: window,
            rootView: AnyView(calendarView),
            onDismiss: { close() }
        )
        panelController = controller
        isOpen = true
        controller.show()
    }

    private func close() {
        panelController?.close()
        panelController = nil
        isOpen = false
    }
}

/// 月历与时分共用同一选中时间，跨整点或跨月时保持预览和最终提交一致。
struct TodoObsidianCalendarView: View {
    static let width: CGFloat = 288
    let onCommit: (Date?) -> Void
    @ViewState private var selectedDate: Date
    @ViewState private var displayedMonth: Date
    @ViewState private var hoveredDate: Date?
    @ViewState private var hoveredPreset: String?
    @FocusState private var gridFocused: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    private let calendar = Calendar.current
    private static let weekdays = ["一", "二", "三", "四", "五", "六", "日"]

    init(initialDate: Date?, onCommit: @escaping (Date?) -> Void) {
        self.onCommit = onCommit
        let seed = initialDate ?? TodoItem.defaultDeadline()
        _selectedDate = ViewState(initialValue: seed)
        _displayedMonth = ViewState(initialValue: seed)
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                presetChip("今天 23:30") { applyPreset(TodoItem.defaultDeadline()) }
                presetChip("明天 23:30") {
                    if let next = calendar.date(byAdding: .day, value: 1, to: Date()) {
                        applyPreset(TodoItem.defaultDeadline(from: next))
                    }
                }
                presetChip("+1 小时") { applyPreset(Date().addingTimeInterval(3600)) }
            }
            HStack {
                NotchIconButton(systemName: "chevron.left", size: 24, helpText: "上个月") { stepMonth(-1) }
                Spacer()
                Text("\(calendar.component(.year, from: displayedMonth)) 年 \(calendar.component(.month, from: displayedMonth)) 月" as String)
                    .font(NotchType.calloutSemibold)
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.textPrimary)
                Spacer()
                NotchIconButton(systemName: "chevron.right", size: 24, helpText: "下个月") { stepMonth(1) }
            }

            monthGrid

            Rectangle().fill(NotchPalette.separatorColor(for: contrast)).frame(height: 1)
            HStack(spacing: 4) {
                Text(selectedDate, format: .dateTime.year().month(.twoDigits).day(.twoDigits))
                    .font(NotchType.captionMedium)
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.textSecondary)
                    .lineLimit(1)
                    .accessibilityLabel("已选日期")
                    .accessibilityValue(selectedDate.formatted(date: .complete, time: .omitted))
                Spacer(minLength: 2)
                timeStepper(.hour, unit: "小时", step: 1)
                Text(":").font(NotchType.calloutMono).foregroundStyle(NotchPalette.textSecondary)
                timeStepper(.minute, unit: "分钟", step: 5)
            }

            HStack(spacing: NotchSpace.xs) {
                Button("不设截止") { onCommit(nil) }
                    .buttonStyle(NotchButtonStyle(role: .secondary, compact: true))
                    .notchFocusRing(radius: 14)
                Spacer()
                Button("确定") { onCommit(roundedToMinute) }
                    .buttonStyle(NotchButtonStyle(role: .primary))
                    .keyboardShortcut(.defaultAction)
                    .notchFocusRing(radius: 14)
                    .accessibilityValue(roundedToMinute.formatted(date: .complete, time: .shortened))
            }
        }
        .modifier(EditorPopoverChrome(width: Self.width, padding: 10))
        .onAppear { gridFocused = true }
    }

    private var monthGrid: some View {
        let first = calendar.dateInterval(of: .month, for: displayedMonth)?.start ?? displayedMonth
        let offset = (calendar.component(.weekday, from: first) + 5) % 7
        let count = calendar.range(of: .day, in: .month, for: first)?.count ?? 0
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
            ForEach(Self.weekdays, id: \.self) { symbol in
                Text(symbol)
                    .font(NotchType.captionMedium)
                    .foregroundStyle(NotchPalette.popoverMetadata)
                    .frame(height: 16)
                    .accessibilityHidden(true)
            }
            ForEach(0..<42, id: \.self) { index in
                if index >= offset && index < offset + count,
                   let date = calendar.date(byAdding: .day, value: index - offset, to: first) {
                    dayButton(date)
                } else {
                    Color.clear.frame(height: 24).accessibilityHidden(true)
                }
            }
        }
        .focusable()
        .focused($gridFocused)
        .focusEffectDisabled()
        .notchHelp("用方向键选择日期，按回车确定")
        .accessibilityHint("用方向键选择日期，按回车确定")
        .onMoveCommand { direction in
            switch direction {
            case .left: shiftSelection(.day, by: -1)
            case .right: shiftSelection(.day, by: 1)
            case .up: shiftSelection(.day, by: -7)
            case .down: shiftSelection(.day, by: 7)
            default: break
            }
        }
    }

    private func dayButton(_ date: Date) -> some View {
        let selected = calendar.isDate(date, inSameDayAs: selectedDate)
        let today = calendar.isDateInToday(date)
        let shape = Circle()
        return Button {
            let hour = calendar.component(.hour, from: selectedDate)
            let minute = calendar.component(.minute, from: selectedDate)
            if let newDate = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) {
                applyPreset(newDate)
            }
            gridFocused = true
        } label: {
            Text("\(calendar.component(.day, from: date))")
                .font(NotchType.calloutMono)
                .foregroundStyle(selected ? NotchPalette.ink : today ? NotchPalette.accent : NotchPalette.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .background(selected ? NotchPalette.buttonBlue : hoveredDate == date ? NotchPalette.hoverOverlay : Color.clear, in: shape)
                .overlay {
                    if today && !selected {
                        shape.strokeBorder(NotchPalette.accent.opacity(0.75), lineWidth: 1)
                    } else if selected && gridFocused {
                        shape.strokeBorder(NotchPalette.textPrimary, lineWidth: 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hoveredDate = $0 ? date : (hoveredDate == date ? nil : hoveredDate) }
    }

    private var roundedToMinute: Date {
        calendar.dateInterval(of: .minute, for: selectedDate)?.start ?? selectedDate
    }

    private func stepMonth(_ delta: Int) {
        if let next = calendar.date(byAdding: .month, value: delta, to: displayedMonth) {
            displayedMonth = next
        }
    }

    private func applyPreset(_ date: Date) {
        selectedDate = date
        displayedMonth = date
    }

    private func shiftSelection(_ component: Calendar.Component, by delta: Int) {
        if let next = calendar.date(byAdding: component, value: delta, to: selectedDate) {
            applyPreset(next)
        }
    }

    private func presetChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(NotchType.captionMedium)
                .foregroundStyle(NotchPalette.textPrimary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 24)
                .background(hoveredPreset == title ? NotchPalette.selectedTintHover : NotchPalette.surface1,
                            in: Capsule(style: .circular))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredPreset = $0 ? title : (hoveredPreset == title ? nil : hoveredPreset) }
        .notchFocusRing(radius: 12)
    }

    private func timeStepper(_ component: Calendar.Component, unit: String, step: Int) -> some View {
        HStack(spacing: 2) {
            NotchIconButton(systemName: "minus", size: 24, helpText: "减少 \(step) \(unit)") {
                shiftSelection(component, by: -step)
            }
            Text(String(format: "%02d", calendar.component(component, from: selectedDate)))
                .font(NotchType.calloutMono)
                .foregroundStyle(NotchPalette.textPrimary)
                .frame(width: 20)
                .accessibilityLabel("\(calendar.component(component, from: selectedDate)) \(unit)")
            NotchIconButton(systemName: "plus", size: 24, helpText: "增加 \(step) \(unit)") {
                shiftSelection(component, by: step)
            }
        }
        .background(NotchPalette.surface1, in: Capsule(style: .circular))
    }
}
