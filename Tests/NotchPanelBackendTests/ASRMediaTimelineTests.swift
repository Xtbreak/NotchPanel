import Foundation
import Testing
import NotchPanelCore
@testable import NotchPanelBackend

@Suite("转写文件时间")
struct ASRMediaTimelineTests {
    @Test("连接内发生采集队列丢包，前段结束和后段开始在缺口两侧")
    func discontinuity() {
        var clock = ASRMediaTimeline()
        clock.sending(.init(data: Data(count: 16_000), byteOffset: 16_000))
        clock.sending(.init(data: Data(count: 16_000), byteOffset: 32_000))
        clock.sending(.init(data: Data(count: 32_000), byteOffset: 128_000))
        #expect(clock.time(ms: 0, isEnd: false) == 0.5)
        #expect(clock.time(ms: 1000, isEnd: true) == 1.5)
        #expect(clock.time(ms: 1000, isEnd: false) == 4)
        #expect(clock.time(ms: 1500, isEnd: false) == 4.5)
        #expect(clock.time(ms: 2000, isEnd: true) == 5)
        #expect(clock.time(ms: -1, isEnd: false) == nil)
        #expect(clock.time(ms: .max, isEnd: true) == nil)
        #expect(clock.time(ms: nil, isEnd: true) == nil)
    }

    @Test("两次暂停续录、跨连接，混音 PCM 与本地 AAC 共用有效音频时长")
    func pauseAndReconnect() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let recorder = try M4AAssetRecorder(baseDir: root, id: UUID(), mode: .dual)
        var mixer = DualTrackAudioMixer(micRate: 48_000, systemRate: nil)
        var clock = ASRMediaTimeline()
        var offset = 0
        for i in 0..<3 {
            if i > 0 {
                recorder.pause()
                try recorder.append([Float](repeating: 0, count: 48_000))
                recorder.resume()
            }
            let samples = [Float](repeating: 0.05, count: 24_000)
            let output = mixer.mix(microphone: samples, micChannels: 1, flush: true)
            try recorder.append(output.stereo)
            if i == 2 { clock = ASRMediaTimeline() }
            clock.sending(.init(data: output.pcm, byteOffset: offset))
            offset += output.pcm.count
            #expect(clock.time(ms: i == 1 ? 550 : 50, isEnd: false) == 0.05 + Double(i) * 0.5)
        }
        let file = try await recorder.finish()
        #expect(file.durationSeconds == 1.5)
        #expect(clock.time(ms: 500, isEnd: true) == file.durationSeconds)
        #expect(offset == 48_000)
    }
}
