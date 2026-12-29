import AppKit
import NotchPanelCore
import SwiftUI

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
        let tracker: NotchHoverTrackingView
        var geometry: NotchGeometrySnapshot
    }

    private let store: AppStore
    private var barEntries: [CGDirectDisplayID: DisplayBarEntry] = [:]
    private var activeDisplayID: CGDirectDisplayID?
    private var hoveredDisplayID: CGDirectDisplayID?
    private var fallbackGeometry: NotchGeometrySnapshot
    private var hoverPanel: NonActivatingPanel?
    private let hoverMorph = NotchShellMorphAnimator()
    private var hoverPanelShown = false
    private var workspaceVisible = false
    private var hoverTarget: CGRect?
    private var reminderAnchor: (id: UUID, screen: CGDirectDisplayID)?
    private var reminderPanel: NonActivatingPanel?
    private var reminderPlacement: NotchReminderPlacement?
    private var hoverResize: NSViewAnimation?
    private var screenObserver: NSObjectProtocol?
    private var floatingState: NotchPanelObservation<Void>?

    var onToggleWorkspaceOnDisplay: ((CGDirectDisplayID, WorkspaceTab?) -> Void)?
    public var onScreensChanged: (() -> Void)?

    public init(store: AppStore) {
        self.store = store
        self.fallbackGeometry = NotchGeometrySnapshot.forScreen()
    }

    public func start() {
        guard screenObserver == nil else { return }
        syncDisplayBars()
        setupHoverPanel()
        setupReminderPanel()
        observeScreenChanges()
        startStateSync()
    }

    public func stop() {
        floatingState = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        barEntries.values.forEach { $0.panel.orderOut(nil) }
        barEntries.removeAll()
        stopHoverResize()
        hoverPanel?.orderOut(nil)
        hoverPanelShown = false
        workspaceVisible = false
        hoverMorph.cancel(shell: hoverPanel?.contentView, content: hoverPanel?.contentView?.subviews.first)
        reminderPanel?.withdrawReminder()
        reminderPanel = nil
        store.inlineReminderID = nil
        reminderPlacement = nil
        reminderAnchor = nil
    }

    public var currentActiveDisplayID: CGDirectDisplayID? { activeDisplayID }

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
        guard barEntries[displayID] != nil, activeDisplayID != displayID else { return }
        activeDisplayID = displayID
        if store.activeReminder != nil { syncReminder() }
    }

    /// 快捷键唤出时自动定位到当前鼠标所在屏幕
    @discardableResult
    public func activateScreenUnderMouse() -> NotchGeometrySnapshot {
        if let entry = entry(containing: NSEvent.mouseLocation) {
            setActiveDisplay(entry.displayID)
            return entry.geometry
        }
        if let mainID = NSScreen.main?.notchDisplayID, let entry = barEntries[mainID] {
            setActiveDisplay(entry.displayID)
            return entry.geometry
        }
        return currentGeometry
    }

    public func isPointInsideAnyNotchBar(_ point: NSPoint) -> Bool {
        barEntries.values.contains { $0.geometry.collapsedBarFrame.contains(point) }
    }

    private func entry(containing point: NSPoint) -> DisplayBarEntry? {
        barEntries.values.first { $0.geometry.screenFrame.contains(point) }
    }

    private var hoverEntry: DisplayBarEntry? {
        hoveredDisplayID.flatMap { barEntries[$0] }
            ?? entry(containing: NSEvent.mouseLocation)
            ?? activeDisplayID.flatMap { barEntries[$0] }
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

            let ringRect = CGRect(
                x: NotchGeometrySnapshot.ringLeadingPadding,
                y: 0,
                width: NotchGeometrySnapshot.fixedLeftExtension - NotchGeometrySnapshot.ringLeadingPadding,
                height: frame.height
            )

            if var existing = barEntries[displayID] {
                if existing.geometry != geometry {
                    existing.geometry = geometry
                    existing.host.rootView = makeBarContainer(displayID: displayID, geometry: geometry)
                    existing.tracker.trackingRectInBounds = ringRect
                    barEntries[displayID] = existing
                }
                if existing.panel.frame != frame { existing.panel.setFrame(frame, display: true) }
                if !existing.panel.isVisible { existing.panel.orderFrontRegardless() }
            } else {
                let panel = NotchBarPanel(
                    contentRect: frame,
                    styleMask: [.borderless, .nonactivatingPanel],
                    backing: .buffered,
                    defer: false
                )
                panel.animationBehavior = .none
                panel.allowsKeyWindow = false
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.hasShadow = false
                panel.ignoresMouseEvents = false
                panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                panel.hidesOnDeactivate = false

                let host = NSHostingView(rootView: makeBarContainer(displayID: displayID, geometry: geometry))
                panel.barHost = host
                let tracker = NotchHoverTrackingView.wrap(
                    host,
                    frame: CGRect(origin: .zero, size: frame.size),
                    trackingRect: ringRect
                ) { [weak self] hovering in
                    self?.handleRingHover(displayID: displayID, hovering: hovering)
                }
                panel.contentView = tracker
                panel.setFrame(frame, display: true)
                panel.orderFrontRegardless()

                barEntries[displayID] = DisplayBarEntry(
                    displayID: displayID,
                    panel: panel,
                    host: host,
                    tracker: tracker,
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
            store.handleNotchHover(false)
            store.handlePopoverHover(false)
        }
        if activeDisplayID == nil {
            activeDisplayID = NSScreen.main?.notchDisplayID ?? screens.first?.notchDisplayID
        }
        fallbackGeometry = currentGeometry
    }

    private func handleRingHover(displayID: CGDirectDisplayID, hovering: Bool) {
        let hasIndicator = (store.settings.agentMonitor.enabled && !store.quotaBarSlots.isEmpty) || store.isRecording
        if hovering && hasIndicator {
            let moved = hoverPanelShown && hoveredDisplayID != displayID
            hoveredDisplayID = displayID
            store.handleNotchHover(true)
            if moved { syncFloatingPanels() }
        } else if !hovering && hoveredDisplayID == displayID {
            store.handleNotchHover(false)
        }
    }

    private func makeBarContainer(displayID: CGDirectDisplayID, geometry: NotchGeometrySnapshot) -> NotchBarContainerView {
        NotchBarContainerView(
            store: store,
            geometry: geometry,
            onTap: { [weak self] tab in
                self?.onToggleWorkspaceOnDisplay?(displayID, tab)
            },
            onHoverChange: { _ in }
        )
    }

    private func setupHoverPanel() {
        let geometry = currentGeometry
        let frame = geometry.hoverPopoverFrame(height: 100)
        let panel = NonActivatingPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.animationBehavior = .none
        panel.allowsKeyWindow = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false

        let host = NSHostingView(hoverContent: HoverPopoverHostView(store: store, geometry: geometry) { [weak self] in
            guard let self else { return }
            let target = self.hoveredDisplayID ?? self.activeDisplayID ?? self.barEntries.keys.first
            if let target { self.onToggleWorkspaceOnDisplay?(target, nil) }
        })
        panel.contentView = NotchHoverTrackingView.wrap(host, frame: CGRect(origin: .zero, size: frame.size)) { [weak self] in
            self?.store.handlePopoverHover($0)
        }
        panel.contentView?.wantsLayer = true
        host.wantsLayer = true
        panel.acceptsClick = { [weak self, weak shell = panel.contentView, weak host] point in
            guard let self, let shell, let host else { return false }
            return self.hoverMorph.acceptsClick(at: point, shell: shell, content: host)
        }
        hoverPanel = panel
    }

    private func setupReminderPanel() {
        let frame = currentGeometry.belowNotchFloatingFrame(width: 376, height: 68)
        let panel = NonActivatingPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.animationBehavior = .none
        panel.allowsKeyWindow = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false

        let host = NSHostingView(rootView: ReminderToastHostView(store: store, event: nil))
        panel.contentView = host
        panel.acceptsClick = { [weak panel] _ in
            guard let panel else { return false }
            return !panel.ignoresMouseEvents && panel.alphaValue >= 0.25
        }
        reminderPanel = panel
    }

    private func observeScreenChanges() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                if self?.screenObserver != nil { self?.repositionForCurrentScreen() }
            }
        }
    }

    public func repositionForCurrentScreen() {
        syncDisplayBars()
        syncFloatingPanels()
        onScreensChanged?()
    }

    private func startStateSync() {
        floatingState = NotchPanelObservation { [store] in
            _ = store.isWorkspaceExpanded
            _ = store.activeReminder
            // 折叠状态下无须因额度、录音等高频更新触发浮窗尺寸计算。
            guard store.isHoverPopoverVisible else { return }
            _ = store.agentSnapshot
            _ = store.refreshingQuotaSources
            _ = store.settings.agentMonitor
            _ = store.isRecording
        } update: { [weak self] in self?.syncFloatingPanels() }
    }

    /// 收起请求早于真实窗口退场，完成后再释放浮窗位置，避免在面板中途弹出提醒。
    func setWorkspaceVisible(_ visible: Bool) {
        guard workspaceVisible != visible else { return }
        workspaceVisible = visible
        syncFloatingPanels()
    }

    private func syncFloatingPanels() {
        syncReminder()
        guard let panel = hoverPanel, let shell = panel.contentView,
              let host = shell.subviews.first as? NSHostingView<HoverPopoverHostView> else { return }
        // 接管时即使悬停窗已进入收起动画，也必须在本轮移除。
        if workspaceVisible || store.isWorkspaceExpanded || store.activeReminder != nil {
            guard hoverPanelShown || hoverMorph.running || panel.isVisible else { return }
            hoverPanelShown = false
            stopHoverResize()
            panel.ignoresMouseEvents = true
            panel.orderOut(nil)
            hoverMorph.cancel(shell: shell, content: host)
            return
        }
        if store.isHoverPopoverVisible {
            let entry = hoverEntry
            let frame = host.hoverFrame(on: entry?.geometry ?? currentGeometry, alignedTo: entry?.panel.frame)
            if hoverPanelShown && hoverTarget == frame { return }
            let moved = panel.frame.minX != frame.minX || panel.frame.width != frame.width || panel.frame.maxY != frame.maxY
            hoverTarget = frame
            if hoverPanelShown && !moved {
                resizeHoverPanel()
                return
            }
            stopHoverResize()
            panel.ignoresMouseEvents = false
            hoverPanelShown = true
            // 同屏反向先接上未完成的外形，等打开后再把高度调到最新内容。
            if moved || (!hoverMorph.running && panel.frame != frame) {
                hoverMorph.cancel(shell: shell, content: host)
                panel.setFrame(frame, display: false)
            }
            shell.layoutSubtreeIfNeeded()
            hoverMorph.run(opening: true, surface: .popover, shell: shell, content: host) { [weak self] in
                self?.resizeHoverPanel()
            }
            panel.orderFrontRegardless()
        } else if hoverPanelShown {
            hoverPanelShown = false
            stopHoverResize()
            panel.ignoresMouseEvents = true
            hoverMorph.run(opening: false, surface: .popover, shell: shell, content: host) { [weak self] in
                guard let self, !self.hoverPanelShown, let panel = self.hoverPanel else { return }
                panel.orderOut(nil)
                self.hoverMorph.cancel(shell: panel.contentView, content: panel.contentView?.subviews.first)
            }
        }
    }

    private func stopHoverResize() {
        hoverResize?.stop()
        hoverResize = nil
    }

    private func resizeHoverPanel() {
        guard hoverPanelShown, !hoverMorph.running, let panel = hoverPanel, let frame = hoverTarget else { return }
        stopHoverResize()
        guard panel.frame != frame else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || panel.frame.midX != frame.midX || panel.frame.maxY != frame.maxY {
            panel.setFrame(frame, display: true)
        } else {
            let resize = NSViewAnimation(viewAnimations: [[
                .target: panel, .startFrame: NSValue(rect: panel.frame), .endFrame: NSValue(rect: frame)
            ]])
            resize.duration = NotchMotion.fastDuration
            resize.animationCurve = .easeOut
            resize.animationBlockingMode = .nonblocking
            hoverResize = resize
            resize.start()
        }
    }

    private func syncReminder() {
        guard let panel = reminderPanel, let host = panel.contentView as? NSHostingView<ReminderToastHostView> else { return }
        guard let event = store.activeReminder else {
            if store.inlineReminderID != nil { store.inlineReminderID = nil }
            reminderAnchor = nil
            reminderPlacement = nil
            panel.showReminder(at: nil)
            return
        }
        if reminderAnchor?.id != event.id || reminderAnchor.flatMap({ barEntries[$0.screen] }) == nil {
            let display = entry(containing: NSEvent.mouseLocation)?.displayID ?? activeDisplayID
            reminderAnchor = display.map { (event.id, $0) }
        }
        let geometry = reminderAnchor.flatMap { barEntries[$0.screen]?.geometry } ?? currentGeometry
        if host.rootView.event != event {
            if host.rootView.event?.id != event.id { reminderPlacement = nil }
            host.rootView = ReminderToastHostView(store: store, event: event)
            host.layoutSubtreeIfNeeded()
        }
        let screen = NSScreen.screens.first { $0.notchDisplayID == reminderAnchor?.screen }
        let sameScreen = currentGeometry.screenFrame == geometry.screenFrame
        let workspace = sameScreen && (workspaceVisible || store.isWorkspaceExpanded)
            ? geometry.workspacePanelFrame(width: NotchTheme.panelWidth, height: NotchTheme.panelHeight)
            : nil
        let layout = NotchReminderPlacement(
            geometry: geometry, visibleFrame: screen?.visibleFrame ?? geometry.screenFrame,
            workspace: workspace, size: host.fittingSize
        )
        let presented = store.inlineReminderID == event.id || (panel.isVisible && !panel.ignoresMouseEvents)
        guard !presented || layout != reminderPlacement else { return }
        reminderPlacement = layout
        if let target = layout.floatingFrame(avoiding: NSEvent.mouseLocation) {
            store.inlineReminderID = nil
            panel.showReminder(at: target)
        } else {
            panel.withdrawReminder()
            store.inlineReminderID = event.id
        }
    }
}
