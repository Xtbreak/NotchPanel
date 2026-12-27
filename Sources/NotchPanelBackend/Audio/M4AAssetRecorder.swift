import AVFoundation
import NotchPanelCore

final class M4AAssetRecorder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "NotchPanel.AAC", qos: .userInitiated)
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let format: CMAudioFormatDescription
    private let relativePath: String
    private let created = Date()
    private let id: UUID
    private let mode: AudioSourceMode
    private let onWriteFailure: @Sendable (UUID) -> Void
    private let submit: @Sendable (AVAssetWriterInput, CMSampleBuffer) -> Bool
    private var frames: Int64 = 0
    private var paused = false
    private var closing = false
    private var failed = false
    private let slots = DispatchSemaphore(value: 100)

    init(baseDir: URL, id: UUID, mode: AudioSourceMode,
         onWriteFailure: @escaping @Sendable (UUID) -> Void = { _ in },
         submit: @escaping @Sendable (AVAssetWriterInput, CMSampleBuffer) -> Bool = { $0.append($1) }) throws {
        self.onWriteFailure = onWriteFailure
        self.submit = submit
        self.id = id
        self.mode = mode
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        relativePath = "recordings/rec-\(formatter.string(from: created))-\(id.uuidString.prefix(8)).m4a"
        let url = baseDir.appendingPathComponent(relativePath)
        var asbd = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: 8,
            mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2,
            mBitsPerChannel: 32, mReserved: 0)
        var description: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &description) == noErr,
            let description else { throw RecordingError.encoding }
        format = description
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        } catch { throw RecordingError.encoding }
        input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000
        ], sourceFormatHint: description)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw RecordingError.aacUnavailable }
        writer.add(input)
        guard writer.startWriting() else { throw RecordingError.encoding }
        writer.startSession(atSourceTime: .zero)
    }

    func pause() { queue.async { self.paused = true } }
    func resume() { queue.async { self.paused = false } }

    func append(_ stereo: [Float]) throws {
        guard !stereo.isEmpty else { return }
        guard stereo.count.isMultiple(of: 2), slots.wait(timeout: .now()) == .success else {
            throw RecordingError.encoding
        }
        queue.async { [self] in
            defer { slots.signal() }
            guard !paused, !closing, !failed else { return }
            do {
                try write(stereo)
            } catch {
                failed = true
                onWriteFailure(id)
            }
        }
    }

    private func write(_ stereo: [Float]) throws {
        let bytes = stereo.count * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes,
            blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: bytes,
            flags: 0, blockBufferOut: &block) == noErr, let block else { throw RecordingError.encoding }
        let status = stereo.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block,
                                          offsetIntoDestination: 0, dataLength: bytes)
        }
        let count = stereo.count / 2
        var sample: CMSampleBuffer?
        guard status == noErr, CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: count,
            presentationTimeStamp: CMTime(value: frames, timescale: 48_000),
            packetDescriptions: nil, sampleBufferOut: &sample) == noErr, let sample else {
            throw RecordingError.encoding
        }
        // 背压只在该文件的编码队列等待，采集线程和下一条录音不受影响。
        let deadline = DispatchTime.now() + .seconds(2)
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing, DispatchTime.now() < deadline else { throw RecordingError.encoding }
            Thread.sleep(forTimeInterval: 0.002)
        }
        guard submit(input, sample) else { throw RecordingError.encoding }
        frames += Int64(count)
    }

    func cancel() {
        queue.async { [self] in
            guard !closing else { return }
            closing = true
            writer.cancelWriting()
        }
    }

    func finish(partial: Bool = false) async throws -> CompletedRecordingFile {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard !closing else { return continuation.resume(throwing: RecordingError.state) }
                closing = true
                // 若编码器仍可用，封装已写入的前缀，并明确标为不完整录音。
                guard frames > 0, writer.status == .writing else {
                    let empty = frames == 0 && !failed && !partial
                    if writer.status == .writing { writer.cancelWriting() }
                    return continuation.resume(throwing: empty ? RecordingError.empty : RecordingError.encoding)
                }
                let file = CompletedRecordingFile(sessionID: id, relativeAudioPath: relativePath,
                    durationSeconds: Double(frames) / 48_000, sourceMode: mode, createdAt: created, isPartial: partial || failed)
                writer.endSession(atSourceTime: CMTime(value: frames, timescale: 48_000))
                input.markAsFinished()
                writer.finishWriting { [self] in
                    if writer.status == .completed { continuation.resume(returning: file) }
                    else { continuation.resume(throwing: RecordingError.encoding) }
                }
            }
        }
    }
}
