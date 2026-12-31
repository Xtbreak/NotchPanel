import AppKit
import NotchPanelCore
import SwiftUI

struct RecordingTranscriptView: View {
    let store: AppStore
    let recordingID: UUID
    let timeline: RecordingTranscriptTimeline
    let playbackCurrentTime: Binding<TimeInterval>
    let seekRevision: Int
    let seek: (TimeInterval) -> Void
    @ViewState private var position = RecordingTranscriptTimeline.Position(row: 0, active: nil)
    @ViewState private var appliedSeek = 0

    var body: some View {
        TranscriptScroll(target: position.row, seekRevision: appliedSeek, followsPlayback: timeline.hasTiming) { editing in
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(timeline.segments.indices, id: \.self) { index in
                    TranscriptRow(
                        text: timeline.segments[index].text,
                        time: timeline.seekTime(at: index),
                        showsHours: timeline.showsHours,
                        showsSpeakers: timeline.hasSpeakers,
                        speaker: RecordingSpeakerLabel(store: store, recordingID: recordingID,
                                                       speakerID: timeline.segments[index].speakerID, row: index, editing: editing),
                        active: index == position.active,
                        seek: seek
                    )
                    .id(index)
                }
            }
        }
        .background {
            // 只有这个小视图订阅播放器时钟。段落不变时不重建列表，也不安排滚动。
            if timeline.hasTiming {
                TranscriptPlayhead(timeline: timeline, current: playbackCurrentTime, seekRevision: seekRevision) {
                    position = $0
                    appliedSeek = seekRevision
                }
            }
        }
    }
}

private struct TranscriptPlayhead: View {
    let timeline: RecordingTranscriptTimeline
    @Binding var current: TimeInterval
    let seekRevision: Int
    let update: (RecordingTranscriptTimeline.Position) -> Void

    var body: some View {
        Color.clear
            .onChange(of: timeline.position(at: current), initial: true) { _, next in update(next) }
            .onChange(of: seekRevision) { _, _ in update(timeline.position(at: current)) }
            .allowsHitTesting(false)
    }
}

struct TranscriptRow: View {
    let text: String
    let time: TimeInterval?
    let showsHours: Bool
    let showsSpeakers: Bool
    let speaker: RecordingSpeakerLabel?
    var active = false
    var seek: ((TimeInterval) -> Void)?
    @ViewState private var hovered = false
    @Environment(\.recordingLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NotchSpace.sm) {
            Group {
                if let time, let seek {
                    Button { seek(time) } label: {
                        timestamp(time)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .notchFocusRing()
                    .accessibilityLabel("跳转到 \(NotchFormatters.clockDuration(time))，\(text)")
                    .accessibilityAddTraits(active ? .isSelected : [])
                } else if let time {
                    timestamp(time)
                } else {
                    Color.clear.frame(width: Self.clockWidth(showsHours), height: 1).accessibilityHidden(true)
                }
            }
            if let speaker {
                speaker.id(speaker.target)
            } else if showsSpeakers {
                Color.clear.frame(width: RecordingSpeakerLabel.width(in: layout), height: 1).accessibilityHidden(true)
            }
            if let time, let seek {
                paragraph
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded { seek(time) })
                    .accessibilityAction(named: "跳转到此段") { seek(time) }
            } else {
                paragraph
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, NotchSpace.xs)
        .background {
            RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                .fill(active ? NotchPalette.readingSelection : (hovered ? NotchPalette.hoverOverlay : Color.clear))
        }
        .overlay(alignment: .leading) {
            if active {
                Capsule().fill(NotchPalette.accent).frame(width: 2, height: 15)
                    .allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: active)
        .onHover { hovered = $0 && time != nil && seek != nil }
    }

    static func textInset(showsHours: Bool, showsSpeakers: Bool, layout: RecordingLayout) -> CGFloat {
        let speakerInset = showsSpeakers ? RecordingSpeakerLabel.width(in: layout) + NotchSpace.sm : 0
        return NotchSpace.xs + NotchSpace.sm + clockWidth(showsHours) + speakerInset
    }

    private static func clockWidth(_ hours: Bool) -> CGFloat { hours ? 58 : 36 }

    private func timestamp(_ seconds: TimeInterval) -> some View {
        Text(NotchFormatters.clockDuration(seconds))
            .font(NotchType.captionMono)
            .lineLimit(1)
            .minimumScaleFactor(0.82)
            .foregroundStyle(active || hovered ? NotchPalette.accent : NotchPalette.textSecondary)
            .frame(width: Self.clockWidth(showsHours), alignment: .leading)
    }

    private var paragraph: some View {
        Text(verbatim: text)
            .font(NotchType.reading)
            .lineSpacing(NotchType.readingSpacing)
            .foregroundStyle(NotchPalette.textPrimary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// 定稿数只触发跟随。临时行不能占用下一条定稿的整数索引，否则列表会复用灰色临时行。
enum TranscriptAnchor: Hashable {
    case liveEnd
}

struct TranscriptScroll<Content: View>: View {
    let target: Int
    var seekRevision = 0
    var live = false
    var followsPlayback = true
    @ViewBuilder let content: (Binding<RecordingSpeakerTarget?>) -> Content
    @ViewState private var editing: RecordingSpeakerTarget?
    @ViewState private var pendingReveal = false
    @ViewState private var following = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                content($editing)
                    // 固定预留末行下方的阅读空间，不随跟随按钮的显隐改变内容高度。
                    .padding(.top, NotchSpace.xxs)
                    .padding(.bottom, 34)
                    .background {
                        if followsPlayback {
                            LiveScrollObserver { if following { following = false } }
                        }
                    }
            }
            .notchScroll()
            .overlay(alignment: .bottomTrailing) {
                if followsPlayback && !following && editing == nil {
                    Button {
                        following = true
                        reveal(target, using: proxy)
                    } label: {
                        Label(live ? "回到最新" : "跟随播放", systemImage: live ? "arrow.down" : "waveform")
                            .font(NotchType.captionMedium)
                            .foregroundStyle(NotchPalette.textPrimary)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(NotchPalette.surface3, in: Capsule())
                            .overlay(Capsule().strokeBorder(NotchPalette.borderStrong, lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                    .notchFocusRing(radius: 13)
                    .padding(4)
                }
            }
            .onChange(of: Destination(row: target, revision: seekRevision), initial: true) { old, next in
                guard followsPlayback else { return }
                if old.revision != next.revision { following = true }
                guard following else { return }
                // 改名期间保持输入框在原处，避免新定稿或播放高亮把焦点滚出视口。
                if editing != nil { pendingReveal = true }
                else { reveal(next.row, using: proxy) }
            }
            .onChange(of: editing) { _, next in
                guard next == nil, pendingReveal else { return }
                pendingReveal = false
                if followsPlayback && following { reveal(target, using: proxy) }
            }
        }
    }

    private struct Destination: Equatable {
        let row: Int
        let revision: Int
    }

    private func reveal(_ index: Int, using proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            if live {
                proxy.scrollTo(TranscriptAnchor.liveEnd, anchor: .bottom)
            } else {
                proxy.scrollTo(index, anchor: .center)
            }
        }
    }
}

/// 仅观察当前正文所在的原生滚动区，程序定位和左侧历史列表的滚动不会关闭跟随。
private struct LiveScrollObserver: NSViewRepresentable {
    let manualScroll: () -> Void

    func makeNSView(context: Context) -> Marker { Marker() }

    func updateNSView(_ view: Marker, context: Context) { view.manualScroll = manualScroll }

    final class Marker: NSView {
        var manualScroll: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard window != nil else { return }
            for name in [NSScrollView.willStartLiveScrollNotification, NSScrollView.didLiveScrollNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(didScroll), name: name, object: nil)
            }
        }

        @objc private func didScroll(_ note: Notification) {
            guard let scroll = note.object as? NSScrollView, scroll === enclosingScrollView else { return }
            manualScroll?()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
