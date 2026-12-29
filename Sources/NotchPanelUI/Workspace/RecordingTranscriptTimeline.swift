import Foundation
import NotchPanelCore

/// 波形仍按比例拖动，正文直接按秒定位。首次加载时索引时长可能与解码器有微小偏差。
enum RecordingSeekTarget {
    case fraction(Double)
    case seconds(TimeInterval)

    func time(duration: TimeInterval) -> TimeInterval {
        let target: TimeInterval
        switch self {
        case .seconds(let seconds): target = seconds
        case .fraction(let fraction): target = fraction * duration
        }
        return min(max(0, target), max(0, duration))
    }
}

struct RecordingTranscriptTimeline {
    let segments: [TranscriptSegment]
    let hasSpeakers: Bool
    private let timed: [Int]
    private let duration: TimeInterval

    init?(_ item: RecordingItem, duration: TimeInterval) {
        guard let segments = item.transcriptSegments, !segments.isEmpty,
              segments.map(\.text).joined() == item.transcript else { return nil }
        self.segments = segments
        self.duration = duration
        var timed: [Int] = []
        hasSpeakers = segments.contains { $0.speakerID?.isEmpty == false }
        var last: TimeInterval = 0
        for (index, segment) in segments.enumerated() {
            guard let start = segment.start, start.isFinite, start >= 0,
                  start < duration, !segment.text.allSatisfy(\.isWhitespace) else { continue }
            // 发言顺序不可信时保留原文与说话人，但不让播放游标跳错行。
            guard start >= last else {
                guard hasSpeakers else { return nil }
                timed.removeAll()
                break
            }
            timed.append(index)
            last = start
        }
        guard !timed.isEmpty || hasSpeakers else { return nil }
        self.timed = timed
    }

    var showsHours: Bool { duration >= 3600 }
    var hasTiming: Bool { !timed.isEmpty }

    func seekTime(at index: Int) -> TimeInterval? {
        guard hasTiming, segments.indices.contains(index), let start = segments[index].start,
              start >= 0, start < duration else { return nil }
        return start
    }

    struct Position: Equatable {
        let row: Int
        let active: Int?
    }

    /// 静音期间保留阅读位置，清除高亮。回到开头时即使有前导静音，也要定位首行。
    func position(at time: TimeInterval) -> Position {
        guard time >= 0, time < duration else { return .init(row: 0, active: nil) }
        var low = 0, high = timed.count
        while low < high {
            let mid = low + (high - low) / 2
            if (segments[timed[mid]].start ?? 0) <= time { low = mid + 1 }
            else { high = mid }
        }
        guard low > 0 else { return .init(row: 0, active: nil) }
        let index = timed[low - 1]
        let segment = segments[index]
        if let end = segment.end, end > (segment.start ?? 0), time >= end {
            return .init(row: index, active: nil)
        }
        return .init(row: index, active: index)
    }
}
