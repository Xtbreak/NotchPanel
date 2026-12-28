import Foundation
import Testing
import NotchPanelCore
@testable import NotchPanelUI

@Suite("正文跳转和播放高亮")
struct RecordingTranscriptTests {
    private func recording(_ segments: [TranscriptSegment]) -> RecordingItem {
        RecordingItem(title: "会议", relativeAudioPath: "test.m4a", durationSeconds: 5400, sourceMode: .dual,
                      transcript: segments.map(\.text).joined(), transcriptSegments: segments)
    }

    @Test("老版本 JSON 没有分段字段，原文完整可读")
    func legacy() throws {
        var old = recording([.init(text: "第一行\n第二行 🌊", start: nil)])
        old.transcriptSegments = nil
        let data = try JSONEncoder().encode(old)
        #expect(!String(decoding: data, as: UTF8.self).contains("transcriptSegments"))
        let item = try JSONDecoder().decode(RecordingItem.self, from: data)
        #expect(item == old)
        #expect(RecordingTranscriptTimeline(item, duration: item.durationSeconds) == nil)
    }

    @Test("前导静音、分段边界、缺起点、暂停、快退、长录音和播完归零")
    func active() throws {
        let item = recording([.init(text: "一", start: 0.125, end: 2.5),
                              .init(text: "未定时", start: nil),
                              .init(text: "二", start: 4.017),
                              .init(text: "三", start: 5.1, end: 8),
                              .init(text: "末句", start: 3601.96, end: 5400)])
        let index = try #require(RecordingTranscriptTimeline(item, duration: item.durationSeconds))
        #expect(index.showsHours)
        #expect(index.seekTime(at: 1) == nil)
        #expect(index.seekTime(at: 2) == 4.017)
        for i in [0, 2, 3, 4] {
            let target = try #require(index.seekTime(at: i))
            #expect(index.position(at: target).active == i)
        }
        #expect(index.position(at: 0).active == nil)
        #expect(index.position(at: 2.499).active == 0)
        #expect(index.position(at: 2.5).active == nil)
        #expect(index.position(at: 5.099).active == 2)
        #expect(index.position(at: 5.1).active == 3)
        #expect(index.position(at: 8).row == 3)
        #expect(index.position(at: 0).row == 0)
        #expect(index.position(at: 8).active == nil)
        #expect(index.position(at: 3602).active == 4)
        #expect(index.position(at: 5400).active == nil)
        #expect(index.position(at: 1).active == 0)
        #expect(index.position(at: 0).active == nil)
    }

    @Test("正文跳转按毫秒，波形仍按真实时长的比例，越界限制在音频内")
    func seek() {
        #expect(RecordingSeekTarget.seconds(5.014).time(duration: 14.98) == 5.014)
        #expect(RecordingSeekTarget.fraction(0.5).time(duration: 14.98) == 7.49)
        #expect(RecordingSeekTarget.seconds(17).time(duration: 14.98) == 14.98)
        #expect(RecordingSeekTarget.fraction(-1).time(duration: 14.98) == 0)
    }

    @Test("部分音频不可越界定位，正文有差异时展示完整原文")
    func partial() throws {
        var item = recording([.init(text: "开头", start: 0), .init(text: "结尾", start: 3)])
        let index = try #require(RecordingTranscriptTimeline(item, duration: 2))
        #expect(index.seekTime(at: 1) == nil)
        #expect(index.position(at: 2).active == nil)
        item.transcript += "补充"
        #expect(RecordingTranscriptTimeline(item, duration: 5) == nil)
    }
}
