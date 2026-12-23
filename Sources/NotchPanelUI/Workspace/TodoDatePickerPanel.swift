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
    @ViewState private var panelController: TodoDateFloatingPanelController?

    var body: some View {
        Button {
            if isOpen { close() } else { open() }
        } label: {
            label(isOpen)
                .background(TodoDateAnchorFinder { anchorView = $0 })
        }
        .buttonStyle(.plain)
        .onDisappear { close() }
    }

    private func open() {
        guard let anchor = anchorView, let window = anchor.window else { return }
        let screenRect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let controller = TodoDateFloatingPanelController(
            initialDate: deadline,
            anchorScreenRect: screenRect,
            onCommit: { chosen in
                onSelect(chosen)
                close()
            },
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

private struct TodoDateAnchorFinder: NSViewRepresentable {
    let onResolve: (NSView) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onResolve(view) }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { onResolve(nsView) }
    }
}

@MainActor
private final class TodoDateFloatingPanelController {
    private let initialDate: Date?
    private let anchorScreenRect: CGRect
    private let onCommit: (Date?) -> Void
    private let onDismiss: () -> Void
    private var panel: NonActivatingPanel?
    private var localKeyMonitor: Any?
    private var localClickMonitor: Any?
    private var globalClickMonitor: Any?

    private static let panelSize = CGSize(width: 248, height: 334)

    init(
        initialDate: Date?,
        anchorScreenRect: CGRect,
        onCommit: @escaping (Date?) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.initialDate = initialDate
        self.anchorScreenRect = anchorScreenRect
        self.onCommit = onCommit
        self.onDismiss = onDismiss
    }

    func show() {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(anchorScreenRect.origin) })
            ?? NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let width = Self.panelSize.width
        let height = Self.panelSize.height
        let gap: CGFloat = 6

        let aboveY = anchorScreenRect.maxY + gap
        let belowY = anchorScreenRect.minY - gap - height
        let originY: CGFloat = (aboveY + height <= visibleFrame.maxY - 8)
            ? aboveY
            : (belowY >= visibleFrame.minY + 8 ? belowY : max(visibleFrame.minY + 8, min(aboveY, visibleFrame.maxY - height - 8)))
        let originX = max(visibleFrame.minX + 10, min(anchorScreenRect.maxX - width, visibleFrame.maxX - width - 10))
        let frame = CGRect(x: round(originX), y: round(originY), width: width, height: height)

        let floating = NonActivatingPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        floating.isOpaque = false
        floating.backgroundColor = .clear
        floating.hasShadow = true
        floating.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
        floating.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        floating.hidesOnDeactivate = false

        let hosting = NSHostingView(rootView: TodoObsidianCalendarView(initialDate: initialDate, onCommit: onCommit))
        hosting.frame = CGRect(origin: .zero, size: frame.size)
        floating.contentView = hosting
        floating.alphaValue = 0
        floating.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            floating.animator().alphaValue = 1
        }
        panel = floating
        NotchDropdownRegistry.activePanelCount += 1
        installMonitors()
    }

    func close() {
        removeMonitors()
        if let popup = panel {
            popup.orderOut(nil)
            panel = nil
            NotchDropdownRegistry.activePanelCount = max(0, NotchDropdownRegistry.activePanelCount - 1)
        }
    }

    private func installMonitors() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.onDismiss(); return nil }
            return event
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let panel = self.panel else { return event }
            let pt = NSEvent.mouseLocation
            if !panel.frame.contains(pt) && !self.anchorScreenRect.contains(pt) { self.onDismiss() }
            return event
        }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.panel else { return }
                if !panel.frame.contains(NSEvent.mouseLocation) { self.onDismiss() }
            }
        }
    }

    private func removeMonitors() {
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
        if let m = localClickMonitor { NSEvent.removeMonitor(m); localClickMonitor = nil }
        if let m = globalClickMonitor { NSEvent.removeMonitor(m); globalClickMonitor = nil }
    }
}

/// 自绘黑曜石月历与时分选择器：支持跨月切换、快捷预设、今日高亮与 5 分钟步进
private struct TodoObsidianCalendarView: View {
    let onCommit: (Date?) -> Void

    @ViewState private var selectedDate: Date
    @ViewState private var displayedMonth: Date
    @ViewState private var selectedHour: Int
    @ViewState private var selectedMinute: Int
    @ViewState private var hoveredDayKey: String?

    private let calendar: Calendar = {
        var cal = Calendar.current
        cal.firstWeekday = 2
        return cal
    }()

    private static let weekdaySymbols = ["一", "二", "三", "四", "五", "六", "日"]

    init(initialDate: Date?, onCommit: @escaping (Date?) -> Void) {
        self.onCommit = onCommit
        let seed = initialDate ?? TodoItem.defaultDeadline()
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: seed)
        let monthStart = cal.date(from: DateComponents(year: comps.year, month: comps.month, day: 1)) ?? seed
        _selectedDate = ViewState(initialValue: seed)
        _displayedMonth = ViewState(initialValue: monthStart)
        _selectedHour = ViewState(initialValue: comps.hour ?? 23)
        _selectedMinute = ViewState(initialValue: comps.minute ?? 30)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 5) {
                presetChip("今天 23:30") { applyPreset(TodoItem.defaultDeadline()) }
                presetChip("明天 23:30") {
                    if let t = calendar.date(byAdding: .day, value: 1, to: Date()) {
                        applyPreset(TodoItem.defaultDeadline(from: t))
                    }
                }
                presetChip("+1 小时") { applyPreset(Date().addingTimeInterval(3600)) }
            }

            HStack {
                navArrowButton("chevron.left") { stepMonth(-1) }
                Spacer()
                Text(monthTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(NotchTheme.textPrimary)
                Spacer()
                navArrowButton("chevron.right") { stepMonth(1) }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                ForEach(Self.weekdaySymbols, id: \.self) { sym in
                    Text(sym)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(NotchTheme.textTertiary)
                        .frame(height: 15)
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                ForEach(monthGridCells) { cell in
                    if let date = cell.date {
                        dayButton(cell: cell, date: date)
                    } else {
                        Color.clear.frame(height: 21)
                    }
                }
            }

            Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

            HStack(spacing: 6) {
                Text("时间")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(NotchTheme.textTertiary)
                Spacer()
                timeStepper(value: selectedHour, range: 0...23, step: 1) { selectedHour = $0 }
                Text(":")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(NotchTheme.textTertiary)
                timeStepper(value: selectedMinute, range: 0...59, step: 5) { selectedMinute = $0 }
            }

            HStack(spacing: 8) {
                Button("不设截止") { onCommit(nil) }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(NotchTheme.textSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10)
                    .frame(height: 25)
                    .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).strokeBorder(NotchTheme.subtleBorder, lineWidth: 0.6))
                    .buttonStyle(.plain)

                Spacer()

                Button("确定") { onCommit(composedDate()) }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 14)
                    .frame(height: 25)
                    .background(NotchTheme.controlAccent, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                    .buttonStyle(.plain)
            }
        }
        .padding(11)
        .frame(width: 248, height: 334)
        .background {
            ZStack {
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                NotchTheme.popoverGraphite.opacity(0.96)
            }
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.75)
        )
        .preferredColorScheme(.dark)
    }

    private func dayButton(cell: DayCell, date: Date) -> some View {
        let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
        let isToday = calendar.isDateInToday(date)
        let isHovered = hoveredDayKey == cell.id
        return Button {
            selectedDate = date
        } label: {
            Text("\(cell.dayNumber)")
                .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular, design: .monospaced))
                .foregroundStyle(
                    isSelected
                        ? Color(red: 0.07, green: 0.08, blue: 0.10)
                        : (isToday ? NotchTheme.controlAccent : NotchTheme.textPrimary.opacity(0.88))
                )
                .frame(maxWidth: .infinity)
                .frame(height: 21)
                .background(
                    isSelected
                        ? Color(red: 0.93, green: 0.95, blue: 0.97)
                        : (isHovered ? Color.white.opacity(0.09) : Color.clear),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .overlay {
                    if isToday && !isSelected {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(NotchTheme.controlAccent.opacity(0.55), lineWidth: 0.8)
                    }
                }
        }
        .buttonStyle(.plain)
        .onHover { hoveredDayKey = $0 ? cell.id : (hoveredDayKey == cell.id ? nil : hoveredDayKey) }
    }

    private var monthTitle: String {
        let comps = calendar.dateComponents([.year, .month], from: displayedMonth)
        return "\(comps.year ?? 2026) 年 \(comps.month ?? 1) 月"
    }

    private struct DayCell: Identifiable {
        let id: String
        let date: Date?
        let dayNumber: Int
    }

    private var monthGridCells: [DayCell] {
        guard let range = calendar.range(of: .day, in: .month, for: displayedMonth),
              let first = calendar.date(from: calendar.dateComponents([.year, .month], from: displayedMonth)) else {
            return []
        }
        let leadingBlanks = (calendar.component(.weekday, from: first) + 5) % 7
        var cells: [DayCell] = (0..<leadingBlanks).map { DayCell(id: "pre-\($0)", date: nil, dayNumber: 0) }
        for day in range {
            cells.append(DayCell(
                id: "d-\(monthTitle)-\(day)",
                date: calendar.date(byAdding: .day, value: day - 1, to: first),
                dayNumber: day
            ))
        }
        while cells.count < 42 {
            cells.append(DayCell(id: "post-\(cells.count)", date: nil, dayNumber: 0))
        }
        return cells
    }

    private func stepMonth(_ delta: Int) {
        if let next = calendar.date(byAdding: .month, value: delta, to: displayedMonth) {
            displayedMonth = next
        }
    }

    private func applyPreset(_ date: Date) {
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        selectedDate = date
        selectedHour = comps.hour ?? 23
        selectedMinute = comps.minute ?? 30
        if let m = calendar.date(from: DateComponents(year: comps.year, month: comps.month, day: 1)) {
            displayedMonth = m
        }
    }

    private func composedDate() -> Date {
        var comps = calendar.dateComponents([.year, .month, .day], from: selectedDate)
        comps.hour = selectedHour
        comps.minute = selectedMinute
        comps.second = 0
        return calendar.date(from: comps) ?? selectedDate
    }

    private func presetChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(NotchTheme.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: 22)
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(NotchTheme.subtleBorder, lineWidth: 0.6))
            .buttonStyle(.plain)
    }

    private func navArrowButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(NotchTheme.textSecondary)
                .frame(width: 22, height: 22)
                .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func timeStepper(value: Int, range: ClosedRange<Int>, step: Int, onChange: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 1) {
            Button {
                let next = value - step
                onChange(next < range.lowerBound ? range.upperBound - (range.upperBound % step) : next)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(NotchTheme.textTertiary)
                    .frame(width: 14, height: 22)
            }
            .buttonStyle(.plain)

            Text(String(format: "%02d", value))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(NotchTheme.textPrimary)
                .frame(width: 18)

            Button {
                let next = value + step
                onChange(next > range.upperBound ? range.lowerBound : next)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(NotchTheme.textTertiary)
                    .frame(width: 14, height: 22)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 2)
        .frame(height: 24)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(NotchTheme.subtleBorder, lineWidth: 0.6))
    }
}
