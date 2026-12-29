import NotchPanelCore
import SwiftUI

struct RecordingLiveTranscriptView: View {
    @Bindable var store: AppStore
    @Environment(\.colorSchemeContrast) private var contrast

    @Environment(\.recordingLayout) private var layout

    var body: some View {
        VStack(alignment: .leading, spacing: layout.isCompact ? 8 : 12) {
            HStack(alignment: .top, spacing: NotchSpace.sm) {
                VStack(alignment: .leading, spacing: NotchSpace.xxs) {
                    Text(store.isRecordingPaused ? "录音已暂停" : (store.asrConnectionState == .idle ? "本地录音" : "实时转写"))
                        .font(NotchType.title)
                        .foregroundStyle(NotchPalette.textPrimary)
                        .padding(.vertical, 1)
                    Text(status)
                        .font(NotchType.caption)
                        .foregroundStyle(liveStatusColor)
                        .lineLimit(1)
                        .notchHelp(status)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                RecordingSourceMeters(store: store)
                    .frame(height: 24)
                    .fixedSize(horizontal: true, vertical: false)
            }
            Rectangle().fill(NotchPalette.separatorColor(for: contrast)).frame(height: 0.5)
            let segments = store.activeRecordingSessionID.flatMap { store.activeTranscriptSegments[$0] } ?? []
            if !store.isStartingRecording, let message = warning {
                Text(message)
                    .font(NotchType.calloutRegular)
                    .foregroundStyle(liveStatusColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if segments.isEmpty {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: NotchSpace.xs) {
                        if !store.isStartingRecording { transcript }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, NotchSpace.xxs)
                }
                .notchScroll()
            } else {
                liveSegments(segments)
            }
        }
        .padding(.horizontal, layout.isCompact ? NotchSpace.sm : NotchSpace.md)
        .padding(.vertical, layout.topInset)
    }

    private func liveSegments(_ segments: [TranscriptSegment]) -> some View {
        let hours = store.recordingElapsed >= 3600
        let showsSpeakers = segments.contains { $0.speakerID?.isEmpty == false }
        return TranscriptScroll(target: segments.count, live: true) { editing in
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(segments.indices, id: \.self) { i in
                    TranscriptRow(
                        text: segments[i].text, time: segments[i].start, showsHours: hours,
                        showsSpeakers: showsSpeakers,
                        speaker: RecordingSpeakerLabel(store: store, recordingID: store.activeRecordingSessionID,
                                                       speakerID: segments[i].speakerID, row: i, editing: editing)
                    )
                }
                Text(verbatim: store.liveTranscriptInterim)
                    .font(NotchType.reading)
                    .foregroundStyle(NotchPalette.textSecondary)
                    .padding(.leading, TranscriptRow.textInset(showsHours: hours, showsSpeakers: showsSpeakers, layout: layout))
                    .frame(minHeight: 1)
                    .id(TranscriptAnchor.liveEnd)
            }
        }
    }

    private var status: String {
        if store.isStartingRecording { return "正在准备录音…" }
        if store.isSavingRecording { return "正在保存录音…" }
        if store.isRecordingPaused {
            if let subtitle = liveTranscriptSubtitle, warning == nil { return subtitle }
            return store.recordingSourceMode.displayName
        }
        if warning != nil { return "录音中 · 转写异常" }
        return liveTranscriptSubtitle ?? "录音中"
    }

    private var warning: String? {
        if case .failed = store.asrConnectionState { return liveTranscriptSubtitle }
        return store.hadAudioGap ? liveTranscriptSubtitle : nil
    }

    @ViewBuilder private var transcript: some View {
        if store.liveTranscriptFinal.isEmpty && store.liveTranscriptInterim.isEmpty,
           let hint = liveTranscriptEmptyHint {
            Text(hint)
                .font(NotchType.reading)
                .foregroundStyle(NotchPalette.textTertiary)
        }
        if !store.liveTranscriptFinal.isEmpty {
            Text(verbatim: store.liveTranscriptFinal)
                .font(NotchType.reading)
                .lineSpacing(6)
                .foregroundStyle(NotchPalette.textPrimary)
                .textSelection(.enabled)
        }
        if !store.liveTranscriptInterim.isEmpty {
            Text(verbatim: store.liveTranscriptInterim)
                .font(NotchType.reading)
                .lineSpacing(6)
                .foregroundStyle(NotchPalette.textSecondary)
        }
    }

    private var liveStatusColor: Color {
        if case .failed = store.asrConnectionState { return NotchPalette.danger }
        if store.hadAudioGap { return NotchPalette.warning }
        return NotchPalette.textSecondary
    }

    private var liveTranscriptSubtitle: String? {
        var messages: [String] = []
        switch store.asrConnectionState {
        case .connected:
            break
        case .idle:
            if !store.settings.asr.enabled {
                messages.append("实时转写已关闭")
            } else {
                messages.append(store.hasASRKey ? "转写未连接" : "未配置转写密钥")
            }
        case .failed, .connecting, .reconnecting:
            messages.append(store.asrConnectionState.displayLabel)
        }
        if store.hadAudioGap { messages.append("转写可能缺少部分内容") }
        return messages.isEmpty ? nil : messages.joined(separator: " · ")
    }

    private var liveTranscriptEmptyHint: String? {
        guard !store.isRecordingPaused, store.isRecording else { return nil }
        switch store.asrConnectionState {
        case .connected: return "等待语音输入…"
        case .failed: return "本地录音仍在继续"
        default: return nil
        }
    }
}

private struct RecordingSourceMeters: View {
    let store: AppStore
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: NotchSpace.sm) {
            if store.recordingSourceMode != .systemAudio {
                stageLevelBar(label: "麦克风", source: .microphone)
            }
            if store.recordingSourceMode != .microphone {
                stageLevelBar(label: "系统声", source: .system)
            }
        }
    }

    private func stageLevelBar(label: String, source: RecordingMeter.Source) -> some View {
        HStack(spacing: NotchSpace.xs) {
            Text(label)
                .font(NotchType.captionMedium)
                .foregroundStyle(NotchPalette.textSecondary)
                .accessibilityHidden(true)
            RecordingMeter(store: store, source: source)
                .frame(width: 56, height: 5)
                .background(contrast == .increased ? NotchPalette.inset : NotchPalette.borderStrong, in: Capsule(style: .circular))
                .overlay {
                    if contrast == .increased {
                        Capsule(style: .circular).strokeBorder(NotchPalette.borderContrast, lineWidth: 1).padding(-1)
                    }
                }
        }
    }
}
