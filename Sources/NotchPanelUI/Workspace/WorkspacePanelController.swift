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
        HotkeyRecorderControl.cancelCapture()
        observationTask?.cancel()
        removeDismissMonitors()
        NotificationCenter.default.post(name: .notchClosePopovers, object: nil)
        panel?.orderOut(nil)
        morph.cancel(shell: animationContainer, content: hostingView)
    }

    /// 当用户在已展开状态下点击另一块屏幕的刘海条时，将工作台迁移到目标屏幕
    public func repositionToActiveScreen() {
        guard store.isWorkspaceExpanded else { return }
        NotificationCenter.default.post(name: .notchClosePopovers, object: nil)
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
        window.animationBehavior = .none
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
        host.sizingOptions = []
        host.wantsLayer = true
        host.frame = animContainer.bounds
        host.autoresizingMask = [.width, .height]

        animContainer.addSubview(host)
        rootWrapper.addSubview(animContainer)
        window.contentView = rootWrapper
        window.acceptsClick = { [weak self, weak animContainer, weak host] point in
            guard let self, let animContainer, let host else { return false }
            return self.morph.acceptsClick(at: point, shell: animContainer, content: host)
        }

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

        // SwiftUI 观察 store；再次打开同一块屏幕时不替换根视图，不触发整页额外布局。
        let changed = hostingView.rootView.geometry != geometry || hostingView.rootView.panelFrame != contentFrame
        if changed {
            hostingView.rootView = WorkspaceRootView(
                store: store, geometry: geometry, panelFrame: contentFrame,
                shadowHorizontalPadding: Self.shadowHorizontalPadding,
                shadowBottomPadding: Self.shadowBottomPadding
            )
        }
        if panel.frame != windowFrame { panel.setFrame(windowFrame, display: false) }
        animContainer.layoutSubtreeIfNeeded()
        panel.allowsKeyWindow = true
        panel.ignoresMouseEvents = false
        if panel.isVisible && (!useMouseScreen || changed) {
            morph.cancel(shell: animContainer, content: hostingView, visibleFrame: contentFrame)
        } else {
            morph.run(opening: true, surface: .workspace(bar: geometry.collapsedBarFrame, panel: contentFrame),
                      shell: animContainer, content: hostingView)
        }
        panel.makeKeyAndOrderFront(nil)
        installDismissMonitors()
    }

    private func hidePanel() {
        removeDismissMonitors()
        guard let panel, let animContainer = animationContainer, let hostingView else { return }

        // 收起瞬间立刻释放键盘焦点与文本光标，确保快捷键/直接粘贴不会误落回悬浮面板
        HotkeyRecorderControl.cancelCapture()
        panel.ignoresMouseEvents = true
        NotificationCenter.default.post(name: .notchClosePopovers, object: nil)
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
            guard !HotkeyRecorderControl.isCapturing else { return event }
            if let self, let panel = self.panel, NSApp.keyWindow === panel,
               panel.attachedSheet == nil, NotchDropdownRegistry.activePanelCount == 0,
               (panel.childWindows?.isEmpty ?? true), !self.store.isAPIConfigSheetPresented,
               self.store.summarizingRecordingID == nil,
               (panel.firstResponder as? NSTextView)?.hasMarkedText() != true,
               event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
               let tab = Self.tabForShortcut(event.charactersIgnoringModifiers, editingMarkdown: panel.firstResponder is LiveMarkdownNSTextView) {
                self.store.selectedTab = tab
                return nil
            }
            if event.keyCode == 53 {
                guard let self, let panel = self.panel else { return event }
                if NotchDropdownRegistry.activePanelCount > 0
                    || panel.attachedSheet != nil
                    || !(panel.childWindows?.isEmpty ?? true)
                    || NSApp.keyWindow !== panel {
                    return event
                }
                if let editor = panel.firstResponder as? NSTextView {
                    if editor.hasMarkedText() || editor.isFieldEditor { return event }
                    panel.makeFirstResponder(nil)
                    return nil
                }
                if self.store.isAPIConfigSheetPresented {
                    guard !self.store.isSavingAPIConfiguration else { return nil }
                    Task { @MainActor [weak self] in
                        self?.store.isAPIConfigSheetPresented = false
                    }
                    return nil
                }
                if self.store.summarizingRecordingID != nil {
                    guard !self.store.isGeneratingSummary else { return nil }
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

    static func tabForShortcut(_ characters: String?, editingMarkdown: Bool = false) -> WorkspaceTab? {
        if characters == "," { return .settings }
        guard let characters, let number = Int(characters),
              (1...WorkspaceTab.defaultLandingCandidates.count).contains(number) else { return nil }
        if editingMarkdown && number <= 3 { return nil }
        return WorkspaceTab.defaultLandingCandidates[number - 1]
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
