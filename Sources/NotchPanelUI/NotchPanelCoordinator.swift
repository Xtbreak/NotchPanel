import AppKit
import NotchPanelCore

/// 应用顶层 UI 协调器，负责统一拉起 AppStore、常驻刘海窗口与暗色毛玻璃工作台
@MainActor
public final class NotchPanelCoordinator {
    public let store: AppStore
    public let notchWindowController: NotchWindowController
    public let workspacePanelController: WorkspacePanelController
    private let statusBarMenuController: StatusBarMenuController
    private var dockVisibility: NotchPanelObservation<Bool>?

    public init(services: ServiceContainer) {
        let store = AppStore(services: services)
        self.store = store
        self.notchWindowController = NotchWindowController(store: store)
        self.workspacePanelController = WorkspacePanelController(
            store: store,
            notchController: notchWindowController
        )
        self.statusBarMenuController = StatusBarMenuController(store: store)
        self.notchWindowController.onScreensChanged = { [weak workspacePanelController] in
            workspacePanelController?.repositionToActiveScreen()
        }
        self.notchWindowController.onToggleWorkspaceOnDisplay = { [weak store, weak notchWindowController, weak workspacePanelController] displayID in
            guard let store, let notchWindowController else { return }
            if store.isWorkspaceExpanded && notchWindowController.currentActiveDisplayID != displayID {
                notchWindowController.setActiveDisplay(displayID)
                workspacePanelController?.repositionToActiveScreen()
            } else {
                notchWindowController.setActiveDisplay(displayID)
                store.toggleWorkspace()
            }
        }
    }

    public func start(
        openWorkspaceOnLaunch: Bool = false,
        initialTab: WorkspaceTab? = nil,
        openAPIConfigOnLaunch: Bool = false
    ) {
        statusBarMenuController.start()
        dockVisibility = NotchPanelObservation { [store] in
            store.settings.showInDock
        } update: { [store] show in
            let policy: NSApplication.ActivationPolicy = show ? .regular : .accessory
            guard NSApp.activationPolicy() != policy else { return }
            if !NSApp.setActivationPolicy(policy) {
                var corrected = store.settings
                corrected.showInDock = NSApp.activationPolicy() == .regular
                store.saveSettings(corrected)
                store.showNotice("程序坞图标切换失败，请重试")
            }
        }
        notchWindowController.start()
        workspacePanelController.start()
        Task { @MainActor in
            await store.bootstrap()
            if store.acceptsEdits && openWorkspaceOnLaunch {
                store.expandWorkspace(tab: initialTab)
                if openAPIConfigOnLaunch {
                    try? await Task.sleep(for: .milliseconds(250))
                    if store.acceptsEdits { store.isAPIConfigSheetPresented = true }
                }
            }
        }
    }

    public func reopenWorkspace() {
        guard store.acceptsEdits else { return }
        workspacePanelController.cancelOutsideClickDismissal()
        // 从程序坞激活时前台可能已是自身，避免沿用上一次展开时的粘贴目标。
        if !store.isWorkspaceExpanded { store.previousFrontmostPID = nil }
        store.expandWorkspace()
    }

    public func stop() {
        dockVisibility = nil
        statusBarMenuController.stop()
        workspacePanelController.stop()
        notchWindowController.stop()
        store.shutdown()
    }
}
