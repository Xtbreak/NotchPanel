import AppKit
import NotchPanelCore

public enum PasteContent: Sendable, Equatable {
    case text(String)
    case image(Data)
}

public protocol PasteSynthesizing: Sendable {
    @MainActor func write(_ content: PasteContent) throws -> Int
    @MainActor func activate(_ pid: pid_t) throws
    @MainActor func sendCommandV(target: pid_t, changeCount: Int) throws
}

enum PasteFailure: LocalizedError {
    case invalidContent, unavailable, focusChanged, busy, permission
    var errorDescription: String? {
        switch self {
        case .invalidContent: "剪贴板内容无效"
        case .unavailable: "无法写入剪贴板"
        case .focusChanged: "目标应用或剪贴板已变化，已取消粘贴"
        case .busy: "正在粘贴，请稍后重试"
        case .permission: "粘贴需要辅助功能权限"
        }
    }
}

private struct NativePaste: PasteSynthesizing {
    func write(_ content: PasteContent) throws -> Int {
        let board = NSPasteboard.general
        let count = board.clearContents()
        let success = switch content {
        case .text(let text): board.setString(text, forType: .string)
        case .image(let png): board.setData(png, forType: .png)
        }
        guard success else { throw PasteFailure.unavailable }
        return count
    }

    func activate(_ pid: pid_t) throws {
        guard let app = NSRunningApplication(processIdentifier: pid),
              app.isActive || app.activate(options: []) else { throw PasteFailure.focusChanged }
    }

    func sendCommandV(target: pid_t, changeCount: Int) throws {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target,
              NSPasteboard.general.changeCount == changeCount else { throw PasteFailure.focusChanged }
        guard CGPreflightPostEventAccess(),
              let down = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: false)
        else { throw PasteFailure.permission }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}

public struct DirectPasteExecutor: Sendable {
    private let system: any PasteSynthesizing

    public init(synthesizer: (any PasteSynthesizing)? = nil) {
        system = synthesizer ?? NativePaste()
    }

    func write(_ content: PasteContent) async throws -> Int {
        try await system.write(content)
    }

    func paste(targetAppPID: pid_t?, changeCount: Int) async throws {
        // Without a known destination, leave the item ready for manual paste.
        guard let targetAppPID else { return }
        try await system.activate(targetAppPID)
        try await Task.sleep(for: .milliseconds(60))
        try await system.sendCommandV(target: targetAppPID, changeCount: changeCount)
    }
}
