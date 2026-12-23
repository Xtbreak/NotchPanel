import AppKit
import AVFoundation
import NotchPanelCore
import SwiftUI

/// 录音室级精简布局：
/// - 音源切换移入设置页，页面以录音状态、精密计时与主录音控制为视觉焦点
/// - 去除厚重堆叠灰块，直接以 #111214 近黑石墨为底，靠清晰层级、留白与 0.5pt 细线区分控制区、列表与详情
public struct RecordingsWorkspaceView: View {
    @Bindable public var store: AppStore

    @ViewState private var audioPlayer: AVAudioPlayer?
    @ViewState private var loadedRecordingID: UUID?
    @ViewState private var isPlayingAudio = false
    @ViewState private var playbackCurrentTime: TimeInterval = 0
    @ViewState private var playbackDuration: TimeInterval = 0
    @ViewState private var playbackRate: Float = 1.0
    @ViewState private var playbackTimerTask: Task<Void, Never>?

    private static let supportedRates: [Float] = [1.0, 1.25, 1.5, 2.0]

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        HStack(spacing: 0) {
            leftColumn
                .frame(width: 260)
            Rectangle()
                .fill(NotchTheme.subtleBorder)
                .frame(width: 0.5)
            RecordingDetailStageView(
                store: store,
                activePlaybackRecordingID: loadedRecordingID,
                isPlayingAudio: isPlayingAudio,
                playbackCurrentTime: playbackCurrentTime,
                playbackDuration: playbackDuration,
                playbackRate: playbackRate,
                onTogglePlayback: { togglePlayback(for: $0) },
                onSeekPlayback: { item, fraction in seekPlayback(for: item, toFraction: fraction) },
                onCyclePlaybackRate: { cyclePlaybackRate() }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onDisappear { stopPlayback() }
        .onChange(of: store.selectedRecordingID) { _, nextID in
            if let loaded = loadedRecordingID, loaded != nextID {
                stopPlayback()
            }
        }
    }

    // MARK: - 左侧：双态声波录音控制舱 + 极简历史列表
    private var leftColumn: some View {
        VStack(spacing: 0) {
            RecorderControlDeckView(store: store)
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 10)

            Rectangle()
                .fill(NotchTheme.subtleBorder)
                .frame(height: 0.5)

            recordingsList
        }
    }

    private var recordingsList: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 3) {
                if store.recordings.isEmpty {
                    Text("暂无录音")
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
                                if loadedRecordingID == item.id { stopPlayback() }
                                store.deleteRecording(id: item.id)
                            }
                        )
                    }
                }
            }
            .padding(8)
        }
    }

    private func loadPlayerIfNeeded(for item: RecordingItem) -> AVAudioPlayer? {
        if loadedRecordingID == item.id, let existing = audioPlayer {
            return existing
        }
        stopPlayback()
        let url = store.services.recordingStore.audioFileURL(for: item.relativeAudioPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            store.showNotice("音频文件不可用")
            return nil
        }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.enableRate = true
            player.rate = playbackRate
            player.prepareToPlay()
            audioPlayer = player
            loadedRecordingID = item.id
            playbackCurrentTime = 0
            playbackDuration = player.duration > 0 ? player.duration : item.durationSeconds
            return player
        } catch {
            store.showNotice("无法播放该录音文件")
            return nil
        }
    }

    private func togglePlayback(for item: RecordingItem) {
        guard let player = loadPlayerIfNeeded(for: item) else { return }
        if player.isPlaying {
            player.pause()
            playbackCurrentTime = player.currentTime
            isPlayingAudio = false
            playbackTimerTask?.cancel()
            playbackTimerTask = nil
            return
        }
        if player.duration > 0 && player.currentTime >= player.duration - 0.08 {
            player.currentTime = 0
            playbackCurrentTime = 0
        }
        player.rate = playbackRate
        player.play()
        isPlayingAudio = true
        startPlaybackProgressLoop()
    }

    private func seekPlayback(for item: RecordingItem, toFraction fraction: Double) {
        guard let player = loadPlayerIfNeeded(for: item) else { return }
        let clamped = min(1, max(0, fraction))
        let total = player.duration > 0 ? player.duration : item.durationSeconds
        let target = total * clamped
        player.currentTime = target
        playbackCurrentTime = target
        playbackDuration = total
    }

    private func cyclePlaybackRate() {
        let nextIndex: Int
        if let idx = Self.supportedRates.firstIndex(where: { abs($0 - playbackRate) < 0.05 }) {
            nextIndex = (idx + 1) % Self.supportedRates.count
        } else {
            nextIndex = 0
        }
        playbackRate = Self.supportedRates[nextIndex]
        if let player = audioPlayer {
            player.rate = playbackRate
        }
    }

    private func startPlaybackProgressLoop() {
        playbackTimerTask?.cancel()
        playbackTimerTask = Task { @MainActor in
            while !Task.isCancelled, let player = audioPlayer, player.isPlaying {
                playbackCurrentTime = player.currentTime
                if player.duration > 0 { playbackDuration = player.duration }
                try? await Task.sleep(for: .milliseconds(80))
            }
            guard !Task.isCancelled else { return }
            if let player = audioPlayer, !player.isPlaying {
                isPlayingAudio = false
                if player.duration > 0 && player.currentTime >= player.duration - 0.12 {
                    playbackCurrentTime = 0
                    player.currentTime = 0
                }
            }
        }
    }

    private func stopPlayback() {
        playbackTimerTask?.cancel()
        playbackTimerTask = nil
        audioPlayer?.stop()
        audioPlayer = nil
        loadedRecordingID = nil
        isPlayingAudio = false
        playbackCurrentTime = 0
        playbackDuration = 0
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
