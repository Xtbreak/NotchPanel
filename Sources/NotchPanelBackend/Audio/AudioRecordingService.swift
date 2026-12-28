import Foundation
import NotchPanelCore

// 所有采集对象及混音器只由 control 队列管理，每次录音单独持有编码队列。
public final class LiveAudioRecordingService: AudioRecordingServiceProtocol, @unchecked Sendable {
    public let stateStream: AsyncStream<AudioRecorderEvent>
    private let events: AsyncStream<AudioRecorderEvent>.Continuation
    private let control = DispatchQueue(label: "NotchPanel.Audio", qos: .userInitiated)
    private let baseDir: URL
    private var active: Session?

    public init(baseDir: URL) {
        self.baseDir = baseDir
        (stateStream, events) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(64))
    }

    deinit {
        active?.close()
        active?.recorder.cancel()
        events.finish()
    }

    public func availableInputDevices() async -> [AudioInputDevice] {
        await withCheckedContinuation { continuation in
            control.async { continuation.resume(returning: AVEngineMicCapture.availableInputDevices()) }
        }
    }

    private func perform<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            control.async {
                do { continuation.resume(returning: try body()) }
                catch {
                    let failure = error as? RecordingError ?? .capture
                    continuation.resume(throwing: failure)
                }
            }
        }
    }

    public func startRecording(mode: AudioSourceMode, inputDeviceUID: String?,
                               enablePCMStream: Bool) async throws -> UUID {
        try await perform { [self] in
            guard active == nil else { throw RecordingError.state }
            let session = try Session(baseDir: baseDir, mode: mode, uid: inputDeviceUID, pcm: enablePCMStream) {
                [weak self] id in self?.control.async { [weak self] in self?.interrupt(id) }
            }
            active = session
            events.yield(.started(sessionID: session.id, sourceMode: mode))
            schedule(session)
            return session.id
        }
    }

    private func schedule(_ session: Session) {
        let timer = DispatchSource.makeTimerSource(queue: control)
        timer.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20),
                       leeway: .milliseconds(3))
        let id = session.id
        timer.setEventHandler { [weak self] in
            guard let self, let current = self.active, current.id == id, !current.paused, !current.interrupted else { return }
            do { try current.drain(events: self.events) }
            catch { self.interrupt(id) }
        }
        session.timer = timer
        timer.resume()
    }

    // 在控制队列立即关闭采集，保留编码器供同一条录音的 stopRecording 收尾。
    // 迟到的编码错误不能关闭之后启动的采集。
    private func interrupt(_ id: UUID) {
        guard let active, active.id == id, !active.interrupted else { return }
        active.interrupted = true
        active.close()
        events.yield(.captureInterrupted(sessionID: id))
    }

    public func pauseRecording() async throws {
        try await perform { [self] in
            guard let active, !active.paused, !active.interrupted else { throw RecordingError.state }
            do { try active.drain(events: events, flush: true) }
            catch {
                interrupt(active.id)
                throw error
            }
            active.timer?.cancel()
            active.paused = true
            active.recorder.pause()
            active.markPCMPause()
            events.yield(.paused(sessionID: active.id))
        }
    }

    public func resumeRecording() async throws {
        try await perform { [self] in
            guard let active, active.paused, !active.interrupted else { throw RecordingError.state }
            active.discard()
            active.recorder.resume()
            active.paused = false
            schedule(active)
            events.yield(.resumed(sessionID: active.id))
        }
    }

    public func stopRecording() async throws -> CompletedRecordingFile {
        let (recorder, id, partial) = try await perform { [self] in
            guard let session = active else { throw RecordingError.state }
            active = nil
            if !session.interrupted {
                session.stopCapture()
                if !session.paused {
                    do { try session.drain(events: events, flush: true) }
                    catch { session.interrupted = true }
                }
                session.pcm?.continuation.finish()
            }
            return (session.recorder, session.id, session.interrupted)
        }
        do {
            let file = try await recorder.finish(partial: partial)
            events.yield(.stopped(file))
            return file
        } catch {
            events.yield(.failed(error.localizedDescription, sessionID: id))
            throw error
        }
    }

    public func pcmStream(for sessionID: UUID) -> AsyncStream<RecordingPCMChunk> {
        control.sync {
            guard let active, active.id == sessionID, let pcm = active.pcm else {
                return AsyncStream { $0.finish() }
            }
            return pcm.stream
        }
    }

    private final class Session {
        let id = UUID()
        let recorder: M4AAssetRecorder
        let mic: AVEngineMicCapture?
        let system: (any SystemCapture)?
        let pcm: (stream: AsyncStream<RecordingPCMChunk>, continuation: AsyncStream<RecordingPCMChunk>.Continuation)?
        private var pcmByteOffset = 0
        var mixer: DualTrackAudioMixer
        private var meter = AudioMeterWindow()
        var timer: DispatchSourceTimer?
        var paused = false
        var interrupted = false

        init(baseDir: URL, mode: AudioSourceMode, uid: String?, pcm: Bool,
             onWriteFailure: @escaping @Sendable (UUID) -> Void) throws {
            if mode != .microphone {
                guard #available(macOS 14.2, *) else { throw RecordingError.unsupported }
                system = CoreAudioSystemTapCapture()
            } else { system = nil }
            mic = mode == .systemAudio ? nil : AVEngineMicCapture()
            self.pcm = pcm ? AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(250)) : nil
            let micRate = try mic?.start(uid: uid)
            let systemRate = try system?.start()
            mixer = DualTrackAudioMixer(micRate: micRate, systemRate: systemRate)
            recorder = try M4AAssetRecorder(baseDir: baseDir, id: id, mode: mode, onWriteFailure: onWriteFailure)
            discard()
        }

        func discard() {
            meter = AudioMeterWindow()
            mic?.ring.discard()
            system?.ring.discard()
        }

        func markPCMPause() {
            pcm?.continuation.yield(.init(pauseAt: pcmByteOffset))
        }

        func drain(events: AsyncStream<AudioRecorderEvent>.Continuation, flush: Bool = false) throws {
            let output = mixer.mix(microphone: mic?.ring.read() ?? [],
                                   systemAudio: system?.ring.read() ?? [],
                                   emitPCM: pcm != nil, flush: flush)
            guard !output.stereo.isEmpty || flush else { return }
            try recorder.append(output.stereo)
            // 先标记在文件中的位置，再进有界队列。暂停时没有 drain，丢包也不会压缩下一段的时间。
            if !output.pcm.isEmpty, let pcm {
                pcm.continuation.yield(.init(data: output.pcm, byteOffset: pcmByteOffset))
                pcmByteOffset += output.pcm.count
            }
            if let level = meter.consume(mic: output.mic.peak, system: output.system.peak,
                                         mixed: output.mixed.peak, flush: flush, sessionID: id) {
                events.yield(level)
            }
        }

        func stopCapture() {
            timer?.cancel()
            mic?.stop()
            system?.stop()
        }

        func close() {
            stopCapture()
            pcm?.continuation.finish()
        }
    }
}

/// 仅合并界面读数。混音、文件编码和转写均按原节奏处理，不在采集回调上执行。
struct AudioMeterWindow {
    private var lastUpdate: ContinuousClock.Instant?
    private var lastEvent: AudioRecorderEvent?
    private var peaks: (mic: Float, system: Float, mixed: Float) = (0, 0, 0)

    mutating func consume(mic: Float, system: Float, mixed: Float, flush: Bool = false,
                          now: ContinuousClock.Instant = .now, sessionID: UUID? = nil) -> AudioRecorderEvent? {
        peaks = (max(peaks.mic, mic), max(peaks.system, system), max(peaks.mixed, mixed))
        // 首帧即时通知。通常每两个 20ms 音频块更新一次，保留期间每一路的短峰值。
        if !flush, let lastUpdate, now - lastUpdate < .milliseconds(32) { return nil }
        lastUpdate = now
        let event = AudioRecorderEvent.level(mic: peaks.mic, system: peaks.system, mixed: peaks.mixed, sessionID: sessionID)
        peaks = (0, 0, 0)
        guard event != lastEvent else { return nil }
        lastEvent = event
        return event
    }
}
