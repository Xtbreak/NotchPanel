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
    private var hoverTarget: CGRect?
    private var reminderAnchor: (id: UUID, screen: CGDirectDisplayID)?
    private var reminderPanel: NonActivatingPanel?
    private var hoverResize: NSViewAnimation?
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
        stopHoverResize()
        hoverPanel?.orderOut(nil)
        hoverPanelShown = false
        hoverMorph.cancel(shell: hoverPanel?.contentView, content: hoverPanel?.contentView?.subviews.first)
        reminderPanel?.orderOut(nil)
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
        barEntries.values.first { $0.geometry.screenFrame.contains(point) }
    }

    private func hoverGeometry() -> NotchGeometrySnapshot {
        if let hoveredDisplayID, let entry = barEntries[hoveredDisplayID] {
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

            let ringRect = CGRect(
                x: NotchGeometrySnapshot.ringLeadingPadding,
                y: 0,
                width: NotchGeometrySnapshot.fixedLeftExtension - NotchGeometrySnapshot.ringLeadingPadding,
                height: frame.height
            )

            if var existing = barEntries[displayID] {
                existing.geometry = geometry
                existing.panel.setFrame(frame, display: true)
                existing.host.rootView = makeBarContainer(displayID: displayID, geometry: geometry)
                existing.tracker.trackingRectInBounds = ringRect
                existing.panel.orderFrontRegardless()
                barEntries[displayID] = existing
            } else {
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
                panel.hasShadow = false
                panel.ignoresMouseEvents = false
                panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                panel.hidesOnDeactivate = false

                let host = NSHostingView(rootView: makeBarContainer(displayID: displayID, geometry: geometry))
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
            hoveredDisplayID = displayID
            store.handleNotchHover(true)
        } else if !hovering && hoveredDisplayID == displayID {
            store.handleNotchHover(false)
        }
    }

    private func makeBarContainer(displayID: CGDirectDisplayID, geometry: NotchGeometrySnapshot) -> NotchBarContainerView {
        NotchBarContainerView(
            store: store,
            geometry: geometry,
            onTap: { [weak self] in
                self?.onToggleWorkspaceOnDisplay?(displayID)
            },
            onHoverChange: { _ in }
        )
    }

    private func setupHoverPanel() {
        let frame = currentGeometry.belowNotchFloatingFrame(width: 324, height: 150)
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
        let frame = currentGeometry.belowNotchFloatingFrame(width: 360, height: 74)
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
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false

        let host = NSHostingView(rootView: ReminderToastHostView(store: store, event: nil))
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
                        _ = self.store.isWorkspaceExpanded
                        _ = self.store.isHoverPopoverVisible
                        _ = self.store.activeReminder
                        _ = self.store.agentSnapshot
                        _ = self.store.refreshingQuotaSources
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
        syncReminder()
        guard let panel = hoverPanel, let shell = panel.contentView, let host = shell.subviews.first else { return }
        // 接管时即使悬停窗已进入收起动画，也必须在本轮移除。
        if store.isWorkspaceExpanded || store.activeReminder != nil {
            guard hoverPanelShown || hoverMorph.running || panel.isVisible else { return }
            hoverPanelShown = false
            stopHoverResize()
            panel.ignoresMouseEvents = true
            panel.orderOut(nil)
            hoverMorph.cancel(shell: shell, content: host)
            return
        }
        if store.isHoverPopoverVisible {
            let geom = hoverGeometry()
            let frame = geom.belowNotchFloatingFrame(width: 324, height: max(56, min(460, shell.fittingSize.height)))
            if hoverPanelShown && hoverTarget == frame { return }
            hoverTarget = frame
            if hoverPanelShown {
                resizeHoverPanel()
                return
            }
            stopHoverResize()
            panel.ignoresMouseEvents = false
            hoverPanelShown = true
            if panel.frame != frame {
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
        if let event = store.activeReminder {
            if reminderAnchor?.id != event.id || reminderAnchor.flatMap({ barEntries[$0.screen] }) == nil {
                let display = entry(containing: NSEvent.mouseLocation)?.displayID ?? activeDisplayID
                reminderAnchor = display.map { (event.id, $0) }
            }
            let geom = reminderAnchor.flatMap { barEntries[$0.screen]?.geometry } ?? currentGeometry
            if host.rootView.event != event {
                host.rootView = ReminderToastHostView(store: store, event: event)
                host.layoutSubtreeIfNeeded()
            }
            let size = host.fittingSize
            let frame = geom.belowNotchFloatingFrame(width: max(376, size.width), height: max(68, size.height))
            if panel.frame != frame { panel.setFrame(frame, display: false) }
            guard !panel.isVisible || panel.ignoresMouseEvents else { return }
            panel.ignoresMouseEvents = false
            if !panel.isVisible {
                panel.alphaValue = 0
                panel.orderFrontRegardless()
            }
            setReminderOpacity(1, panel: panel)
        } else if panel.isVisible && !panel.ignoresMouseEvents {
            reminderAnchor = nil
            panel.ignoresMouseEvents = true
            setReminderOpacity(0, panel: panel)
        }
    }

    private func setReminderOpacity(_ opacity: CGFloat, panel: NSPanel) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NotchMotion.fastDuration
            context.timingFunction = .init(name: .easeOut)
            panel.animator().alphaValue = opacity
        } completionHandler: { [weak self, weak panel] in
            Task { @MainActor in
                guard opacity == 0, let self, self.store.activeReminder == nil,
                      let panel, panel.ignoresMouseEvents, panel.alphaValue == 0 else { return }
                panel.orderOut(nil)
            }
        }
    }
}
