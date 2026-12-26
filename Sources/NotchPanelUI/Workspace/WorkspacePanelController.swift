import AppKit
import NotchPanelCore
import Observation
import QuartzCore
import SwiftUI

/// 工作台遮罩容器，同时负责文本光标追踪。
private final class TopAnchoredAnimationView: NSView {
    private var cursorTrackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = cursorTrackingArea {
            removeTrackingArea(area)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        if InputCursorCoordinator.shared.hasActiveIBeam || isTextInput(at: point) {
            NSCursor.iBeam.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        InputCursorCoordinator.shared.reset()
    }

    private func isTextInput(at point: NSPoint) -> Bool {
        var current = hitTest(point)
        while let view = current {
            if let textView = view as? NSTextView, textView.isEditable || textView.isSelectable {
                return true
            }
            if let textField = view as? NSTextField, textField.isEditable && textField.isEnabled {
                return true
            }
            current = view.superview
        }
        return false
    }

}

/// 展开态近黑石墨工作台面板控制器。
@MainActor
public final class WorkspacePanelController {
    private static let shadowHorizontalPadding: CGFloat = 28
    private static let shadowBottomPadding: CGFloat = 32

    private let store: AppStore
    private let notchController: NotchWindowController
    private var panel: NonActivatingPanel?
    private var animationContainer: TopAnchoredAnimationView?
    private var hostingView: NSHostingView<WorkspaceRootView>?
    private var visiblePanelFrame: CGRect = .zero
    private let morph = NotchShellMorphAnimator()
    private var observationTask: Task<Void, Never>?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?

    public init(store: AppStore, notchController: NotchWindowController) {
        self.store = store
        self.notchController = notchController
    }

    public func start() {
        observeExpansionState()
    }

    public func stop() {
        observationTask?.cancel()
        removeDismissMonitors()
        panel?.orderOut(nil)
        morph.cancel(shell: animationContainer, content: hostingView)
    }

    /// 当用户在已展开状态下点击另一块屏幕的刘海条时，将工作台迁移到目标屏幕
    public func repositionToActiveScreen() {
        guard store.isWorkspaceExpanded else { return }
        showPanel(useMouseScreen: false)
    }

    private func paddedWindowFrame(for contentFrame: CGRect) -> CGRect {
        CGRect(
            x: contentFrame.minX - Self.shadowHorizontalPadding,
            y: contentFrame.minY - Self.shadowBottomPadding,
            width: contentFrame.width + Self.shadowHorizontalPadding * 2,
            height: contentFrame.height + Self.shadowBottomPadding
        )
    }

    private func setupPanel() {
        let geometry = notchController.currentGeometry
        let contentFrame = geometry.workspacePanelFrame(
            width: NotchTheme.panelWidth,
            height: NotchTheme.panelHeight
        )
        visiblePanelFrame = contentFrame
        let windowFrame = paddedWindowFrame(for: contentFrame)

        let window = NonActivatingPanel(
            contentRect: windowFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.allowsKeyWindow = true
        window.acceptsMouseMovedEvents = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.hidesOnDeactivate = false

        let rootWrapper = NSView(frame: CGRect(origin: .zero, size: windowFrame.size))
        rootWrapper.wantsLayer = true
        rootWrapper.autoresizingMask = [.width, .height]

        let animContainer = TopAnchoredAnimationView(frame: rootWrapper.bounds)
        animContainer.autoresizingMask = [.width, .height]

        let root = WorkspaceRootView(
            store: store,
            geometry: geometry,
            panelFrame: contentFrame,
            shadowHorizontalPadding: Self.shadowHorizontalPadding,
            shadowBottomPadding: Self.shadowBottomPadding
        )
        let host = NSHostingView(rootView: root)
        host.wantsLayer = true
        host.frame = animContainer.bounds
        host.autoresizingMask = [.width, .height]

        animContainer.addSubview(host)
        rootWrapper.addSubview(animContainer)
        window.contentView = rootWrapper

        self.panel = window
        self.animationContainer = animContainer
        self.hostingView = host
    }

    private func observeExpansionState() {
        observationTask?.cancel()
        observationTask = Task { [weak self] in
            var lastExpanded = false
            while !Task.isCancelled {
                guard let self else { break }
                let expanded = self.store.isWorkspaceExpanded
                if expanded != lastExpanded {
                    lastExpanded = expanded
                    if expanded {
                        self.showPanel(useMouseScreen: true)
                    } else {
                        self.hidePanel()
                    }
                }
                await withCheckedContinuation { continuation in
                    withObservationTracking {
                        _ = self.store.isWorkspaceExpanded
                    } onChange: {
                        continuation.resume()
                    }
                }
            }
        }
    }

    private func showPanel(useMouseScreen: Bool) {
        if useMouseScreen {
            _ = notchController.activateScreenUnderMouse()
        }
        if panel == nil {
            setupPanel()
        }
        guard let panel, let animContainer = animationContainer, let hostingView else { return }

        let geometry = notchController.currentGeometry
        let contentFrame = geometry.workspacePanelFrame(
            width: NotchTheme.panelWidth,
            height: NotchTheme.panelHeight
        )
        visiblePanelFrame = contentFrame
        let windowFrame = paddedWindowFrame(for: contentFrame)

        hostingView.rootView = WorkspaceRootView(
            store: store,
            geometry: geometry,
            panelFrame: contentFrame,
            shadowHorizontalPadding: Self.shadowHorizontalPadding,
            shadowBottomPadding: Self.shadowBottomPadding
        )

        panel.setFrame(windowFrame, display: true)
        animContainer.layoutSubtreeIfNeeded()
        panel.allowsKeyWindow = true
        morph.run(opening: true, surface: .workspace(bar: geometry.collapsedBarFrame, panel: contentFrame),
                  shell: animContainer, content: hostingView)
        panel.makeKeyAndOrderFront(nil)
        installDismissMonitors()
    }

    private func hidePanel() {
        removeDismissMonitors()
        guard let panel, let animContainer = animationContainer, let hostingView else { return }

        // 收起瞬间立刻释放键盘焦点与文本光标，确保快捷键/直接粘贴不会误落回悬浮面板
        InputCursorCoordinator.shared.reset()
        panel.makeFirstResponder(nil)
        panel.allowsKeyWindow = false
        panel.resignKey()

        let suppressAnimation = store.suppressNextCollapseAnimation
        store.suppressNextCollapseAnimation = false
        if suppressAnimation {
            panel.orderOut(nil)
            morph.cancel(shell: animContainer, content: hostingView)
            return
        }

        let surface = NotchShellMorphAnimator.Surface.workspace(
            bar: hostingView.rootView.geometry.collapsedBarFrame, panel: visiblePanelFrame
        )
        morph.run(opening: false, surface: surface, shell: animContainer, content: hostingView) { [weak self] in
            guard let self, !self.store.isWorkspaceExpanded else { return }
            self.panel?.orderOut(nil)
            self.morph.cancel(shell: self.animationContainer, content: self.hostingView)
        }
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.panel, self.store.isWorkspaceExpanded else { return }
                guard NotchDropdownRegistry.activePanelCount == 0,
                      panel.attachedSheet == nil,
                      (panel.childWindows?.isEmpty ?? true) else { return }
                let mouseLocation = NSEvent.mouseLocation
                if !self.visiblePanelFrame.contains(mouseLocation)
                    && !self.notchController.isPointInsideAnyNotchBar(mouseLocation) {
                    self.store.collapseWorkspace()
                }
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                guard let self, let panel = self.panel else { return event }
                if NotchDropdownRegistry.activePanelCount > 0
                    || panel.attachedSheet != nil
                    || !(panel.childWindows?.isEmpty ?? true)
                    || NSApp.keyWindow !== panel {
                    return event
                }
                if panel.firstResponder is NSTextView {
                    panel.makeFirstResponder(nil)
                    return nil
                }
                if self.store.isAPIConfigSheetPresented {
                    Task { @MainActor [weak self] in
                        self?.store.isAPIConfigSheetPresented = false
                    }
                    return nil
                }
                if self.store.summarizingRecordingID != nil {
                    Task { @MainActor [weak self] in
                        self?.store.closeRecordingSummarySheet()
                    }
                    return nil
                }
                Task { @MainActor [weak self] in
                    self?.store.collapseWorkspace()
                }
                return nil
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }
}
