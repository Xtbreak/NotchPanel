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
        VStack(spacing: 0) {
            topControlBar
            Divider().overlay(NotchTheme.subtleBorder)
            HStack(spacing: 0) {
                recordingsList
                    .frame(width: 248)
                Divider().overlay(NotchTheme.subtleBorder)
                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onDisappear { stopPlayback() }
    }

    private var topControlBar: some View {
        HStack(spacing: 10) {
            // 三段式音源选择：仅麦克风 / 系统声音 / 双音源
            Picker("", selection: $store.recordingSourceMode) {
                ForEach(AudioSourceMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 230)
            .disabled(store.isRecording)

            Button {
                Task { await store.toggleRecording() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: store.isRecording ? "stop.circle.fill" : "record.circle")
                        .font(.system(size: 13))
                    Text(store.isRecording ? "停止录音 \(formatTime(store.recordingElapsed))" : "开始录音")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(store.isRecording ? Color.black : NotchTheme.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5.5)
                .background(
                    store.isRecording ? NotchTheme.recordingAmber : NotchTheme.cardSurfaceSelected,
                    in: Capsule()
                )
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
                        .font(.system(size: 11))
                    Text("API 配置")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(NotchTheme.textSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(NotchTheme.cardSurface, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var dualLevelMeters: some View {
        HStack(spacing: 8) {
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
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(color)
                        .frame(width: max(2, geo.size.width * CGFloat(min(max(level, 0), 1))))
                }
            }
            .frame(width: 44, height: 5)
        }
    }

    private var recordingsList: some View {
        ScrollView {
            LazyVStack(spacing: 5) {
                if store.recordings.isEmpty {
                    Text("按录音快捷键或点击上方按钮开始录制")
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
                    .font(.system(size: 26))
                    .foregroundStyle(NotchTheme.textTertiary)
                Text("选择一条录音查看转写正文，或直接双击 Fn 开始后台录音")
                    .font(.system(size: 12))
                    .foregroundStyle(NotchTheme.textSecondary)
            }
        }
    }

    private var liveRecordingView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Circle().fill(NotchTheme.recordingAmber).frame(width: 8, height: 8)
                    Text("正在录制 · \(store.recordingSourceMode.displayName)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NotchTheme.textPrimary)
                }
                Spacer()
                Text(store.asrConnectionState.displayLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(NotchTheme.quotaNormal)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(NotchTheme.quotaNormal.opacity(0.14), in: Capsule())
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
                            .font(.system(size: 13))
                            .foregroundStyle(NotchTheme.textPrimary)
                            .textSelection(.enabled)
                        if !store.liveTranscriptInterim.isEmpty {
                            Text(store.liveTranscriptInterim)
                                .font(.system(size: 13))
                                .italic()
                                .foregroundStyle(NotchTheme.textSecondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .background(NotchTheme.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(14)
    }

    private func recordingDetailView(_ item: RecordingItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(NotchTheme.textPrimary)
                    HStack(spacing: 8) {
                        badge(item.groupName, color: NotchTheme.quotaNormal)
                        badge(item.sourceMode.shortBadge, color: NotchTheme.contextNormal)
                        Text(formatTime(item.durationSeconds))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(NotchTheme.textSecondary)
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

            // 原生播放条
            HStack(spacing: 10) {
                Button {
                    togglePlayback(for: item)
                } label: {
                    Image(systemName: playingRecordingID == item.id ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(NotchTheme.textPrimary)
                }
                .buttonStyle(.plain)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule()
                            .fill(NotchTheme.quotaNormal)
                            .frame(width: geo.size.width * CGFloat(playingRecordingID == item.id ? playbackProgress : 0))
                    }
                }
                .frame(height: 5)

                Text(formatTime(item.durationSeconds))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(NotchTheme.textSecondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(NotchTheme.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            ScrollView {
                Text(item.transcript.isEmpty ? "（本条录音暂无转写正文）" : item.transcript)
                    .font(.system(size: 13))
                    .lineSpacing(4)
                    .foregroundStyle(item.transcript.isEmpty ? NotchTheme.textTertiary : NotchTheme.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .background(NotchTheme.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(14)
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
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

    private func formatTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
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
                        .foregroundStyle(NotchTheme.contextNormal)
                    Text("\(max(1, Int(item.durationSeconds)))s")
                        .font(.system(size: 10, design: .monospaced))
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
                        .font(.system(size: 10.5))
                        .foregroundStyle(NotchTheme.criticalCoral)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            isSelected ? NotchTheme.cardSurfaceSelected : (isHovering ? NotchTheme.cardSurfaceHover : NotchTheme.cardSurface),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
        .onHover { isHovering = $0 }
    }
}
