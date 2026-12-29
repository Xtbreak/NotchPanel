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

    @Test("纯说话人分段可读且无跳转，旧版无时间戳转写继续显示整段原文")
    func speakerWithoutTime() throws {
        let item = recording([.init(text: "提问", start: nil, speakerID: "1"),
                              .init(text: "回答", start: nil, speakerID: "2")])
        let timeline = try #require(RecordingTranscriptTimeline(item, duration: 0))
        #expect(!timeline.hasTiming)
        #expect(timeline.segments.map(\.speakerID) == ["1", "2"])
        #expect(timeline.seekTime(at: 0) == nil)
        #expect(timeline.position(at: 1).active == nil)
        let legacy = recording([.init(text: "未分人", start: nil)])
        #expect(RecordingTranscriptTimeline(legacy, duration: 5) == nil)
    }

    @Test("说话人改名保留混合段落的时间、正文和高亮位置")
    func namedSpeakerKeepsTiming() throws {
        var item = recording([.init(text: "第一句", start: 0, end: 1, speakerID: "1"),
                              .init(text: "临时补充", start: nil),
                              .init(text: "第二句", start: 2, speakerID: "2"),
                              .init(text: "第三句", start: 4, speakerID: "1")])
        let old = try #require(RecordingTranscriptTimeline(item, duration: 8))
        item.speakerNames = ["1": "主持人"]
        let named = try #require(RecordingTranscriptTimeline(item, duration: 8))
        #expect(named.hasTiming)
        #expect(named.segments == old.segments)
        #expect(named.seekTime(at: 1) == nil)
        #expect(named.seekTime(at: 3) == 4)
        #expect(named.position(at: 1).active == nil)
        #expect(named.position(at: 2.4).active == 2)
        #expect(named.position(at: 4).active == 3)
    }

    @Test("时间异常时保留对应发言人，不让错位时间或不匹配的原文参与跳转")
    func invalidSpeakerTiming() throws {
        var item = recording([.init(text: "前", start: 3, speakerID: "1"),
                              .init(text: "后", start: 2, speakerID: "2")])
        let timeline = try #require(RecordingTranscriptTimeline(item, duration: 5))
        #expect(!timeline.hasTiming)
        #expect(timeline.seekTime(at: 0) == nil)
        #expect(timeline.position(at: 4).active == nil)
        item.transcript += "未定稿"
        #expect(RecordingTranscriptTimeline(item, duration: 5) == nil)
    }
}
