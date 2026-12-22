import AppKit
import NotchPanelBackend
import NotchPanelCore
import NotchPanelUI

@MainActor
final class NotchPanelAppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: NotchPanelCoordinator?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.appearance = NSAppearance(named: .darkAqua)

        let args = ProcessInfo.processInfo.arguments
        let openOnLaunch = args.contains("--open")
        let initialTab: WorkspaceTab? = args
            .first(where: { $0.hasPrefix("--tab=") })
            .flatMap { WorkspaceTab(rawValue: String($0.dropFirst("--tab=".count))) }
        // Phase 1 默认注入 MockServiceContainer；Phase 2 接入 Task B6 后默认切至 LiveServiceContainer
        let services = MockServiceContainer.makeDefault()

        let coordinator = NotchPanelCoordinator(services: services)
        self.coordinator = coordinator
        coordinator.start(openWorkspaceOnLaunch: openOnLaunch, initialTab: initialTab)
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.stop()
    }
}

let app = NSApplication.shared
let delegate = NotchPanelAppDelegate()
app.delegate = delegate
app.run()
