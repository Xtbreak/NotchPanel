import Foundation
import NotchPanelCore

/// 每次连接从零开始计时，只有真正发送的 PCM 才占服务端时间。
/// 连续块合并成同一段，内存占用只随缺口数增长。
struct ASRMediaTimeline {
    private struct Span {
        let remoteStart: Int
        let fileStart: Int
    }
    private var spans: [Span] = []
    private var sent = 0
    private static let bytesPerMS = 32 // 16 kHz × 16 bit × 1 channel

    mutating func sending(_ chunk: RecordingPCMChunk) {
        defer { sent += chunk.data.count }
        if let last = spans.last, last.fileStart + (sent - last.remoteStart) == chunk.byteOffset { return }
        spans.append(.init(remoteStart: sent, fileStart: chunk.byteOffset))
    }

    func time(ms: Int?, isEnd: Bool) -> TimeInterval? {
        guard let ms, ms >= 0, ms <= sent / Self.bytesPerMS + 1 else { return nil }
        let position = min(sent, ms * Self.bytesPerMS)
        // 缺口两端投影到同一服务端毫秒，结束点归前段，起点归后段。
        guard (isEnd || position < sent),
              let span = spans.last(where: { isEnd ? $0.remoteStart < position : $0.remoteStart <= position })
        else { return nil }
        return Double(span.fileStart + (position - span.remoteStart)) / 32_000
    }
}

/// 以 item_id 关联语音边界和定稿。按发言的顺序合并，允许定稿乱序和时间事件迟到。
struct ASRSegmentAssembler {
    private struct Item {
        var start: TimeInterval?
        var end: TimeInterval?
        var parts: [TranscriptSegment]?

        /// 整句按语音边界排序。越界的子段时间不得倒置定稿，仅首尾可退回整句起止时间。
        var resolved: (start: TimeInterval?, parts: [TranscriptSegment])? {
            guard var result = parts, !result.isEmpty else { return nil }
            let lower = start ?? 0
            let boundary = end.flatMap { $0 > lower ? $0 : nil }
            let upper = boundary ?? .infinity
            let last = result.count - 1
            for i in result.indices {
                let part = result[i]
                let begin = part.start.flatMap { $0 >= lower && $0 < upper ? $0 : nil } ?? (i == 0 ? start : nil)
                let finish = part.end.flatMap { $0 > (begin ?? lower) && $0 <= upper ? $0 : nil }
                    ?? (i == last ? boundary : nil)
                if begin != part.start || finish != part.end {
                    result[i] = .init(text: part.text, start: begin, end: finish, speakerID: part.speakerID)
                }
            }
            return (start ?? result.first?.start, result)
        }
    }

    private var items: [Item] = []
    private var positions: [String: Int] = [:]
    private var previousCount = 0
    private var lastStart: TimeInterval = 0
    private var lastCompletedIndex = -1
    private(set) var segments: [TranscriptSegment] = []
    private(set) var text = ""

    func completed(_ id: String) -> Bool {
        guard let index = positions[id] else { return false }
        return items[index].parts != nil
    }

    mutating func reconnect() {
        previousCount = segments.count
        lastCompletedIndex = -1
        lastStart = 0
        items.removeAll()
        positions.removeAll()
    }

    /// 仅当可见的定稿发生变化才发布快照。未定稿的临时识别不生成可跳转的行。
    mutating func update(id: String, start: TimeInterval? = nil, end: TimeInterval? = nil,
                         text: String? = nil, parts: [TranscriptSegment]? = nil) -> Bool {
        guard !id.isEmpty, start != nil || end != nil || text != nil else { return false }
        let index = positions[id] ?? items.count
        if index == items.count {
            items.append(Item())
            positions[id] = index
        }
        if let start, items[index].start == nil { items[index].start = start }
        else if let end, items[index].end == nil { items[index].end = end }
        else if let text, items[index].parts == nil {
            items[index].parts = parts ?? (text.isEmpty ? [] : [.init(text: text, start: nil)])
        }
        else { return false }
        guard let group = items[index].resolved else { return false }

        // 只在定稿乱序或补齐边界时重建。以 item 为单位排序，避免拆散同一条定稿。
        if let text, index > lastCompletedIndex, (group.start ?? lastStart) >= lastStart {
            lastCompletedIndex = index
            if let start = group.start { lastStart = start }
            segments.append(contentsOf: group.parts)
            self.text += text
            return true
        }
        var current = items.compactMap(\.resolved)
        // 未定时的行保留交付顺序，只整理有明确时间的行。
        let timed = current.indices.filter { current[$0].start != nil }
        let ordered = timed.map { current[$0] }.sorted { ($0.start ?? 0) < ($1.start ?? 0) }
        for (i, item) in zip(timed, ordered) { current[i] = item }
        lastCompletedIndex = items.lastIndex(where: { $0.parts != nil }) ?? -1
        lastStart = ordered.last?.start ?? 0
        segments.replaceSubrange(previousCount..., with: current.flatMap(\.parts))
        self.text = segments.map(\.text).joined()
        return true
    }
}
