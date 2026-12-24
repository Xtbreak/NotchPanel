import AppKit
import AVFoundation
import NotchPanelCore
import SwiftUI

/// 录音室级精简布局：
/// - 左侧控制台、单行类别筛选条与历史列表以 0.5pt 细线分隔，选中行采用 surface2 与 2pt Signal Blue 指示条
public struct RecordingsWorkspaceView: View {
    @Bindable public var store: AppStore

    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var selectedCategory: CategoryFilterSelection = .all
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

    private var filteredRecordings: [RecordingItem] {
        store.recordings.filter { selectedCategory.matches(groupName: $0.groupName) }
    }

    public var body: some View {
        HStack(spacing: 0) {
            leftColumn
                .frame(width: 268)
            Rectangle()
                .fill(NotchPalette.separatorColor(for: contrast))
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

    private var leftColumn: some View {
        VStack(spacing: 0) {
            VStack(spacing: NotchSpace.xs) {
                RecorderControlDeckView(store: store)
                CategoryFilterBar(
                    store: store,
                    scope: .recording,
                    selection: $selectedCategory
                )
            }
            .padding(.horizontal, NotchSpace.sm)
            .padding(.top, NotchSpace.sm)
            .padding(.bottom, NotchSpace.xs)

            Rectangle()
                .fill(NotchPalette.separatorColor(for: contrast))
                .frame(height: 0.5)

            recordingsList
        }
    }

    private var recordingsList: some View {
        ZStack(alignment: .bottom) {
            if filteredRecordings.isEmpty {
                NotchEmptyStateView(
                    symbolName: "waveform",
                    message: emptyRecordingsMessage,
                    actionTitle: selectedCategory == .all ? "开始录音" : "查看全部",
                    action: {
                        if selectedCategory == .all {
                            Task { await store.startRecording() }
                        } else {
                            selectedCategory = .all
                        }
                    }
                )
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: NotchSpace.xxs) {
                        ForEach(filteredRecordings) { item in
                            RecordingRowView(
                                item: item,
                                isSelected: store.selectedRecordingID == item.id && !store.isRecording,
                                showCategoryBadge: selectedCategory == .all,
                                availableCategories: store.recordingCategories,
                                onSelect: { store.selectedRecordingID = item.id },
                                onAssignCategory: { cat in store.assignRecordingCategory(id: item.id, category: cat) },
                                onDelete: {
                                    if loadedRecordingID == item.id { stopPlayback() }
                                    store.deleteRecording(id: item.id)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, NotchSpace.xs)
                    .padding(.top, NotchSpace.xs)
                    .padding(.bottom, NotchSpace.lg)
                }

                LinearGradient(
                    colors: [NotchPalette.canvas.opacity(0.0), NotchPalette.canvas.opacity(0.92)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: NotchSpace.lg)
                .allowsHitTesting(false)
            }
        }
    }

    private var emptyRecordingsMessage: String {
        if let cat = selectedCategory.activeNamedCategory { return "「\(cat)」下还没有录音" }
        if selectedCategory == .unassigned { return "没有未分类录音" }
        return "还没有录音"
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
    let showCategoryBadge: Bool
    let availableCategories: [String]
    let onSelect: () -> Void
    let onAssignCategory: (String?) -> Void
    let onDelete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        let activeCategory = ContentCategoryScope.normalizedCategoryName(item.groupName)

        HStack(spacing: NotchSpace.xs) {
            Capsule(style: .continuous)
                .fill(isSelected ? NotchPalette.accent : Color.clear)
                .frame(width: 2, height: 22)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(isSelected ? NotchType.bodySemibold : NotchType.body)
                    .foregroundStyle(isSelected ? NotchPalette.textPrimary : NotchPalette.textPrimary.opacity(0.86))
                    .lineLimit(1)

                HStack(spacing: 5) {
                    if showCategoryBadge, let cat = activeCategory {
                        Text(cat)
                            .font(NotchType.captionMedium)
                            .foregroundStyle(NotchPalette.textSecondary)
                        Text("·")
                            .font(NotchType.caption)
                            .foregroundStyle(NotchPalette.textTertiary)
                    }
                    Text(NotchFormatters.shortRelativeDate(item.createdAt))
                        .font(NotchType.caption)
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textTertiary)
                    Text("·")
                        .font(NotchType.caption)
                        .foregroundStyle(NotchPalette.textTertiary)
                    Text(NotchFormatters.clockDuration(item.durationSeconds))
                        .font(NotchType.captionMono)
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textSecondary)
                    if item.processingStatus != .ready {
                        Text(item.processingStatus.displayLabel)
                            .font(NotchType.captionMedium)
                            .foregroundStyle(NotchPalette.warning)
                    }
                }
            }

            Spacer(minLength: NotchSpace.xxs)

            if isHovering {
                NotchIconButton(
                    systemName: "trash",
                    tint: NotchPalette.danger,
                    size: 24,
                    helpText: "删除录音",
                    action: onDelete
                )
                .transition(.opacity)
            }
        }
        .padding(.leading, NotchSpace.xxs)
        .padding(.trailing, NotchSpace.xs)
        .padding(.vertical, NotchSpace.xs)
        .background(
            isSelected
                ? NotchPalette.surface2
                : (isHovering ? NotchPalette.hoverOverlay : Color.clear),
            in: shape
        )
        .contentShape(shape)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isHovering)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isSelected)
        .onTapGesture { onSelect() }
        .onHover { isHovering = $0 }
        .contextMenu {
            Menu("移动到类别") {
                Button("未分类") { onAssignCategory(nil) }
                if !availableCategories.isEmpty { Divider() }
                ForEach(availableCategories, id: \.self) { category in
                    Button(category) { onAssignCategory(category) }
                }
            }
            Divider()
            Button("删除录音", role: .destructive) { onDelete() }
        }
    }
}
