import AppKit
import NotchPanelCore
import SwiftUI

/// 无焦点悬浮面板基类：点击不抢占前台应用焦点，允许键盘输入时由子类按需开启，并补齐非激活窗内的标准编辑快捷键。
final class NonActivatingPanel: NSPanel {
    var allowsKeyWindow: Bool = false

    override var canBecomeKey: Bool { allowsKeyWindow }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleStandardEditingKeyEquivalent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private func handleStandardEditingKeyEquivalent(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              let chars = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let selector: Selector?
        if flags == .command {
            switch chars {
            case "v": selector = #selector(NSText.paste(_:))
            case "c": selector = #selector(NSText.copy(_:))
            case "x": selector = #selector(NSText.cut(_:))
            case "a": selector = #selector(NSText.selectAll(_:))
            case "z": selector = Selector(("undo:"))
            default: selector = nil
            }
        } else if flags == [.command, .shift], chars == "z" {
            selector = Selector(("redo:"))
        } else {
            selector = nil
        }

        guard let selector else { return false }
        if let responder = firstResponder, responder.tryToPerform(selector, with: self) {
            return true
        }
        return NSApp.sendAction(selector, to: nil, from: self)
    }
}

extension NSScreen {
    var notchDisplayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) } ?? 0
    }
}

/// 负责多屏常驻刘海条、悬停状态气泡、待办提醒浮窗三个无焦点 AppKit 窗口。
/// 每块已连接显示器均各自挂载一枚常驻刘海条；点击哪块屏或在鼠标所在屏按快捷键，工作台与浮窗即跟随该屏呈现。
@MainActor
public final class NotchWindowController {
    private struct DisplayBarEntry {
        let displayID: CGDirectDisplayID
        let panel: NonActivatingPanel
        let host: NSHostingView<NotchBarContainerView>
        var geometry: NotchGeometrySnapshot
    }

    private let store: AppStore
    private var barEntries: [CGDirectDisplayID: DisplayBarEntry] = [:]
    private var activeDisplayID: CGDirectDisplayID?
    private var hoveredDisplayID: CGDirectDisplayID?
    private var fallbackGeometry: NotchGeometrySnapshot
    private var hoverPanel: NonActivatingPanel?
    private var reminderPanel: NonActivatingPanel?
    private var screenObserver: NSObjectProtocol?
    private var observationTask: Task<Void, Never>?

    public var onToggleWorkspaceOnDisplay: ((CGDirectDisplayID) -> Void)?
    public var onScreensChanged: (() -> Void)?

    public init(store: AppStore) {
        self.store = store
        self.fallbackGeometry = NotchGeometrySnapshot.forScreen()
    }

    public func start() {
        syncDisplayBars()
        setupHoverPanel()
        setupReminderPanel()
        observeScreenChanges()
        startStateSync()
    }

    public func stop() {
        observationTask?.cancel()
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        barEntries.values.forEach { $0.panel.orderOut(nil) }
        barEntries.removeAll()
        hoverPanel?.orderOut(nil)
        reminderPanel?.orderOut(nil)
    }

    public var currentActiveDisplayID: CGDirectDisplayID? {
        activeDisplayID
    }

    public var currentGeometry: NotchGeometrySnapshot {
        if let activeDisplayID, let entry = barEntries[activeDisplayID] {
            return entry.geometry
        }
        if let mouseEntry = entry(containing: NSEvent.mouseLocation) {
            return mouseEntry.geometry
        }
        if let mainID = NSScreen.main?.notchDisplayID, let entry = barEntries[mainID] {
            return entry.geometry
        }
        return barEntries.values.first?.geometry ?? fallbackGeometry
    }

    public func setActiveDisplay(_ displayID: CGDirectDisplayID) {
        guard barEntries[displayID] != nil else { return }
        activeDisplayID = displayID
    }

    /// 快捷键唤出时自动定位到当前鼠标所在屏幕
    @discardableResult
    public func activateScreenUnderMouse() -> NotchGeometrySnapshot {
        if let entry = entry(containing: NSEvent.mouseLocation) {
            activeDisplayID = entry.displayID
            return entry.geometry
        }
        if let mainID = NSScreen.main?.notchDisplayID, let entry = barEntries[mainID] {
            activeDisplayID = entry.displayID
            return entry.geometry
        }
        return currentGeometry
    }

    public func isPointInsideAnyNotchBar(_ point: NSPoint) -> Bool {
        barEntries.values.contains { $0.geometry.collapsedBarFrame.contains(point) }
    }

    private func entry(containing point: NSPoint) -> DisplayBarEntry? {
        if let match = barEntries.values.first(where: { $0.geometry.screenFrame.contains(point) }) {
            return match
        }
        return nil
    }

    private func geometryForFloatingPanel(preferHovered: Bool) -> NotchGeometrySnapshot {
        if preferHovered, let hoveredDisplayID, let entry = barEntries[hoveredDisplayID] {
            return entry.geometry
        }
        if let mouseEntry = entry(containing: NSEvent.mouseLocation) {
            return mouseEntry.geometry
        }
        return currentGeometry
    }

    private func syncDisplayBars() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            fallbackGeometry = NotchGeometrySnapshot.forScreen(nil)
            return
        }

        var validIDs = Set<CGDirectDisplayID>()
        for screen in screens {
            let displayID = screen.notchDisplayID
            validIDs.insert(displayID)
            let geometry = NotchGeometrySnapshot.forScreen(screen)
            let frame = geometry.collapsedBarFrame

            if var existing = barEntries[displayID] {
                existing.geometry = geometry
                existing.panel.setFrame(frame, display: true)
                existing.host.rootView = makeBarContainer(displayID: displayID, geometry: geometry)
                existing.panel.orderFrontRegardless()
                barEntries[displayID] = existing
            } else {
                let panel = NonActivatingPanel(
                    contentRect: frame,
                    styleMask: [.borderless, .nonactivatingPanel],
                    backing: .buffered,
                    defer: false
                )
                panel.allowsKeyWindow = false
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.hasShadow = false
                panel.ignoresMouseEvents = false
                panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                panel.hidesOnDeactivate = false

                let host = NSHostingView(rootView: makeBarContainer(displayID: displayID, geometry: geometry))
                host.frame = CGRect(origin: .zero, size: frame.size)
                host.autoresizingMask = [.width, .height]
                panel.contentView = host
                panel.setFrame(frame, display: true)
                panel.orderFrontRegardless()

                barEntries[displayID] = DisplayBarEntry(
                    displayID: displayID,
                    panel: panel,
                    host: host,
                    geometry: geometry
                )
            }
        }

        for obsoleteID in barEntries.keys where !validIDs.contains(obsoleteID) {
            barEntries[obsoleteID]?.panel.orderOut(nil)
            barEntries.removeValue(forKey: obsoleteID)
        }

        if let activeDisplayID, !validIDs.contains(activeDisplayID) {
            self.activeDisplayID = nil
        }
        if let hoveredDisplayID, !validIDs.contains(hoveredDisplayID) {
            self.hoveredDisplayID = nil
        }
        if activeDisplayID == nil {
            activeDisplayID = NSScreen.main?.notchDisplayID ?? screens.first?.notchDisplayID
        }
        fallbackGeometry = currentGeometry
    }

    private func makeBarContainer(displayID: CGDirectDisplayID, geometry: NotchGeometrySnapshot) -> NotchBarContainerView {
        NotchBarContainerView(
            store: store,
            geometry: geometry,
            onTap: { [weak self] in
                self?.onToggleWorkspaceOnDisplay?(displayID)
            },
            onHoverChange: { [weak self] hovering in
                guard let self else { return }
                if hovering {
                    self.hoveredDisplayID = displayID
                    self.store.handleNotchHover(true)
                } else if self.hoveredDisplayID == displayID {
                    self.hoveredDisplayID = nil
                    self.store.handleNotchHover(false)
                }
            }
        )
    }

    private func setupHoverPanel() {
        let frame = currentGeometry.belowNotchFloatingFrame(width: 320, height: 150)
        let panel = NonActivatingPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.allowsKeyWindow = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false

        let host = NSHostingView(rootView: HoverPopoverHostView(store: store) { [weak self] in
            guard let self else { return }
            let target = self.hoveredDisplayID ?? self.activeDisplayID ?? self.barEntries.keys.first
            if let target {
                self.onToggleWorkspaceOnDisplay?(target)
            }
        })
        panel.contentView = host
        hoverPanel = panel
    }

    private func setupReminderPanel() {
        let frame = currentGeometry.belowNotchFloatingFrame(width: 360, height: 74)
        let panel = NonActivatingPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.allowsKeyWindow = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false

        let host = NSHostingView(rootView: ReminderToastHostView(store: store))
        panel.contentView = host
        reminderPanel = panel
    }

    private func observeScreenChanges() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.repositionForCurrentScreen()
            }
        }
    }

    public func repositionForCurrentScreen() {
        syncDisplayBars()
        syncFloatingPanels()
        onScreensChanged?()
    }

    private func startStateSync() {
        observationTask?.cancel()
        observationTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                self.syncFloatingPanels()
                await withCheckedContinuation { continuation in
                    withObservationTracking {
                        _ = self.store.isHoverPopoverVisible
                        _ = self.store.activeReminder
                        _ = self.store.agentSnapshot
                        _ = self.store.settings.agentMonitor
                        _ = self.store.isRecording
                    } onChange: {
                        continuation.resume()
                    }
                }
            }
        }
    }

    private func syncFloatingPanels() {
        if let panel = reminderPanel {
            if store.activeReminder != nil {
                let geom = geometryForFloatingPanel(preferHovered: false)
                let targetSize = panel.contentView?.fittingSize ?? CGSize(width: 360, height: 74)
                let frame = geom.belowNotchFloatingFrame(
                    width: max(360, targetSize.width),
                    height: max(68, targetSize.height)
                )
                panel.setFrame(frame, display: true)
                panel.orderFrontRegardless()
            } else {
                panel.orderOut(nil)
            }
        }

        if let panel = hoverPanel {
            if store.isHoverPopoverVisible && store.activeReminder == nil && !store.isWorkspaceExpanded {
                let geom = geometryForFloatingPanel(preferHovered: true)
                let targetSize = panel.contentView?.fittingSize ?? CGSize(width: 320, height: 140)
                let frame = geom.belowNotchFloatingFrame(
                    width: 320,
                    height: max(56, min(320, targetSize.height))
                )
                panel.setFrame(frame, display: true)
                panel.orderFrontRegardless()
            } else {
                panel.orderOut(nil)
            }
        }
    }
}

private struct NotchBarContainerView: View {
    let store: AppStore
    let geometry: NotchGeometrySnapshot
    let onTap: () -> Void
    let onHoverChange: (Bool) -> Void

    var body: some View {
        NotchBarView(
            geometry: geometry,
            isRecording: store.isRecording,
            isRecordingPaused: store.isRecordingPaused,
            isAIMonitorEnabled: store.settings.agentMonitor.enabled,
            barSlots: store.quotaBarSlots,
            completionEvent: store.lastCompletedAgent,
            onTap: onTap,
            onHoverChange: onHoverChange
        )
        .contextMenu {
            Button(store.isWorkspaceExpanded ? "收起工作台" : "展开工作台") {
                onTap()
            }
            Button(store.isRecording ? "停止录音" : "开始录音 (\(store.recordingSourceMode.shortBadge))") {
                Task { await store.toggleRecording() }
            }
            if store.services.isMockMode {
                Divider()
                Button("打开前端调试面板") {
                    store.expandWorkspace()
                    store.isPreviewDrawerOpen = true
                }
            }
            Divider()
            Button("退出 NotchPanel") {
                NSApplication.shared.terminate(nil)
            }
        }
    }
}

private struct HoverPopoverHostView: View {
    let store: AppStore
    let onOpen: () -> Void

    var body: some View {
        NotchHoverPopoverView(
            snapshot: store.agentSnapshot,
            barSlots: store.quotaBarSlots,
            isAIMonitorEnabled: store.settings.agentMonitor.enabled,
            isRecording: store.isRecording,
            recordingSourceMode: store.recordingSourceMode,
            recordingElapsed: store.recordingElapsed,
            onOpenWorkspace: onOpen
        )
    }
}

private struct ReminderToastHostView: View {
    let store: AppStore

    var body: some View {
        if let event = store.activeReminder {
            TodoReminderToastView(
                event: event,
                onComplete: { store.completeActiveReminder() },
                onSnooze: { store.snoozeActiveReminder(minutes: 10) },
                onDismiss: { store.dismissActiveReminder() }
            )
        } else {
            Color.clear.frame(width: 1, height: 1)
        }
    }
}
