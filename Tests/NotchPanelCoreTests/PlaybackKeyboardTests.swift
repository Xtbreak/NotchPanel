import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import SwiftUI
import Testing

/// 只派发到自己的离屏面板，不激活应用、播放音频或写入全局按键。
@MainActor
@Suite("PlaybackKeyboardTests")
struct PlaybackKeyboardTests {
    private final class TestPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }
    }

    @Test("进度条在弹层下不能快进，恢复操作后左右键仍按五秒跳转")
    func seekWithModal() throws {
        var events: [Double] = []
        func slider(disabled: Bool) -> some View {
            RecordingPlaybackProgress(playbackCurrentTime: .constant(20), isLoaded: true,
                                      totalDuration: 100, onSeek: { events.append($0) },
                                      height: 48, samples: [0.1, 1, 0.4])
                .disabled(disabled)
                .frame(width: 440, height: 52)
        }
        let host = NSHostingView(rootView: slider(disabled: false))
        let panel = TestPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 52),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.contentView = host
        func focus(_ view: NSView) -> Bool {
            if view.canBecomeKeyView && view.bounds.width > 100 && view.bounds.height == 48 {
                return panel.makeFirstResponder(view)
            }
            return view.subviews.contains(where: focus)
        }
        func press(_ code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws {
            let arrow = code == 124 ? "\u{f703}" : "\u{f702}"
            for phase in [NSEvent.EventType.keyDown, .keyUp] {
                let event = try #require(NSEvent.keyEvent(with: phase, location: .zero, modifierFlags: modifiers,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                    characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: code))
                panel.sendEvent(event)
            }
        }
        host.layoutSubtreeIfNeeded()
        panel.recalculateKeyViewLoop()
        try #require(focus(host))
        try press(124)
        try #require(events == [0.25])
        try press(123, modifiers: .shift)
        try press(124, modifiers: .option)
        #expect(events == [0.25])
        host.rootView = slider(disabled: true)
        host.layoutSubtreeIfNeeded()
        try press(123)
        try press(124)
        #expect(events == [0.25])
        host.rootView = slider(disabled: false)
        host.layoutSubtreeIfNeeded()
        panel.recalculateKeyViewLoop()
        try #require(focus(host))
        try press(123)
        #expect(events == [0.25, 0.15])
    }
}
