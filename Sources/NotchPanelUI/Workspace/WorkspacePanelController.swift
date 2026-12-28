import AppKit
import NotchPanelCore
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
    private var expansion: NotchPanelObservation<Bool>?
    private var globalClickMonitor: Any?
    private var outsideClickDismissal: Task<Void, Never>?
    private var localKeyMonitor: Any?

    public init(store: AppStore, notchController: NotchWindowController) {
        self.store = store
        self.notchController = notchController
    }

    public func start() {
        var lastExpanded = false
        expansion = NotchPanelObservation { [store] in
            store.isWorkspaceExpanded
        } update: { [weak self] expanded in
            guard let self, expanded != lastExpanded else { return }
            lastExpanded = expanded
            if expanded { self.showPanel(useMouseScreen: true) } else { self.hidePanel() }
        }
    }

    public func stop() {
        HotkeyRecorderControl.cancelCapture()
        expansion = nil
        removeDismissMonitors()
        NotificationCenter.default.post(name: .notchClosePopovers, object: nil)
        panel?.orderOut(nil)
        morph.cancel(shell: animationContainer, content: hostingView)
        notchController.setWorkspaceVisible(false)
    }

    /// 当用户在已展开状态下点击另一块屏幕的刘海条时，将工作台迁移到目标屏幕
    public func repositionToActiveScreen() {
        // 系统可连续发送相同的屏幕事件，不中断进行中的遮罩或关闭已有菜单。
        guard store.isWorkspaceExpanded, hostingView?.rootView.geometry != notchController.currentGeometry else { return }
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
        // 展开工作台不会激活应用，仍需允许系统显示悬停说明。
        window.allowsToolTipsWhenApplicationIsInactive = true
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

    /// 跨屏后输入框可能换行或移至单列下方。只在焦点被裁切时滚动，保留用户的正常浏览位置。
    static func revealFocusedField(in panel: NSWindow) {
        guard let editor = panel.firstResponder as? NSTextView, editor.isFieldEditor,
              let field = editor.delegate as? NSTextField, field.window === panel,
              !editor.visibleRect.contains(editor.bounds.insetBy(dx: 0.5, dy: 0.5)) ||
              !field.visibleRect.contains(field.bounds.insetBy(dx: 0.5, dy: 0.5)) else { return }
        // 设置页自身纵向滚动，窄屏工作台还会横向滚动。逐层显露同一个原生编辑框。
        var view = field.superview
        while let current = view {
            if let clip = current as? NSClipView, let document = clip.documentView {
                let target = field.convert(field.bounds.insetBy(dx: -8, dy: -12), to: document)
                document.scrollToVisible(target)
            }
            view = current.superview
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
        let source = hostingView.rootView.geometry
        let changed = source != geometry || hostingView.rootView.panelFrame != contentFrame
        let moving = panel.isVisible && !source.screenFrame.intersects(geometry.screenFrame)
        if moving {
            // 源屏坐标不能用作目标屏的展开起点。保持同一个 SwiftUI 宿主和编辑焦点。
            morph.cancel(shell: animContainer, content: hostingView)
        }
        if changed {
            hostingView.rootView = WorkspaceRootView(
                store: store, geometry: geometry, panelFrame: contentFrame,
                shadowHorizontalPadding: Self.shadowHorizontalPadding,
                shadowBottomPadding: Self.shadowBottomPadding
            )
        }
        if panel.frame != windowFrame { panel.setFrame(windowFrame, display: false) }
        animContainer.layoutSubtreeIfNeeded()
        if changed { Self.revealFocusedField(in: panel) }
        let opening = !panel.isVisible || !panel.allowsKeyWindow
        panel.allowsKeyWindow = true
        panel.ignoresMouseEvents = false
        if panel.isVisible && changed && !moving {
            morph.cancel(shell: animContainer, content: hostingView, visibleFrame: contentFrame)
        } else {
            morph.run(opening: true, surface: .workspace(bar: geometry.collapsedBarFrame, panel: contentFrame),
                      shell: animContainer, content: hostingView)
        }
        notchController.setWorkspaceVisible(true)
        panel.makeKeyAndOrderFront(nil)
        // 初次展开时 AppKit 会自动选中首个分段控件，截走剪贴板的方向键。
        // 只在重新展开时释放自动焦点，保留输入框、跨屏迁移和用户主动选择的焦点。
        if opening, !(panel.firstResponder is NSTextView) {
            panel.makeFirstResponder(nil)
        }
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
            notchController.setWorkspaceVisible(false)
            return
        }

        let surface = NotchShellMorphAnimator.Surface.workspace(
            bar: hostingView.rootView.geometry.collapsedBarFrame, panel: visiblePanelFrame
        )
        morph.run(opening: false, surface: surface, shell: animContainer, content: hostingView) { [weak self] in
            guard let self, !self.store.isWorkspaceExpanded else { return }
            self.panel?.orderOut(nil)
            self.morph.cancel(shell: self.animationContainer, content: self.hostingView)
            self.notchController.setWorkspaceVisible(false)
        }
    }

    func cancelOutsideClickDismissal() {
        outsideClickDismissal?.cancel()
        outsideClickDismissal = nil
    }

    private static func isDockWindow(_ number: Int) -> Bool {
        guard number > 0,
              let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number)) as? [[String: Any]],
              let pid = windows.first?[kCGWindowOwnerPID as String] as? pid_t else { return false }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.dock"
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            let mouseLocation = NSEvent.mouseLocation
            let windowNumber = event.type == .leftMouseDown ? event.windowNumber : 0
            self?.cancelOutsideClickDismissal()
            self?.outsideClickDismissal = Task { @MainActor [weak self] in
                guard !Task.isCancelled, let self, let panel = self.panel, self.store.isWorkspaceExpanded else { return }
                guard NotchDropdownRegistry.activePanelCount == 0,
                      panel.attachedSheet == nil,
                      (panel.childWindows?.isEmpty ?? true) else { return }
                if !self.visiblePanelFrame.contains(mouseLocation)
                    && !self.notchController.isPointInsideAnyNotchBar(mouseLocation) {
                    // Dock 在鼠标抬起时才发出重新打开请求，给它机会取消本次收起。
                    if self.store.settings.showInDock && Self.isDockWindow(windowNumber) {
                        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                    }
                    self.store.collapseWorkspace()
                }
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard !HotkeyRecorderControl.isCapturing else { return event }
            if let self, let panel = self.panel, NSApp.keyWindow === panel,
               panel.attachedSheet == nil, NotchDropdownRegistry.activePanelCount == 0,
               (panel.childWindows?.isEmpty ?? true),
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
        cancelOutsideClickDismissal()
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
