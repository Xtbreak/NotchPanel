import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import SwiftUI
import Testing

@MainActor
struct LiveTranscriptRenderingTests {
    @Test("实时转写不重开面板，临时行定稿后出现时间戳并转为正文颜色")
    func finalReplacesInterimInPlace() async throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        let id = UUID()
        store.isWorkspaceExpanded = true
        store.selectedTab = .recordings
        store.isRecording = true
        store.asrConnectionState = .connected
        store.activeRecordingSessionID = id
        store.activeTranscripts[id] = ""
        defer {
            store.isRecording = false
            store.shutdown()
        }

        let first = TranscriptSegment(text: "第一句", start: 0)
        let second = TranscriptSegment(text: "第二句定稿", start: 4)
        store.handleASREvent(.timedTranscript([first], interimText: second.text), for: id)
        let host = NSHostingView(rootView: RecordingLiveTranscriptView(store: store)
            .frame(width: 572, height: 428)
            .background(NotchPalette.canvas)
            .environment(\.colorScheme, .dark))
        host.sizingOptions = []
        let panel = NSPanel(contentRect: CGRect(x: -2500, y: 0, width: 572, height: 428),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.contentView = host

        // 只取第二行的时间和正文两列。数据已更新时，LazyVStack 仍可能复用旧的灰色视图。
        func secondRow() throws -> (clock: CGFloat, text: CGFloat) {
            host.layoutSubtreeIfNeeded()
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            let scale = image.pixelsWide / 572
            func brightest(_ range: Range<Int>) -> CGFloat {
                var peak: CGFloat = 0
                for y in (105 * scale)..<(142 * scale) {
                    for x in (range.lowerBound * scale)..<(range.upperBound * scale) {
                        let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
                        peak = max(peak, color?.greenComponent ?? 0)
                    }
                }
                return peak
            }
            return (brightest(22..<62), brightest(72..<152))
        }

        let interim = try secondRow()
        try #require(interim.clock < 0.2 && (0.4...0.8).contains(interim.text))
        store.handleASREvent(.timedTranscript([first, second], interimText: ""), for: id)
        #expect(store.liveTranscriptInterim.isEmpty)
        var final = try secondRow()
        let deadline = ContinuousClock.now + .seconds(2)
        while (final.clock < 0.4 || final.text < 0.82) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
            final = try secondRow()
        }
        #expect(final.clock > 0.4)
        #expect(final.text > 0.82)
    }
}
