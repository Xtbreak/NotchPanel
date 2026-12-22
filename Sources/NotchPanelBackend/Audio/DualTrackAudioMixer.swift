import Foundation

struct DualTrackAudioMixer {
    struct Level {
        private(set) var peak: Float = 0
        private var energy: Double = 0
        private var count = 0
        var rms: Float { count == 0 ? 0 : min(1, Float(sqrt(energy / Double(count)))) }

        mutating func add(_ sample: Float) {
            peak = min(1, max(peak, abs(sample)))
            energy += Double(sample) * Double(sample)
            count += 1
        }
    }

    struct Output {
        var stereo: [Float] = []
        var pcm = Data()
        var mic = Level()
        var system = Level()
        var mixed = Level()
    }

    private struct Track {
        let rate: Double
        var source: [Float] = []
        var ready: [Float] = []
        // 以 1/48000 源帧为单位，跨批次保留插值相位及末尾的相邻样本。
        var phase = 0.0

        mutating func append(_ samples: [Float], channels: Int, flush: Bool) {
            guard rate > 0, rate.isFinite, channels > 0 else { return }
            if channels == 2 {
                source += samples
            } else {
                for frame in 0..<(samples.count / channels) {
                    let index = frame * channels
                    source.append(samples[index])
                    source.append(samples[index + min(1, channels - 1)])
                }
            }
            let frames = source.count / 2
            while phase < Double(frames) * 48_000 {
                let index = Int(phase / 48_000)
                let fraction = Float((phase - Double(index * 48_000)) / 48_000)
                if index + 1 == frames && fraction > 0 && !flush { break }
                for c in 0..<2 {
                    let a = source[2 * index + c]
                    let b = source[2 * min(index + 1, frames - 1) + c]
                    let value = fraction == 0 ? a : a + (b - a) * fraction
                    ready.append(value.isFinite ? value : 0)
                }
                phase += rate
            }
            let consumed = min(frames, Int(phase / 48_000))
            source.removeFirst(consumed * 2)
            phase -= Double(consumed * 48_000)
            if flush {
                source.removeAll(keepingCapacity: true)
                phase = 0
            }
        }
    }

    private var mic: Track
    private var system: Track
    private var sum: Float = 0
    private var monoCount = 0

    init(micRate: Double? = nil, systemRate: Double? = nil) {
        mic = Track(rate: micRate ?? 0)
        system = Track(rate: systemRate ?? 0)
    }

    private static func limit(_ x: Float) -> Float {
        guard abs(x) > 0.85 else { return x }
        return (x < 0 ? -1 : 1) * min(1, 0.85 + 0.15 * tanh((abs(x) - 0.85) / 0.15))
    }

    mutating func mix(microphone: [Float] = [], micChannels: Int = 2,
                      systemAudio: [Float] = [], systemChannels: Int = 2,
                      emitPCM: Bool = true, flush: Bool = false) -> Output {
        mic.append(microphone, channels: micChannels, flush: flush)
        system.append(systemAudio, channels: systemChannels, flush: flush)
        let longest = max(mic.ready.count, system.ready.count)
        var count = longest
        if !flush && mic.rate > 0 && system.rate > 0 {
            // 两个设备回调周期不同。最多等 100ms，缺轨时补零，避免阻塞另一轨。
            count = max(min(mic.ready.count, system.ready.count), longest - 9_600)
        }
        var output = Output()
        output.stereo.reserveCapacity(count)
        if emitPCM { output.pcm.reserveCapacity(count / 3) }
        for i in 0..<count {
            let a = i < mic.ready.count ? mic.ready[i] : 0
            let b = i < system.ready.count ? system.ready[i] : 0
            let value = Self.limit(a + b)
            output.mic.add(a)
            output.system.add(b)
            output.mixed.add(value)
            output.stereo.append(value)
            if emitPCM {
                sum += value
                monoCount += 1
                if monoCount == 6 {
                    let sample = Int16(clamping: Int((sum / 6 * 32767).rounded()))
                    output.pcm.append(UInt8(truncatingIfNeeded: sample))
                    output.pcm.append(UInt8(truncatingIfNeeded: sample >> 8))
                    sum = 0
                    monoCount = 0
                }
            }
        }
        mic.ready.removeFirst(min(count, mic.ready.count))
        system.ready.removeFirst(min(count, system.ready.count))
        return output
    }
}
