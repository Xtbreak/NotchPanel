import AppKit
import NotchPanelCore
import SwiftUI

struct RecordingDetailStageView: View {
    @Bindable var store: AppStore
    let playingRecordingID: UUID?
    let playbackProgress: Double
    let onTogglePlayback: (RecordingItem) -> Void
    let onOpenAPIConfig: () -> Void

    var body: some View {
        if store.isRecording {
            liveTranscriptStage
        } else if let selected = store.recordings.first(where: { $0.id == store.selectedRecordingID }) {
            selectedRecordingStage(selected)
        } else {
            emptyRecordingStage
        }
    }

    private var emptyRecordingStage: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                quietIconAction("key.horizontal", title: "API 配置") {
                    onOpenAPIConfig()
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)

            Spacer()

            VStack(spacing: 9) {
                Image(systemName: "waveform")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(NotchTheme.textTertiary)
                Text(store.recordings.isEmpty
                    ? "还没有录音记录，点击左侧「开始录音」或按快捷键后台录制"
                    : "选择左侧一条录音查看转写与回放")
                    .font(.system(size: 12))
                    .foregroundStyle(NotchTheme.textSecondary)
                Button {
                    onOpenAPIConfig()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "key.horizontal")
                            .font(.system(size: 10.5))
                        Text("配置转写与命名 API Key")
                    }
                }
                .buttonStyle(NotchPillButtonStyle(prominent: false))
                .padding(.top, 3)
            }

            Spacer()
        }
    }

    private var liveTranscriptStage: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.isRecordingPaused ? "录音已暂停" : "实时转写")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(NotchTheme.textPrimary)
                    Text(liveTranscriptSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(NotchTheme.textSecondary)
                }
                Spacer()
                HStack(spacing: 10) {
                    liveLevelStrip
                    quietIconAction("key.horizontal", title: "API 配置") {
                        onOpenAPIConfig()
                    }
                }
            }

            Rectangle()
                .fill(NotchTheme.subtleBorder)
                .frame(height: 0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if store.liveTranscriptFinal.isEmpty && store.liveTranscriptInterim.isEmpty {
                        Text(liveTranscriptEmptyHint)
                            .font(.system(size: 13))
                            .foregroundStyle(NotchTheme.textTertiary)
                    } else {
                        Text(store.liveTranscriptFinal)
                            .font(.system(size: 13.2))
                            .lineSpacing(5.5)
                            .foregroundStyle(NotchTheme.textPrimary)
                            .textSelection(.enabled)
                        if !store.liveTranscriptInterim.isEmpty {
                            Text(store.liveTranscriptInterim)
                                .font(.system(size: 13.2))
                                .lineSpacing(5.5)
                                .foregroundStyle(NotchTheme.textSecondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var liveLevelStrip: some View {
        HStack(spacing: 12) {
            if store.recordingSourceMode != .systemAudio {
                stageLevelBar(label: "麦克风", level: store.micLevel, color: NotchTheme.recordingAmber)
            }
            if store.recordingSourceMode != .microphone {
                stageLevelBar(label: "系统声", level: store.systemLevel, color: NotchTheme.quotaNormal)
            }
        }
        .padding(.trailing, 4)
    }

    private func stageLevelBar(label: String, level: Float, color: Color) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(NotchTheme.textTertiary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(color.opacity(store.isRecordingPaused ? 0.35 : 0.92))
                        .frame(width: max(3, geo.size.width * CGFloat(min(max(level, 0), 1))))
                        .animation(.linear(duration: 0.08), value: level)
                }
            }
            .frame(width: 56, height: 3.5)
        }
    }

    private var liveTranscriptSubtitle: String {
        let mode = store.recordingSourceMode.displayName
        if !store.settings.asr.enabled {
            return "\(mode) · 实时转写已关闭"
        }
        if !store.hasASRKey {
            return "\(mode) · 未配置转写密钥"
        }
        if store.hadAudioGap {
            return "\(mode) · \(store.asrConnectionState.displayLabel) · 重连曾超出 30 秒缓冲（本地录音完整）"
        }
        return "\(mode) · \(store.asrConnectionState.displayLabel)"
    }

    private var liveTranscriptEmptyHint: String {
        if !store.settings.asr.enabled {
            return "已关闭实时转写，停止后将保存本地 M4A 音频。"
        }
        if !store.hasASRKey {
            return "未配置百炼 API Key，当前仅录制本地 M4A 音频；点击右上角「API 配置」填入密钥后即可开启实时转写。"
        }
        return "正在监听语音，文字将在此实时出现..."
    }

    private func selectedRecordingStage(_ item: RecordingItem) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(NotchTheme.textPrimary)

                    HStack(spacing: 8) {
                        Text(item.groupName)
                            .foregroundStyle(NotchTheme.textSecondary)
                        Text("·").foregroundStyle(NotchTheme.textTertiary)
                        Text(NotchFormatters.shortRelativeDate(item.createdAt))
                            .monospacedDigit()
                            .foregroundStyle(NotchTheme.textTertiary)
                        if item.processingStatus != .ready {
                            Text(item.processingStatus.displayLabel)
                                .foregroundStyle(NotchTheme.warningAmber)
                        }
                    }
                    .font(.system(size: 11))
                }

                Spacer()

                HStack(spacing: 6) {
                    quietIconAction("sparkles", title: "智能命名") {
                        store.renameRecordingSmartly(id: item.id)
                    }
                    quietIconAction("doc.on.doc", title: "复制") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.transcript, forType: .string)
                        store.showNotice("已复制转写文本")
                    }
                    quietIconAction("key.horizontal", title: "API 配置") {
                        onOpenAPIConfig()
                    }
                }
            }

            HStack(spacing: 11) {
                Button {
                    onTogglePlayback(item)
                } label: {
                    Image(systemName: playingRecordingID == item.id ? "pause.fill" : "play.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(NotchTheme.textPrimary)
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.09))
                        Capsule()
                            .fill(NotchTheme.textPrimary.opacity(0.85))
                            .frame(width: geo.size.width * CGFloat(playingRecordingID == item.id ? playbackProgress : 0))
                    }
                }
                .frame(height: 3.5)

                Text(NotchFormatters.clockDuration(item.durationSeconds))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(NotchTheme.textSecondary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7.5)
            .obsidianCard(cornerRadius: 9)

            ScrollView {
                Text(item.transcript.isEmpty ? "本条录音暂无转写正文" : item.transcript)
                    .font(.system(size: 13))
                    .lineSpacing(6)
                    .foregroundStyle(item.transcript.isEmpty ? NotchTheme.textTertiary : NotchTheme.textPrimary.opacity(0.90))
                    .textSelection(.enabled)
                    .frame(maxWidth: 480, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private func quietIconAction(_ symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10))
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(NotchTheme.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .background(NotchTheme.surfaceGraphite.opacity(0.75), in: Capsule())
            .overlay(Capsule().strokeBorder(NotchTheme.subtleBorder, lineWidth: 0.6))
        }
        .buttonStyle(.plain)
    }
}
