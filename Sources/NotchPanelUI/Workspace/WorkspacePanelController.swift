import AppKit
import NotchPanelCore
import Observation
import SwiftUI

@MainActor
@Observable
final class WorkspaceRevealState {
    var isPresented: Bool = false
}

/// 展开态近黑石墨工作台面板控制器。
/// 惰性创建 NSPanel，配合克制物理弹簧（并尊重减少动态效果）从刘海自然延展展开，绝不移动常驻刘海窗口。
@MainActor
public final class WorkspacePanelController {
    private let store: AppStore
    private let notchController: NotchWindowController
    private let revealState = WorkspaceRevealState()
    private var panel: NonActivatingPanel?
    private var observationTask: Task<Void, Never>?
    private var hideOrderOutTask: Task<Void, Never>?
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
        hideOrderOutTask?.cancel()
        removeDismissMonitors()
        panel?.orderOut(nil)
    }

    private static let shadowHorizontalPadding: CGFloat = 28
    private static let shadowBottomPadding: CGFloat = 32

    private var visiblePanelFrame: CGRect = .zero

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
        window.isOpaque = false
        window.backgroundColor = .clear
        // 关闭系统窗口阴影，彻底消除 macOS WindowServer 在 borderless 窗口顶缘自动绘制的 1pt 亮边
        window.hasShadow = false
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.hidesOnDeactivate = false

        let root = WorkspaceRootView(
            store: store,
            geometry: geometry,
            panelFrame: contentFrame,
            revealState: revealState,
            shadowHorizontalPadding: Self.shadowHorizontalPadding,
            shadowBottomPadding: Self.shadowBottomPadding
        )
        let host = NSHostingView(rootView: root)
        host.frame = CGRect(origin: .zero, size: windowFrame.size)
        host.autoresizingMask = [.width, .height]
        window.contentView = host
        self.panel = window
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
                        self.showPanel()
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

    private func showPanel() {
        hideOrderOutTask?.cancel()
        if panel == nil {
            setupPanel()
        }
        guard let panel else { return }
        let geometry = notchController.currentGeometry
        let contentFrame = geometry.workspacePanelFrame(
            width: NotchTheme.panelWidth,
            height: NotchTheme.panelHeight
        )
        visiblePanelFrame = contentFrame
        let windowFrame = paddedWindowFrame(for: contentFrame)

        if let host = panel.contentView as? NSHostingView<WorkspaceRootView> {
            host.rootView = WorkspaceRootView(
                store: store,
                geometry: geometry,
                panelFrame: contentFrame,
                revealState: revealState,
                shadowHorizontalPadding: Self.shadowHorizontalPadding,
                shadowBottomPadding: Self.shadowBottomPadding
            )
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        revealState.isPresented = reduceMotion
        panel.setFrame(windowFrame, display: true)
        panel.alphaValue = 1
        panel.makeKeyAndOrderFront(nil)

        if !reduceMotion {
            DispatchQueue.main.async { [weak self] in
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88, blendDuration: 0)) {
                    self?.revealState.isPresented = true
                }
            }
        }
        installDismissMonitors()
    }

    private func hidePanel() {
        removeDismissMonitors()
        guard let panel else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            revealState.isPresented = false
            panel.orderOut(nil)
            return
        }
        withAnimation(.easeIn(duration: 0.14)) {
            revealState.isPresented = false
        }
        hideOrderOutTask?.cancel()
        hideOrderOutTask = Task { [weak self, weak panel] in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled, let self, !self.store.isWorkspaceExpanded else { return }
            panel?.orderOut(nil)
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
                let notchRect = self.notchController.currentGeometry.collapsedBarFrame
                if !self.visiblePanelFrame.contains(mouseLocation) && !notchRect.contains(mouseLocation) {
                    self.store.collapseWorkspace()
                }
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                guard let self, let panel = self.panel else { return event }
                // 若有下拉菜单、Popover 或弹窗打开，交由子层优先处理 Esc
                if NotchDropdownRegistry.activePanelCount > 0
                    || panel.attachedSheet != nil
                    || !(panel.childWindows?.isEmpty ?? true)
                    || NSApp.keyWindow !== panel {
                    return event
                }
                // 若正在编辑单行输入控件，先退出编辑焦点而非直接收起面板
                if panel.firstResponder is NSTextView {
                    panel.makeFirstResponder(nil)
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
