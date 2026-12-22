import AppKit
import NotchPanelCore
import Observation
import SwiftUI

@MainActor
@Observable
final class WorkspaceRevealState {
    var isPresented: Bool = false
}

/// 展开态黑曜石毛玻璃工作台面板控制器。
/// 惰性创建 NSPanel，配合 SwiftUI 顶部物理弹簧从物理刘海自然延展展开，且绝不移动常驻刘海窗口。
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

    private func setupPanel() {
        let geometry = notchController.currentGeometry
        let frame = geometry.workspacePanelFrame(
            width: NotchTheme.panelWidth,
            height: NotchTheme.panelHeight
        )
        let window = NonActivatingPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.allowsKeyWindow = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.hidesOnDeactivate = false

        let root = WorkspaceRootView(
            store: store,
            geometry: geometry,
            panelFrame: frame,
            revealState: revealState
        )
        let host = NSHostingView(rootView: root)
        host.frame = CGRect(origin: .zero, size: frame.size)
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
        let targetFrame = geometry.workspacePanelFrame(
            width: NotchTheme.panelWidth,
            height: NotchTheme.panelHeight
        )
        if let host = panel.contentView as? NSHostingView<WorkspaceRootView> {
            host.rootView = WorkspaceRootView(
                store: store,
                geometry: geometry,
                panelFrame: targetFrame,
                revealState: revealState
            )
        }
        revealState.isPresented = false
        panel.setFrame(targetFrame, display: true)
        panel.alphaValue = 1
        panel.makeKeyAndOrderFront(nil)

        // 下一帧触发物理弹簧，从物理刘海向下自然延展
        DispatchQueue.main.async { [weak self] in
            withAnimation(.spring(response: 0.34, dampingFraction: 0.84, blendDuration: 0)) {
                self?.revealState.isPresented = true
            }
        }
        installDismissMonitors()
    }

    private func hidePanel() {
        removeDismissMonitors()
        guard let panel else { return }
        withAnimation(.spring(response: 0.22, dampingFraction: 0.92, blendDuration: 0)) {
            revealState.isPresented = false
        }
        hideOrderOutTask?.cancel()
        hideOrderOutTask = Task { [weak self, weak panel] in
            try? await Task.sleep(for: .milliseconds(210))
            guard !Task.isCancelled, let self, !self.store.isWorkspaceExpanded else { return }
            panel?.orderOut(nil)
        }
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.panel, self.store.isWorkspaceExpanded else { return }
                let mouseLocation = NSEvent.mouseLocation
                let notchRect = self.notchController.currentGeometry.collapsedBarFrame
                if !panel.frame.contains(mouseLocation) && !notchRect.contains(mouseLocation) {
                    self.store.collapseWorkspace()
                }
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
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
