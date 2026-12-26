import NotchPanelCore
import SwiftUI

struct RecordingLiveTranscriptView: View {
    @Bindable var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: NotchSpace.sm) {
            HStack(spacing: NotchSpace.sm) {
                NotchMedallion(
                    symbol: store.isRecordingPaused ? "pause.fill" : "waveform",
                    tint: store.isRecordingPaused ? NotchPalette.warning : NotchPalette.recording,
                    size: 28
                )
                VStack(alignment: .leading, spacing: NotchSpace.xxs) {
                    Text(liveTitle)
                        .font(NotchType.title)
                        .foregroundStyle(NotchPalette.textPrimary)
                        .fixedSize()
                    if let subtitle = liveTranscriptSubtitle {
                        Text(subtitle)
                            .font(NotchType.calloutRegular)
                            .foregroundStyle(liveStatusColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(minHeight: 38, alignment: .leading)
                Spacer(minLength: 0)
                RecordingSourceMeters(store: store)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(NotchSpace.sm)
            .obsidianCard(cornerRadius: NotchRadius.l)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: NotchSpace.xs) {
                    if store.liveTranscriptFinal.isEmpty && store.liveTranscriptInterim.isEmpty,
                       let hint = liveTranscriptEmptyHint {
                        Text(hint)
                            .font(NotchType.reading)
                            .foregroundStyle(NotchPalette.textTertiary)
                    }
                    if !store.liveTranscriptFinal.isEmpty {
                        Text(store.liveTranscriptFinal)
                            .font(NotchType.reading)
                            .lineSpacing(NotchType.readingSpacing)
                            .foregroundStyle(NotchPalette.textPrimary)
                            .textSelection(.enabled)
                    }
                    if !store.liveTranscriptInterim.isEmpty {
                        Text(store.liveTranscriptInterim)
                            .font(NotchType.reading)
                            .lineSpacing(NotchType.readingSpacing)
                            .foregroundStyle(NotchPalette.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, NotchSpace.xxs)
            }
            .notchScroll(trailingGutter: NotchSpace.sm)
        }
        .padding(.horizontal, NotchSpace.md)
        .padding(.vertical, NotchSpace.sm)
    }

    private var liveStatusColor: Color {
        if case .failed = store.asrConnectionState { return NotchPalette.danger }
        if store.hadAudioGap { return NotchPalette.warning }
        return NotchPalette.textSecondary
    }

    private var liveTitle: String {
        if store.isRecordingPaused { return "录音已暂停" }
        if store.asrConnectionState == .idle { return "本地录音" }
        return "实时转写"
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
        guard !store.isRecordingPaused else { return nil }
        switch store.asrConnectionState {
        case .connected: return "等待语音输入…"
        case .failed: return "本地录音仍在继续"
        default: return nil
        }
    }
}

private struct RecordingSourceMeters: View {
    let store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: NotchSpace.xs) {
            if store.recordingSourceMode != .systemAudio {
                stageLevelBar(label: "麦克风", level: store.micLevel, color: NotchPalette.warning)
            }
            if store.recordingSourceMode != .microphone {
                stageLevelBar(label: "系统声", level: store.systemLevel, color: NotchPalette.accent)
            }
        }
    }

    private func stageLevelBar(label: String, level: Float, color: Color) -> some View {
        let fraction = store.isRecordingPaused || !level.isFinite ? 0 : min(max(level, 0), 1)
        return HStack(spacing: NotchSpace.xs) {
            Text(label)
                .font(NotchType.captionMedium)
                .foregroundStyle(NotchPalette.textSecondary)
            ZStack(alignment: .leading) {
                Capsule(style: .circular).fill(NotchPalette.borderColor(for: contrast, strong: true))
                Capsule(style: .circular)
                    .fill(color)
                    .frame(width: 64 * CGFloat(fraction))
                    .animation(reduceMotion ? nil : .linear(duration: 0.08), value: fraction)
            }
            .frame(width: 64, height: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label + "电平"))
        .accessibilityValue(Text("\(Int(fraction * 100))%"))
    }
}
