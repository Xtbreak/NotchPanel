import AppKit
import AVFoundation
import NotchPanelCore
import SwiftUI

/// 录音室级精简布局：
/// - 音源切换移入设置页，页面以录音状态、精密计时与主录音控制为视觉焦点
/// - 去除厚重堆叠灰块，直接以 #111214 近黑石墨为底，靠清晰层级、留白与 0.5pt 细线区分控制区、列表与详情
public struct RecordingsWorkspaceView: View {
    @Bindable public var store: AppStore
    public let onOpenAPIConfig: () -> Void
    public let onOpenAudioSettings: () -> Void

    @ViewState private var audioPlayer: AVAudioPlayer?
    @ViewState private var playingRecordingID: UUID?
    @ViewState private var playbackProgress: Double = 0
    @ViewState private var playbackTimerTask: Task<Void, Never>?

    public init(
        store: AppStore,
        onOpenAPIConfig: @escaping () -> Void,
        onOpenAudioSettings: @escaping () -> Void
    ) {
        self.store = store
        self.onOpenAPIConfig = onOpenAPIConfig
        self.onOpenAudioSettings = onOpenAudioSettings
    }

    public var body: some View {
        HStack(spacing: 0) {
            leftColumn
                .frame(width: 248)
            Rectangle()
                .fill(NotchTheme.subtleBorder)
                .frame(width: 0.5)
            RecordingDetailStageView(
                store: store,
                playingRecordingID: playingRecordingID,
                playbackProgress: playbackProgress,
                onTogglePlayback: { togglePlayback(for: $0) },
                onOpenAPIConfig: onOpenAPIConfig
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onDisappear { stopPlayback() }
    }

    // MARK: - 左侧：焦点录音控制区 + 极简无框历史列表
    private var leftColumn: some View {
        VStack(spacing: 0) {
            recorderFocalControl
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 12)

            Rectangle()
                .fill(NotchTheme.subtleBorder)
                .frame(height: 0.5)

            recordingsList
        }
    }

    private var recorderFocalControl: some View {
        VStack(alignment: .leading, spacing: 11) {
            // 状态行 + 当前音源低权提示（点击跳转设置）
            HStack(spacing: 6) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 6.5, height: 6.5)
                Text(statusTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(statusTextColor)

                Spacer()

                Button {
                    onOpenAudioSettings()
                } label: {
                    HStack(spacing: 3) {
                        Text(store.recordingSourceMode.shortBadge)
                            .font(.system(size: 10.5))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .foregroundStyle(NotchTheme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("在设置中切换单音源 / 双音源")
            }

            // 计时 + 主录音按钮焦点区
            HStack(alignment: .center, spacing: 10) {
                Text(NotchFormatters.clockDuration(store.isRecording ? store.recordingElapsed : 0))
                    .font(.system(size: 26, weight: .light))
                    .monospacedDigit()
                    .foregroundStyle(store.isRecording ? NotchTheme.textPrimary : NotchTheme.textTertiary)

                Spacer()

                if store.isRecording {
                    HStack(spacing: 7) {
                        Button {
                            Task { await store.toggleRecordingPause() }
                        } label: {
                            Image(systemName: store.isRecordingPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(NotchTheme.textPrimary)
                                .frame(width: 30, height: 30)
                                .background(NotchTheme.surfaceGraphite, in: Circle())
                                .overlay(Circle().strokeBorder(NotchTheme.hairlineBorder, lineWidth: 0.7))
                        }
                        .buttonStyle(.plain)
                        .help(store.isRecordingPaused ? "继续录音" : "暂停录音")

                        Button {
                            Task { await store.stopRecording() }
                        } label: {
                            HStack(spacing: 5) {
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(Color.black.opacity(0.88))
                                    .frame(width: 8, height: 8)
                                Text("完成")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(Color.black.opacity(0.90))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(NotchTheme.recordingAmber, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("停止并保存 M4A")
                    }
                } else {
                    Button {
                        Task { await store.startRecording() }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(NotchTheme.recordingCrimson)
                                .frame(width: 8, height: 8)
                            Text(store.isSavingRecording ? "保存中..." : "开始录音")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(NotchTheme.textPrimary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(NotchTheme.surfaceGraphite, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isSavingRecording)
                }
            }

            // 仅在录音中展示极细双轨电平指示
            if store.isRecording {
                HStack(spacing: 10) {
                    if store.recordingSourceMode != .systemAudio {
                        thinLevelBar(label: "麦克风", level: store.micLevel, color: NotchTheme.recordingAmber)
                    }
                    if store.recordingSourceMode != .microphone {
                        thinLevelBar(label: "系统声", level: store.systemLevel, color: NotchTheme.quotaNormal)
                    }
                }
            }
        }
    }

    private var statusDotColor: Color {
        if store.isSavingRecording { return NotchTheme.quotaNormal }
        if store.isRecording {
            return store.isRecordingPaused ? NotchTheme.warningAmber : NotchTheme.recordingCrimson
        }
        return NotchTheme.textTertiary.opacity(0.6)
    }

    private var statusTextColor: Color {
        if store.isSavingRecording { return NotchTheme.quotaNormal }
        if store.isRecording {
            return store.isRecordingPaused ? NotchTheme.warningAmber : NotchTheme.textPrimary
        }
        return NotchTheme.textSecondary
    }

    private var statusTitle: String {
        if store.isSavingRecording { return "保存中" }
        if store.isRecording {
            return store.isRecordingPaused ? "已暂停" : "录音中"
        }
        return "准备就绪"
    }

    private func thinLevelBar(label: String, level: Float, color: Color) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(NotchTheme.textTertiary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(color.opacity(store.isRecordingPaused ? 0.35 : 0.92))
                        .frame(width: max(2, geo.size.width * CGFloat(min(max(level, 0), 1))))
                }
            }
            .frame(height: 3)
        }
    }

    private var recordingsList: some View {
        ScrollView {
            VStack(spacing: 3) {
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
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? NotchTheme.textPrimary : NotchTheme.textPrimary.opacity(0.84))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(NotchFormatters.shortRelativeDate(item.createdAt))
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(NotchTheme.textTertiary)
                    Text("·")
                        .font(.system(size: 10))
                        .foregroundStyle(NotchTheme.textTertiary)
                    Text(NotchFormatters.clockDuration(item.durationSeconds))
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(NotchTheme.textSecondary)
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
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            isSelected
                ? NotchTheme.surfaceGraphite
                : (isHovering ? Color.white.opacity(0.035) : Color.clear),
            in: RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
        )
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                    .strokeBorder(NotchTheme.cardSpecularStroke(), lineWidth: 0.65)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
        .onHover { isHovering = $0 }
    }
}
