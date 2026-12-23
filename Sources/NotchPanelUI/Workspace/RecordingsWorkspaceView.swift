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
    @ViewState private var playingRecordingID: UUID?
    @ViewState private var playbackProgress: Double = 0
    @ViewState private var playbackTimerTask: Task<Void, Never>?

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
                playingRecordingID: playingRecordingID,
                playbackProgress: playbackProgress,
                onTogglePlayback: { togglePlayback(for: $0) }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onDisappear { stopPlayback() }
    }

    // MARK: - 左侧：三键声波录音控制舱 + 极简历史列表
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
            store.showNotice("音频文件不可用")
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
