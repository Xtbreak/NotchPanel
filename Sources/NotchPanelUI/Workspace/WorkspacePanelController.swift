import AppKit
import NotchPanelCore
import Observation
import QuartzCore
import SwiftUI

/// 顶部锚定的根容器视图：保证整个工作台（毛玻璃背景 + 顶栏 + 四象限卡片）作为单一刚体图层统一缩放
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

    override func layout() {
        super.layout()
        syncTopCenterAnchor()
    }

    func syncTopCenterAnchor() {
        guard let layer, let superBounds = superview?.bounds else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.anchorPoint = CGPoint(x: 0.5, y: 1.0)
        layer.bounds = CGRect(origin: .zero, size: superBounds.size)
        layer.position = CGPoint(x: superBounds.midX, y: superBounds.maxY)
        CATransaction.commit()
    }
}

/// 展开态近黑石墨工作台面板控制器。
/// 通过单层 CoreAnimation 顶部锚定弹簧 + WindowServer 整窗透明度同步动画，彻底消除背景与内部卡片收起不同步。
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
    private var animationGeneration: UInt64 = 0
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
        animContainer.syncTopCenterAnchor()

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
        guard let panel, let animContainer = animationContainer else { return }

        animationGeneration &+= 1
        let geometry = notchController.currentGeometry
        let contentFrame = geometry.workspacePanelFrame(
            width: NotchTheme.panelWidth,
            height: NotchTheme.panelHeight
        )
        visiblePanelFrame = contentFrame
        let windowFrame = paddedWindowFrame(for: contentFrame)

        hostingView?.rootView = WorkspaceRootView(
            store: store,
            geometry: geometry,
            panelFrame: contentFrame,
            shadowHorizontalPadding: Self.shadowHorizontalPadding,
            shadowBottomPadding: Self.shadowBottomPadding
        )

        panel.setFrame(windowFrame, display: true)
        animContainer.syncTopCenterAnchor()
        animContainer.layer?.removeAllAnimations()
        hostingView?.layer?.removeAllAnimations()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        animContainer.layer?.transform = CATransform3DIdentity
        hostingView?.layer?.opacity = 1
        CATransaction.commit()

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            panel.alphaValue = 0
            panel.allowsKeyWindow = true
            panel.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = NotchMotion.fastDuration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
            installDismissMonitors()
            return
        }

        panel.alphaValue = 0
        panel.allowsKeyWindow = true
        panel.makeKeyAndOrderFront(nil)

        // Slow 档顶部锚定弹簧展开
        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = CATransform3DMakeScale(0.98, 0.92, 1.0)
        spring.toValue = CATransform3DIdentity
        spring.mass = 1.0
        spring.stiffness = 310
        spring.damping = 30
        spring.initialVelocity = 0
        spring.duration = spring.settlingDuration
        animContainer.layer?.add(spring, forKey: "notchPanelExpand")

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
        installDismissMonitors()
    }

    private func hidePanel() {
        removeDismissMonitors()
        guard let panel, let animContainer = animationContainer else { return }

        // 收起瞬间立刻释放键盘焦点与文本光标，确保快捷键/直接粘贴不会误落回悬浮面板
        InputCursorCoordinator.shared.reset()
        panel.makeFirstResponder(nil)
        panel.allowsKeyWindow = false
        panel.resignKey()

        animationGeneration &+= 1
        let currentGen = animationGeneration
        let suppressAnimation = store.suppressNextCollapseAnimation
        store.suppressNextCollapseAnimation = false
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if suppressAnimation {
            animContainer.layer?.removeAllAnimations()
            hostingView?.layer?.removeAllAnimations()
            panel.orderOut(nil)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            animContainer.layer?.transform = CATransform3DIdentity
            hostingView?.layer?.opacity = 1
            CATransaction.commit()
            return
        }

        if reduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = NotchMotion.fastDuration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 0
            } completionHandler: { [weak self, weak panel] in
                Task { @MainActor in
                    guard let self, self.animationGeneration == currentGen, !self.store.isWorkspaceExpanded else { return }
                    panel?.orderOut(nil)
                }
            }
            return
        }

        // 收起两段协同：内容层先在 80ms 内淡出，随后主容器在 150ms 内平滑微收，消除背景与内容不同步感
        if let contentLayer = hostingView?.layer {
            let contentFade = CABasicAnimation(keyPath: "opacity")
            contentFade.fromValue = contentLayer.presentation()?.opacity ?? 1
            contentFade.toValue = 0
            contentFade.duration = 0.08
            contentFade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            contentFade.fillMode = .forwards
            contentFade.isRemovedOnCompletion = false
            contentLayer.add(contentFade, forKey: "notchContentFadeOut")
        }

        animContainer.syncTopCenterAnchor()
        let currentTransform = animContainer.layer?.presentation()?.transform ?? CATransform3DIdentity
        let targetTransform = CATransform3DMakeScale(0.98, 0.92, 1.0)

        let shrink = CABasicAnimation(keyPath: "transform")
        shrink.fromValue = currentTransform
        shrink.toValue = targetTransform
        shrink.duration = 0.15
        shrink.timingFunction = CAMediaTimingFunction(name: .easeIn)
        shrink.fillMode = .forwards
        shrink.isRemovedOnCompletion = false
        animContainer.layer?.removeAnimation(forKey: "notchPanelExpand")
        animContainer.layer?.add(shrink, forKey: "notchPanelCollapse")

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self, weak panel, weak animContainer, weak host = hostingView] in
            Task { @MainActor in
                guard let self, self.animationGeneration == currentGen, !self.store.isWorkspaceExpanded else { return }
                panel?.orderOut(nil)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                animContainer?.layer?.removeAllAnimations()
                animContainer?.layer?.transform = CATransform3DIdentity
                host?.layer?.removeAllAnimations()
                host?.layer?.opacity = 1
                CATransaction.commit()
            }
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
