import AppKit
import NotchPanelCore

/// 应用顶层 UI 协调器，负责统一拉起 AppStore、常驻刘海窗口与暗色毛玻璃工作台
@MainActor
public final class NotchPanelCoordinator {
    public let store: AppStore
    public let notchWindowController: NotchWindowController
    public let workspacePanelController: WorkspacePanelController

    public init(services: ServiceContainer) {
        let store = AppStore(services: services)
        self.store = store
        self.notchWindowController = NotchWindowController(store: store)
        self.workspacePanelController = WorkspacePanelController(
            store: store,
            notchController: notchWindowController
        )
        self.notchWindowController.onToggleWorkspace = { [weak store] in
            store?.toggleWorkspace()
        }
    }

    public func start(openWorkspaceOnLaunch: Bool = false, initialTab: WorkspaceTab? = nil) {
        notchWindowController.start()
        workspacePanelController.start()
        Task { @MainActor in
            await store.bootstrap()
            if openWorkspaceOnLaunch {
                store.expandWorkspace(tab: initialTab)
            }
        }
    }

    public func stop() {
        workspacePanelController.stop()
        notchWindowController.stop()
        store.shutdown()
    }
}
