import Foundation
import NotchPanelCore

/// 新版实时协议的 completed.extension.segments。一条 item 可包含多个人。
/// 可选扩展格式异常时仍然交付顶层 transcript，不影响当前连接的其他定稿。
struct DoubaoSpeakerInfo: Decodable {
    struct Part: Decodable {
        let text: String?
        let start_ms: ASRMilliseconds?
        let end_ms: ASRMilliseconds?
        let speaker: Label?
    }

    struct Label: Decodable {
        let value: String?

        init(from decoder: Decoder) {
            let label = (try? decoder.singleValueContainer().decode(String.self))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let label, !label.isEmpty, label.utf8.count <= 128,
               label.rangeOfCharacter(from: .controlCharacters) == nil {
                value = label
            } else {
                value = nil
            }
        }
    }

    private enum Key: CodingKey { case segments }
    let segments: [Part]?

    init(from decoder: Decoder) {
        segments = try? decoder.container(keyedBy: Key.self).decode([Part].self, forKey: .segments)
    }
}

/// 临时标签只在本次服务端连接内有效。暂停或重连后沿用录音内的计数，不复用姓名。
struct DoubaoSpeakerMap {
    private var labels: [String: String] = [:]
    private var next = 1

    mutating func reconnect() { labels.removeAll() }

    private mutating func localID(_ label: String) -> String {
        if let id = labels[label] { return id }
        let id = String(next)
        labels[label] = id
        next += 1
        return id
    }

    mutating func split(_ transcript: String, info: DoubaoSpeakerInfo?, timeline: ASRMediaTimeline) -> [TranscriptSegment]? {
        guard let parts = info?.segments, parts.contains(where: { $0.speaker?.value != nil }),
              let slices = Self.alignedText(transcript, parts: parts) else { return nil }
        var lastStart: TimeInterval = 0
        return zip(parts, slices).map { part, slice in
            // 异常的子段时间不可导致同一条定稿的文字被重新排序。
            let start = timeline.time(ms: part.start_ms?.value, isEnd: false).flatMap { $0 >= lastStart ? $0 : nil }
            if let start { lastStart = start }
            let end = timeline.time(ms: part.end_ms?.value, isEnd: true).flatMap { $0 > lastStart ? $0 : nil }
            let speaker = part.speaker?.value.map { localID($0) }
            return TranscriptSegment(text: slice, start: start, end: end, speakerID: speaker)
        }
    }

    /// 单人允许顺滑删除语气词和重复，定稿的有效字符仍需按原顺序出现。
    private static func isSmoothed(_ text: String, from source: String) -> Bool {
        let target = text.filter { !$0.isPunctuation && !$0.isWhitespace }
        guard !target.isEmpty else { return false }
        var cursor = target.startIndex
        for ch in source where ch == target[cursor] {
            cursor = target.index(after: cursor)
            if cursor == target.endIndex { return true }
        }
        return false
    }

    /// 多人只容忍标点和空白差异，无法对齐时不猜测发言归属。
    private static func alignedText(_ text: String, parts: [DoubaoSpeakerInfo.Part]) -> [String]? {
        guard !text.isEmpty else { return nil }
        if parts.count == 1 {
            if let raw = parts[0].text, raw != text, !isSmoothed(text, from: raw) { return nil }
            return [text]
        }
        let values = parts.compactMap(\.text)
        guard values.count == parts.count, !values.contains(where: \.isEmpty) else { return nil }
        if values.joined().utf8.elementsEqual(text.utf8) { return values }

        var cursor = text.startIndex
        var result: [String] = []
        func skipFormatting() {
            while cursor < text.endIndex, text[cursor].isWhitespace || text[cursor].isPunctuation {
                cursor = text.index(after: cursor)
            }
        }
        for value in values {
            let start = cursor
            var matched = false
            for ch in value where !ch.isWhitespace && !ch.isPunctuation {
                skipFormatting()
                guard cursor < text.endIndex, text[cursor] == ch else { return nil }
                matched = true
                cursor = text.index(after: cursor)
            }
            guard matched else { return nil }
            skipFormatting()
            result.append(String(text[start..<cursor]))
        }
        return cursor == text.endIndex ? result : nil
    }
}
