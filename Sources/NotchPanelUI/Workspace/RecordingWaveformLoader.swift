import AVFoundation
import Accelerate

/// 每个波形柱只读取一个短窗口。长会议和短录音有相同的缓冲上限。
enum RecordingWaveformLoader {
    static func samples(for url: URL, count: Int) async -> [Float] {
        guard url.isFileURL, (1...512).contains(count), !Task.isCancelled,
              FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            let frames = file.length
            guard frames > 0, frames <= Int64.max / Int64(count),
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096),
                  let channels = buffer.floatChannelData else { return [] }
            var peaks: [Float] = []
            peaks.reserveCapacity(count)
            for column in 0..<count {
                try Task.checkCancellation()
                let start = frames * Int64(column) / Int64(count)
                let end = frames * Int64(column + 1) / Int64(count)
                let length = min(max(1, end - start), Int64(buffer.frameCapacity))
                let offset = start + max(0, end - start - length) / 2
                if file.framePosition != offset { file.framePosition = offset }
                try file.read(into: buffer, frameCount: AVAudioFrameCount(length))
                guard buffer.frameLength > 0 else { return [] }
                var peak: Float = 0
                for channel in 0..<Int(buffer.format.channelCount) {
                    var amplitude: Float = 0
                    vDSP_maxmgv(channels[channel], 1, &amplitude, vDSP_Length(buffer.frameLength))
                    if amplitude.isFinite { peak = max(peak, amplitude) }
                }
                peaks.append(peak)
            }
            guard let maximum = peaks.max(), maximum > 0 else { return peaks }
            return peaks.map { sqrt($0 / maximum) }
        } catch {
            // 预览无法解码时保留可拖动的进度条。实际播放错误由播放器报告。
            return []
        }
    }
}
