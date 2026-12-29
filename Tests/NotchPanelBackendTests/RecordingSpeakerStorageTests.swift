import Foundation
import NotchPanelCore
@testable import NotchPanelBackend
import Testing

struct RecordingSpeakerStorageTests {
    @Test("新旧分段在同一数据库内重开，改名不覆盖原文或相同编号的其他录音")
    func reopen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SQLiteRecordingStore(database: try SQLiteDatabase(baseDir: root))
        let old = RecordingItem(title: "旧版", relativeAudioPath: "old.m4a", durationSeconds: 3,
                                sourceMode: .dual, transcript: "正文", transcriptSegments: [.init(text: "正文", start: 1)])
        let data = try JSONEncoder().encode(old)
        #expect(!String(decoding: data, as: UTF8.self).contains("speaker"))
        #expect(try JSONDecoder().decode(RecordingItem.self, from: data) == old)
        var current = RecordingItem(title: "新版", relativeAudioPath: "new.m4a", durationSeconds: 3,
                                    sourceMode: .dual, transcript: "原文", transcriptSegments: [
                                        .init(text: "原", start: 0.001, end: 0.25, speakerID: "1"),
                                        .init(text: "文", start: nil, speakerID: "2")
                                    ])
        var other = current
        other.id = UUID()
        other.relativeAudioPath = "other.m4a"
        try await store.upsert(old)
        try await store.upsert(other)
        try await store.upsert(current)
        current.speakerNames = ["1": "张老师", "2": "Alex"]
        try await store.upsert(current)
        let reopened = SQLiteRecordingStore(database: try SQLiteDatabase(baseDir: root))
        let loaded = try await reopened.loadAll()
        #expect(loaded.count == 3)
        #expect(loaded.contains(old) && loaded.contains(other) && loaded.contains(current))
    }
}
