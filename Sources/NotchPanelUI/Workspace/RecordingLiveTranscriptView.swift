import NotchPanelCore
import SwiftUI

struct RecordingLiveTranscriptView: View {
    @Bindable var store: AppStore
    var standby = false

    @Environment(\.recordingLayout) private var layout

    var body: some View {
        RecordingStageLayout {
            HStack(spacing: NotchSpace.sm) {
                VStack(alignment: .leading, spacing: NotchSpace.xxs) {
                    Text("新录音")
                        .font(.system(size: layout.isCompact ? 16 : 18, weight: .semibold))
                        .foregroundStyle(NotchPalette.textPrimary)
                        .padding(.vertical, 1)
                    Text(status)
                        .font(NotchType.caption)
                        .foregroundStyle(liveStatusColor)
                        .lineLimit(1)
                        .help(status)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !standby {
                    RecordingSourceMeters(store: store)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        } transport: {
            VStack(spacing: layout.transportSpacing) {
                RecordingMeter(store: store, source: .combined)
                    .frame(maxWidth: .infinity)
                    .frame(height: layout.waveHeight)
                    .padding(.horizontal, 1)
                    .accessibilityHidden(true)
                RecordingStageClock(store: store)
                    .frame(height: layout.transportControlsHeight)
            }
        } sectionHeader: {
            if !standby {
                Text(store.asrConnectionState == .idle ? "本地录音" : "实时转写")
                    .font(NotchType.headline)
                    .foregroundStyle(NotchPalette.textPrimary)
            }
        } transcript: {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: NotchSpace.xs) {
                    if !standby && !store.isStartingRecording {
                        if let message = warning {
                            Text(message)
                                .font(NotchType.calloutRegular)
                                .foregroundStyle(liveStatusColor)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        transcript
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, NotchSpace.xxs)
            }
            .notchScroll(trailingGutter: NotchSpace.sm)
        }
    }

    private var status: String {
        if standby { return store.recordings.isEmpty ? "还没有录音" : "未选择录音" }
        if store.isStartingRecording { return "正在准备录音…" }
        if store.isSavingRecording { return "正在保存录音…" }
        if store.isRecordingPaused {
            if let subtitle = liveTranscriptSubtitle, warning == nil { return "已暂停 · " + subtitle }
            return "录音已暂停"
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
                .lineSpacing(NotchType.readingSpacing)
                .foregroundStyle(NotchPalette.textPrimary)
                .textSelection(.enabled)
        }
        if !store.liveTranscriptInterim.isEmpty {
            Text(verbatim: store.liveTranscriptInterim)
                .font(NotchType.reading)
                .lineSpacing(NotchType.readingSpacing)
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

private struct RecordingStageClock: View {
    let store: AppStore
    @Environment(\.recordingLayout) private var layout

    var body: some View {
        let elapsed = NotchFormatters.clockDuration(store.isRecording || store.isSavingRecording ? store.recordingElapsed : 0)
        Text(elapsed)
            .font(.system(size: layout.isCompact ? 20 : 24, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(store.isRecordingPaused ? NotchPalette.textSecondary : NotchPalette.textPrimary)
            .accessibilityLabel("录音时长")
            .accessibilityValue(Text(elapsed))
    }
}

private struct RecordingSourceMeters: View {
    let store: AppStore
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: NotchSpace.xs) {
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
                .frame(width: 64, height: 6)
                .background(contrast == .increased ? NotchPalette.inset : NotchPalette.borderStrong, in: Capsule(style: .circular))
                .overlay {
                    if contrast == .increased {
                        Capsule(style: .circular).strokeBorder(NotchPalette.borderContrast, lineWidth: 1).padding(-1)
                    }
                }
        }
    }
}
