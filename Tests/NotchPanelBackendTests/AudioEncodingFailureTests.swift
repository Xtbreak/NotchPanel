import AVFoundation
import os
import Testing
import NotchPanelCore
@testable import NotchPanelBackend

@Suite("编码中断保护")
struct AudioEncodingFailureTests {
    @Test("异步写入出错只通报一次，可读前缀标记为不完整")
    func interrupted() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = UUID()
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let failures = OSAllocatedUnfairLock(initialState: [UUID]())
        let encoder = try M4AAssetRecorder(
            baseDir: directory, id: id, mode: .dual,
            onWriteFailure: { id in failures.withLock { $0.append(id) } },
            submit: { input, buffer in
                let call = calls.withLock { $0 += 1; return $0 }
                return call == 1 && input.append(buffer)
            }
        )
        let block = [Float](repeating: 0.01, count: 48_000)
        for _ in 0..<3 { try encoder.append(block) }
        let file = try await encoder.finish()
        #expect(file.isPartial)
        #expect(file.sessionID == id)
        #expect(file.durationSeconds == 0.5)
        #expect(failures.withLock { $0 } == [id])
        #expect(calls.withLock { $0 } == 2)
        let asset = AVURLAsset(url: directory.appendingPathComponent(file.relativeAudioPath))
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        #expect(tracks.count == 1)
    }

    @Test("首帧写入失败不返回空的成功文件")
    func firstWriteFailed() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let encoder = try M4AAssetRecorder(baseDir: directory, id: UUID(), mode: .dual,
                                          submit: { _, _ in false })
        try encoder.append([Float](repeating: 0, count: 1920))
        await #expect(throws: RecordingError.encoding) { _ = try await encoder.finish() }
    }
}
