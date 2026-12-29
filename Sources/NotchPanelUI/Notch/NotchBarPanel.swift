import AppKit
import NotchPanelCore
import SwiftUI

/// 只在常驻刘海窗口接管普通右键，其他窗口的上下文菜单和全局鼠标事件不受影响。
final class NotchBarPanel: NonActivatingPanel {
    weak var barHost: NSHostingView<NotchBarContainerView>?
    private var pressedTab: WorkspaceTab?

    static func secondaryTarget(settings: AppSettings, modifiers: NSEvent.ModifierFlags) -> WorkspaceTab? {
        // Control 点按和带修饰键的右键仍交给 SwiftUI 的原生快捷菜单。
        guard modifiers.intersection([.control, .option, .command, .shift]).isEmpty else { return nil }
        return settings.notchClicks.right
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .rightMouseDown:
            pressedTab = nil
            if let host = barHost, host.bounds.contains(host.convert(event.locationInWindow, from: nil)),
               let tab = Self.secondaryTarget(settings: host.rootView.store.settings, modifiers: event.modifierFlags) {
                pressedTab = tab
                return
            }
        case .rightMouseDragged:
            if pressedTab != nil { return }
        case .rightMouseUp:
            if let tab = pressedTab {
                pressedTab = nil
                // 与左键一致，按住移出后松开不会触发。
                if let host = barHost, host.bounds.contains(host.convert(event.locationInWindow, from: nil)) {
                    host.rootView.onTap(tab)
                }
                return
            }
        default: break
        }
        super.sendEvent(event)
    }
}
