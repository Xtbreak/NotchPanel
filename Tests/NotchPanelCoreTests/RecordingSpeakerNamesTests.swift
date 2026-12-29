import Foundation
import NotchPanelCore
@testable import NotchPanelUI
import Testing

@MainActor
struct RecordingSpeakerNamesTests {
    private func fixture() -> RecordingItem {
        RecordingItem(title: "回归", relativeAudioPath: "demo.m4a", durationSeconds: 15, sourceMode: .dual,
                      transcript: "上线。好的。验证。",
                      transcriptSegments: [.init(text: "上线。", start: 0, end: 2, speakerID: "1"),
                                           .init(text: "好的。", start: 4, end: 5, speakerID: "2"),
                                           .init(text: "验证。", start: 6, end: 7, speakerID: "1")])
    }

    @Test("重命名和恢复编号不改字、时间、高亮或其他录音；撤销删除后名字仍在")
    func renameAndUndo() async throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let item = fixture()
        let other = fixture()
        store.recordings = [item, other]
        #expect(store.renameSpeaker(recordingID: item.id, speakerID: "1", name: "  评审人 👩‍💻  "))
        #expect(store.speakerName(recordingID: item.id, speakerID: "1") == "评审人 👩‍💻")
        #expect(store.speakerName(recordingID: other.id, speakerID: "1") == "说话人 1")
        #expect(store.recordings[1] == other)
        let named = store.recordings[0]
        #expect(named.transcriptForSummary == "【评审人 👩‍💻】上线。\n【说话人 2】好的。\n【评审人 👩‍💻】验证。")
        #expect(named.transcript == item.transcript)
        #expect(named.transcriptSegments == item.transcriptSegments)
        let timeline = try #require(RecordingTranscriptTimeline(named, duration: named.durationSeconds))
        #expect(timeline.seekTime(at: 2) == 6)
        #expect(timeline.position(at: 6.5).active == 2)
        store.deleteRecording(id: item.id)
        #expect(!store.renameSpeaker(recordingID: item.id, speakerID: "1", name: "迟到编辑"))
        store.undoPendingDeletion()
        await store.writes.drain()
        let saved = try await store.services.recordingStore.loadAll()
        #expect(saved.first { $0.id == item.id } == named)
        #expect(store.renameSpeaker(recordingID: item.id, speakerID: "1", name: "   "))
        await store.writes.drain()
        let reset = try await store.services.recordingStore.loadAll()
        #expect(reset.first { $0.id == item.id } == item)
        #expect(store.speakerName(recordingID: item.id, speakerID: "1") == "说话人 1")
    }

    @Test("非法名字、已不存在的编号、退出或迁移期间的改名不会写入")
    func rejectedNames() {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let item = fixture()
        store.recordings = [item]
        for name in ["一行\n另一行", "甲\0乙", String(repeating: "长", count: 25)] {
            #expect(!store.renameSpeaker(recordingID: item.id, speakerID: "1", name: name))
        }
        #expect(!store.renameSpeaker(recordingID: item.id, speakerID: "9", name: "不存在"))
        store.isChangingDataDirectory = true
        #expect(!store.renameSpeaker(recordingID: item.id, speakerID: "2", name: "迁移中"))
        store.isChangingDataDirectory = false
        store.isPreparingToExit = true
        #expect(!store.renameSpeaker(recordingID: item.id, speakerID: "1", name: "退出中"))
        #expect(store.recordings == [item])
    }

    @Test("姓名里的括号不会拆成多个总结标签，原始姓名和正文保留")
    func summaryLabelDelimiters() {
        var item = fixture()
        item.speakerNames = ["1": "【甲】【乙】"]
        #expect(item.transcriptForSummary == "【（甲）（乙）】上线。\n【说话人 2】好的。\n【（甲）（乙）】验证。")
        #expect(item.speakerNames?["1"] == "【甲】【乙】")
        #expect(item.transcript == "上线。好的。验证。")
    }

    @Test("分段与正文不符或没有说话人时保留原总结路径")
    func noInventedAttribution() {
        var item = fixture()
        item.transcript += "补充内容"
        #expect(item.transcriptForSummary == nil)
        item.transcriptSegments = [.init(text: item.transcript, start: 0)]
        #expect(item.transcriptForSummary == nil)
        item.transcriptSegments = nil
        #expect(item.transcriptForSummary == nil)
    }
}
