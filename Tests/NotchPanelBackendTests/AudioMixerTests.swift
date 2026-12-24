import AVFoundation
import Testing
import NotchPanelCore
@testable import NotchPanelBackend

@Suite("AudioMixerTests")
struct AudioMixerTests {
    @Test func idleRecordingCommandsThrowWithoutFailureEvents() async {
        let stream: AsyncStream<AudioRecorderEvent>
        do {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let service = LiveAudioRecordingService(baseDir: tempDir)
            stream = service.stateStream
            await #expect(throws: RecordingError.state) { try await service.pauseRecording() }
            await #expect(throws: RecordingError.state) { try await service.resumeRecording() }
            await #expect(throws: RecordingError.state) { _ = try await service.stopRecording() }
        }
        // 服务析构时结束事件流，逐一检查缓冲事件，无需等待超时。
        for await event in stream {
            if case .failed = event { Issue.record("未开录时不应发送失败事件") }
        }
    }

    @Test func ringWrapAndOverflow() {
        let ring = LockFreeAudioRingBuffer(capacity: 3)
        func push(_ values: [Float]) -> Int {
            values.withUnsafeBufferPointer {
                ring.write(left: $0.baseAddress!, right: $0.baseAddress!, stride: 1, frames: $0.count)
            }
        }
        #expect(ring.read().isEmpty)
        #expect(push([1, 2]) == 2)
        #expect(ring.read() == [1, 1, 2, 2])
        #expect(push([3, 4, 5, 6]) == 3)
        #expect(push([7]) == 0)
        #expect(ring.read() == [3, 3, 4, 4, 5, 5])
        #expect(push([8]) == 1)
        ring.discard()
        #expect(ring.read().isEmpty)
    }

    private func tone(_ hz: Double, rate: Int = 48_000) -> [Float] {
        (0..<rate).map { Float(0.45 * sin(2 * .pi * hz * Double($0) / Double(rate))) }
    }

    @Test func bothFrequenciesKeepUnityGain() {
        let mic = tone(880)
        let system = tone(440)
        var mixer = DualTrackAudioMixer(micRate: 48_000, systemRate: 48_000)
        let result = mixer.mix(microphone: mic, micChannels: 1, systemAudio: system, systemChannels: 1)
        func gain(_ reference: [Float]) -> Double {
            var projection = 0.0
            var energy = 0.0
            for i in reference.indices {
                projection += Double(result.stereo[2 * i]) * Double(reference[i])
                energy += Double(reference[i]) * Double(reference[i])
            }
            return projection / energy
        }
        #expect(abs(gain(mic) - 1) < 0.0001)
        #expect(abs(gain(system) - 1) < 0.0001)
        #expect(abs(result.system.rms - 0.45 / sqrt(2)) < 0.0001)
        #expect(abs(result.mic.peak - 0.45) < 0.0001)
        #expect(abs(result.mixed.rms - 0.45) < 0.0001)
    }

    @Test func limitsOnlyLoudSums() {
        let values: [Float] = [0.9, -0.9, 0.4, -0.4, .nan, .infinity]
        var mixer = DualTrackAudioMixer(micRate: 48_000, systemRate: 48_000)
        let output = mixer.mix(microphone: values, systemAudio: values)
        #expect(output.stereo.allSatisfy { $0.isFinite && abs($0) <= 1 })
        #expect(output.stereo[0] > 0.95 && output.stereo[1] < -0.95)
        #expect(output.stereo[2] == 0.8)
    }

    @Test func resampleAcrossUnevenChunks() {
        let source = tone(440, rate: 44_100)
        var mixer = DualTrackAudioMixer(micRate: 44_100)
        var stereo = [Float]()
        var pcm = Data()
        for start in stride(from: 0, to: source.count, by: 577) {
            let end = min(start + 577, source.count)
            let output = mixer.mix(microphone: Array(source[start..<end]), micChannels: 1,
                                   flush: end == source.count)
            stereo += output.stereo
            pcm += output.pcm
        }
        #expect(stereo.count == 96_000)
        #expect(pcm.count == 32_000)
        let expected = tone(440)
        #expect(expected.indices.allSatisfy { stereo[2 * $0] == stereo[2 * $0 + 1] })
        #expect(expected.indices.dropLast().allSatisfy { abs(stereo[2 * $0] - expected[$0]) < 0.001 })
        let decoded = (0..<16_000).map { i in
            Int16(bitPattern: UInt16(pcm[2 * i]) | (UInt16(pcm[2 * i + 1]) << 8))
        }
        #expect(decoded.indices.allSatisfy { abs(Float(decoded[$0]) / 32767 - expected[3 * $0 + 1]) < 0.002 })
    }

    @Test func consecutiveAACFilesWithContinuousPTS() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let samples = tone(440).flatMap { [$0, $0] }
        func record() throws -> M4AAssetRecorder {
            let recorder = try M4AAssetRecorder(baseDir: root, id: UUID(), mode: .dual)
            try recorder.append(Array(samples.prefix(48_000)))
            recorder.pause()
            try recorder.append(samples)
            recorder.resume()
            try recorder.append(Array(samples.suffix(48_000)))
            return recorder
        }
        let first = try record()
        async let finishing = first.finish()
        let second = try record()
        let files = try await [finishing, second.finish()]
        #expect(files[0].relativeAudioPath != files[1].relativeAudioPath)
        for file in files {
            #expect(file.durationSeconds == 1)
            #expect(file.relativeAudioPath.hasPrefix("recordings/rec-"))
            let url = root.appendingPathComponent(file.relativeAudioPath)
            #expect(url.pathExtension == "m4a")
            #expect(try Data(contentsOf: url).count > 0)
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            let track = try #require(tracks.first)
            let descriptions = try await track.load(.formatDescriptions)
            let format = try #require(descriptions.first?.audioStreamBasicDescription)
            #expect(format.mFormatID == kAudioFormatMPEG4AAC)
            #expect(format.mChannelsPerFrame == 2)
            #expect(format.mSampleRate == 48_000)
            let duration = try await asset.load(.duration)
            #expect(abs(duration.seconds - 1) < 0.03)
        }
    }
}
