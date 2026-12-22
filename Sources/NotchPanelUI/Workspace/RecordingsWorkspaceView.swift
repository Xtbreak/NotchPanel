import AppKit
import AVFoundation
import NotchPanelCore
import SwiftUI

public struct RecordingsWorkspaceView: View {
    @Bindable public var store: AppStore
    public let onOpenAPIConfig: () -> Void

    @ViewState private var audioPlayer: AVAudioPlayer?
    @ViewState private var playingRecordingID: UUID?
    @ViewState private var playbackProgress: Double = 0
    @ViewState private var playbackTimerTask: Task<Void, Never>?

    public init(store: AppStore, onOpenAPIConfig: @escaping () -> Void) {
        self.store = store
        self.onOpenAPIConfig = onOpenAPIConfig
    }

    public var body: some View {
        VStack(spacing: 8) {
            topControlBar
            HStack(spacing: 10) {
                recordingsList
                    .frame(width: 248)
                    .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
            }
        }
        .padding(NotchTheme.outerPadding)
        .onDisappear { stopPlayback() }
    }

    private var topControlBar: some View {
        HStack(spacing: 10) {
            // 精简黑曜石三段式音源选择：仅麦克风 / 系统声音 / 双音源
            HStack(spacing: 2) {
                ForEach(AudioSourceMode.allCases) { mode in
                    let selected = store.recordingSourceMode == mode
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            store.recordingSourceMode = mode
                        }
                    } label: {
                        Text(mode.displayName)
                            .font(.system(size: 11, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? NotchTheme.textPrimary : NotchTheme.textSecondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(
                                selected ? Color.white.opacity(0.11) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isRecording)
                }
            }
            .padding(2.5)
            .obsidianCard(cornerRadius: NotchTheme.controlCornerRadius + 1)

            Button {
                Task { await store.toggleRecording() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: store.isRecording ? "stop.circle.fill" : "record.circle")
                        .font(.system(size: 12.5))
                    Text(
                        store.isRecording
                            ? "停止 \(NotchFormatters.clockDuration(store.recordingElapsed))"
                            : "开始录音"
                    )
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                }
                .foregroundStyle(store.isRecording ? Color.black.opacity(0.88) : NotchTheme.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5.5)
                .background(
                    store.isRecording ? NotchTheme.recordingAmber : Color.white.opacity(0.10),
                    in: Capsule()
                )
                .overlay {
                    if !store.isRecording {
                        Capsule().strokeBorder(NotchTheme.cardSpecularStroke(highlighted: true), lineWidth: 0.6)
                    }
                }
            }
            .buttonStyle(.plain)

            if store.isRecording {
                dualLevelMeters
            }

            Spacer()

            Button {
                onOpenAPIConfig()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "key.horizontal")
                        .font(.system(size: 10.5))
                    Text("API 配置")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(NotchTheme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.05), in: Capsule())
                .overlay(Capsule().strokeBorder(NotchTheme.cardSpecularStroke(), lineWidth: 0.6))
            }
            .buttonStyle(.plain)
        }
    }

    private var dualLevelMeters: some View {
        HStack(spacing: 9) {
            if store.recordingSourceMode != .systemAudio {
                levelMeter(label: "麦", level: store.micLevel, color: NotchTheme.recordingAmber)
            }
            if store.recordingSourceMode != .microphone {
                levelMeter(label: "系", level: store.systemLevel, color: NotchTheme.quotaNormal)
            }
        }
    }

    private func levelMeter(label: String, level: Float, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(NotchTheme.textTertiary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.10))
                    Capsule()
                        .fill(color)
                        .frame(width: max(2, geo.size.width * CGFloat(min(max(level, 0), 1))))
                }
            }
            .frame(width: 44, height: 4.5)
        }
    }

    private var recordingsList: some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                if store.recordings.isEmpty {
                    Text("双击录音快捷键或点击上方按钮开始录制")
                        .font(.system(size: 11.5))
                        .foregroundStyle(NotchTheme.textTertiary)
                        .padding(16)
                } else {
                    ForEach(store.recordings) { item in
                        RecordingRowView(
                            item: item,
                            isSelected: store.selectedRecordingID == item.id && !store.isRecording,
                            onSelect: { store.selectedRecordingID = item.id },
                            onDelete: {
                                if playingRecordingID == item.id { stopPlayback() }
                                store.deleteRecording(id: item.id)
                            }
                        )
                    }
                }
            }
            .padding(8)
        }
    }

    @ViewBuilder
    private var detailPane: some View {
        if store.isRecording {
            liveRecordingView
        } else if let selected = store.recordings.first(where: { $0.id == store.selectedRecordingID }) {
            recordingDetailView(selected)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "waveform")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(NotchTheme.textTertiary)
                Text("选择录音查看转写正文，或直接双击 Fn 后台录音")
                    .font(.system(size: 12))
                    .foregroundStyle(NotchTheme.textSecondary)
            }
        }
    }

    private var liveRecordingView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Circle().fill(NotchTheme.recordingAmber).frame(width: 7, height: 7)
                    Text("正在录制 · \(store.recordingSourceMode.displayName)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NotchTheme.textPrimary)
                }
                Spacer()
                Text(store.asrConnectionState.displayLabel)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(NotchTheme.quotaNormal)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(NotchTheme.quotaNormal.opacity(0.12), in: Capsule())
            }

            if store.hadAudioGap {
                Text("网络重连期间超出 30 秒缓冲的音频可能存在缺字，本地 M4A 录音完整保留。")
                    .font(.system(size: 11))
                    .foregroundStyle(NotchTheme.warningAmber)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if store.liveTranscriptFinal.isEmpty && store.liveTranscriptInterim.isEmpty {
                        Text(store.settings.asr.enabled ? "等待实时转写文字..." : "已关闭实时转写，仅保存本地 M4A 录音")
                            .font(.system(size: 12.5))
                            .foregroundStyle(NotchTheme.textTertiary)
                    } else {
                        Text(store.liveTranscriptFinal)
                            .font(.system(size: 12.8))
                            .foregroundStyle(NotchTheme.textPrimary)
                            .textSelection(.enabled)
                        if !store.liveTranscriptInterim.isEmpty {
                            Text(store.liveTranscriptInterim)
                                .font(.system(size: 12.8))
                                .italic()
                                .foregroundStyle(NotchTheme.textSecondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(11)
            }
            .obsidianCard(cornerRadius: NotchTheme.controlCornerRadius)
        }
        .padding(12)
    }

    private func recordingDetailView(_ item: RecordingItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(NotchTheme.textPrimary)
                    HStack(spacing: 8) {
                        badge(item.groupName, color: NotchTheme.quotaNormal)
                        badge(item.sourceMode.shortBadge, color: NotchTheme.contextNormal)
                        Text(NotchFormatters.shortRelativeDate(item.createdAt))
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(NotchTheme.textTertiary)
                        if item.processingStatus != .ready {
                            badge(item.processingStatus.displayLabel, color: NotchTheme.warningAmber)
                        }
                    }
                }
                Spacer()
                HStack(spacing: 6) {
                    Button {
                        store.renameRecordingSmartly(id: item.id)
                    } label: {
                        Label("智能命名", systemImage: "sparkles")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(NotchPillButtonStyle(prominent: false))

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.transcript, forType: .string)
                        store.showNotice("已复制转写文本")
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(NotchPillButtonStyle(prominent: false))
                }
            }

            HStack(spacing: 10) {
                Button {
                    togglePlayback(for: item)
                } label: {
                    Image(systemName: playingRecordingID == item.id ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(NotchTheme.textPrimary)
                }
                .buttonStyle(.plain)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.10))
                        Capsule()
                            .fill(NotchTheme.quotaNormal)
                            .frame(width: geo.size.width * CGFloat(playingRecordingID == item.id ? playbackProgress : 0))
                    }
                }
                .frame(height: 4.5)

                Text(NotchFormatters.clockDuration(item.durationSeconds))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(NotchTheme.textSecondary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .obsidianCard(cornerRadius: NotchTheme.controlCornerRadius)

            ScrollView {
                Text(item.transcript.isEmpty ? "（本条录音暂无转写正文）" : item.transcript)
                    .font(.system(size: 12.8))
                    .lineSpacing(4.5)
                    .foregroundStyle(item.transcript.isEmpty ? NotchTheme.textTertiary : NotchTheme.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(11)
            }
            .obsidianCard(cornerRadius: NotchTheme.controlCornerRadius)
        }
        .padding(12)
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color.opacity(0.92))
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(color.opacity(0.11), in: Capsule())
    }

    private func togglePlayback(for item: RecordingItem) {
        if playingRecordingID == item.id {
            stopPlayback()
            return
        }
        stopPlayback()
        let url = store.services.recordingStore.audioFileURL(for: item.relativeAudioPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            store.showNotice(store.services.isMockMode ? "Mock 模式无真实音频文件，接入后端 B3 后可直接回放" : "音频文件不存在")
            return
        }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.play()
            audioPlayer = player
            playingRecordingID = item.id
            playbackTimerTask = Task { @MainActor in
                while !Task.isCancelled, let p = audioPlayer, p.isPlaying {
                    playbackProgress = p.duration > 0 ? p.currentTime / p.duration : 0
                    try? await Task.sleep(for: .milliseconds(120))
                }
                if !Task.isCancelled { stopPlayback() }
            }
        } catch {
            store.showNotice("无法播放该录音文件")
        }
    }

    private func stopPlayback() {
        playbackTimerTask?.cancel()
        playbackTimerTask = nil
        audioPlayer?.stop()
        audioPlayer = nil
        playingRecordingID = nil
        playbackProgress = 0
    }
}

private struct RecordingRowView: View {
    let item: RecordingItem
    let isSelected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    @ViewState private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(NotchTheme.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(item.sourceMode.shortBadge)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(NotchTheme.contextNormal.opacity(0.9))
                    Text(NotchFormatters.clockDuration(item.durationSeconds))
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(NotchTheme.textTertiary)
                    if item.processingStatus != .ready {
                        Text(item.processingStatus.displayLabel)
                            .font(.system(size: 9.5))
                            .foregroundStyle(NotchTheme.warningAmber)
                    }
                }
            }
            Spacer()
            if isHovering {
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                        .foregroundStyle(NotchTheme.criticalCoral.opacity(0.85))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .obsidianCard(cornerRadius: NotchTheme.controlCornerRadius, isHovered: isHovering, isSelected: isSelected)
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
        .onHover { isHovering = $0 }
    }
}
