import AVFoundation
@testable import NotchPanelUI
import Testing

@Suite("RecordingWaveformTests")
struct RecordingWaveformTests {
    @Test("仅右声道出现峰值时，跨分段读取仍能正确映射进度")
    func stereoPeaks() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeFixture(to: url)
        let peaks = await RecordingWaveformLoader.samples(for: url, count: 4)
        #expect(peaks == [0, 1, 0, 0.5])
        let dense = await RecordingWaveformLoader.samples(for: url, count: 116)
        #expect(dense.count == 116)
        #expect(dense.allSatisfy { $0.isFinite && (0...1).contains($0) })
    }

    @Test("与原生录音相同的双声道 M4A 可分段定位取样，保留前后强弱关系")
    func nativeFormat() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000
            ])
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48_000))
            buffer.frameLength = buffer.frameCapacity
            let channels = try #require(buffer.floatChannelData)
            for second in 0..<12 {
                for index in 0..<Int(buffer.frameLength) {
                    channels[0][index] = 0
                    channels[1][index] = sin(Float(index) * 0.1) * (second < 6 ? 0.08 : 0.72)
                }
                try file.write(from: buffer)
            }
        }
        let peaks = await RecordingWaveformLoader.samples(for: url, count: RecordingWaveGeometry.count)
        try #require(peaks.count == 116)
        #expect(peaks[10] > 0 && peaks[10] < peaks[90] * 0.6)
        #expect(peaks[90] > 0.70)
    }

    @Test("缺失或无法解码的录音不显示虚构波形")
    func missingAudio() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(await RecordingWaveformLoader.samples(for: url, count: 116).isEmpty)
        try Data([0, 1, 2, 3]).write(to: url)
        #expect(await RecordingWaveformLoader.samples(for: url, count: 116).isEmpty)
        #expect(await RecordingWaveformLoader.samples(for: url, count: 0).isEmpty)
    }

    private func writeFixture(to url: URL) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2048))
        buffer.frameLength = buffer.frameCapacity
        let channels = try #require(buffer.floatChannelData)
        for index in 0..<Int(buffer.frameLength) {
            channels[0][index] = 0
            channels[1][index] = index == 768 ? 0.5 : index == 1792 ? 0.125 : 0
        }
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(forWriting: url, settings: settings)
        try file.write(from: buffer)
    }
}
