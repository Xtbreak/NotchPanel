import AppKit
import AVFoundation
import NotchPanelCore
import SwiftUI

/// 录音历史、采集控制和播放详情共用同一个选中项。
public struct RecordingsWorkspaceView: View {
    @Bindable public var store: AppStore

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.recordingLayout) private var layout
    @ViewState private var selectedCategory: CategoryFilterSelection = .all
    @ViewState private var audioPlayer: AVAudioPlayer?
    @ViewState private var loadedRecordingID: UUID?
    @ViewState private var isPlayingAudio = false
    @ViewState private var playbackCurrentTime: TimeInterval = 0
    @ViewState private var playbackDuration: TimeInterval = 0
    @ViewState private var playbackRate: Float = 1.0
    @ViewState private var playbackVolume: Float = 1
    @ViewState private var playbackTimerTask: Task<Void, Never>?

    private static let supportedRates: [Float] = [1.0, 1.25, 1.5, 2.0]

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        HStack(spacing: 0) {
            RecordingHistoryColumn(store: store, selectedCategory: $selectedCategory) { id in
                if loadedRecordingID == id { stopPlayback() }
                store.deleteRecording(id: id)
            }
            .frame(width: layout.sidebarWidth)
            Rectangle()
                .fill(NotchPalette.separatorColor(for: contrast))
                .frame(width: 0.5)
                .padding(.top, layout.topInset)
                .padding(.bottom, layout.padding)
            RecordingDetailStageView(
                store: store,
                activePlaybackRecordingID: loadedRecordingID,
                isPlayingAudio: isPlayingAudio,
                playbackCurrentTime: $playbackCurrentTime,
                playbackDuration: playbackDuration,
                playbackRate: playbackRate,
                onTogglePlayback: { togglePlayback(for: $0) },
                onSeekPlayback: { item, fraction in seekPlayback(for: item, toFraction: fraction) },
                onCyclePlaybackRate: { cyclePlaybackRate() },
                playbackVolume: $playbackVolume
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onDisappear { stopPlayback() }
        .onChange(of: playbackVolume) { _, volume in audioPlayer?.volume = volume }
        .onChange(of: store.isStartingRecording) { _, starting in
            if starting { stopPlayback() }
        }
        .onChange(of: store.isRecording) { _, recording in
            if recording { stopPlayback() }
        }
        .onChange(of: store.selectedRecordingID) { _, nextID in
            if let loaded = loadedRecordingID, loaded != nextID {
                stopPlayback()
            }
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
            player.volume = playbackVolume
            player.rate = playbackRate
            guard player.prepareToPlay() else {
                store.showNotice("无法准备播放，请检查录音文件")
                return nil
            }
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
        guard player.play() else {
            stopPlayback()
            store.showNotice("播放失败，请检查音频输出设备")
            return
        }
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
        guard let player = audioPlayer else { return }
        playbackTimerTask = Task { @MainActor in
            while !Task.isCancelled, player.isPlaying {
                playbackCurrentTime = player.currentTime
                try? await Task.sleep(for: .milliseconds(80))
            }
            // 暂停和切换录音都会取消任务。自然结束时播放器可能已经回到零点。
            guard !Task.isCancelled, audioPlayer === player else { return }
            isPlayingAudio = false
            let position = player.currentTime
            if player.duration > 0 && position >= player.duration - 0.12 {
                player.currentTime = 0
                playbackCurrentTime = 0
            } else {
                // 设备切换等中断保留实际位置，已自然归零时同步归零。
                playbackCurrentTime = position
            }
            playbackTimerTask = nil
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
