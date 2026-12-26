import AppKit
import AVFoundation
import NotchPanelCore
import SwiftUI

/// 录音历史、采集控制和播放详情共用同一个选中项。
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

    public var body: some View {
        HStack(spacing: 0) {
            RecordingHistoryColumn(store: store, selectedCategory: $selectedCategory) { id in
                if loadedRecordingID == id { stopPlayback() }
                store.deleteRecording(id: id)
            }
            .frame(width: 260)
            .notchSidebarSurface()
            Rectangle()
                .fill(NotchPalette.separatorColor(for: contrast))
                .frame(width: 0.5)
            RecordingDetailStageView(
                store: store,
                activePlaybackRecordingID: loadedRecordingID,
                isPlayingAudio: isPlayingAudio,
                playbackCurrentTime: $playbackCurrentTime,
                playbackDuration: playbackDuration,
                playbackRate: playbackRate,
                onTogglePlayback: { togglePlayback(for: $0) },
                onSeekPlayback: { item, fraction in seekPlayback(for: item, toFraction: fraction) },
                onCyclePlaybackRate: { cyclePlaybackRate() }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onDisappear { stopPlayback() }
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

private struct RecordingHistoryColumn: View {
    @Bindable var store: AppStore
    @Binding var selectedCategory: CategoryFilterSelection
    let onDelete: (UUID) -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let visible = store.recordings.filter { selectedCategory.matches(groupName: $0.groupName) }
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

            recordingsList(visible)
        }
        .onChange(of: visible.map(\.id), initial: true) { _, ids in
            if let selected = store.selectedRecordingID, ids.contains(selected) { return }
            if store.selectedRecordingID != ids.first { store.selectedRecordingID = ids.first }
        }
        .onChange(of: store.selectedRecordingID) { _, id in
            // 新保存或撤销恢复的条目若不在当前筛选范围内，明确回到全部。
            if let id, !visible.contains(where: { $0.id == id }), store.recordings.contains(where: { $0.id == id }) {
                selectedCategory = .all
            }
        }
    }

    @ViewBuilder
    private func recordingsList(_ filteredRecordings: [RecordingItem]) -> some View {
        let categories = store.recordingCategories
        Group {
            if filteredRecordings.isEmpty && selectedCategory == .all {
                Spacer(minLength: 0)
            } else if filteredRecordings.isEmpty {
                VStack(spacing: NotchSpace.xs) {
                    Text(emptyRecordingsMessage)
                        .font(NotchType.calloutRegular)
                        .foregroundStyle(NotchPalette.textSecondary)
                        .multilineTextAlignment(.center)
                    Button("查看全部") { selectedCategory = .all }
                        .buttonStyle(NotchButtonStyle(role: .secondary))
                }
                .padding(.horizontal, NotchSpace.sm)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: NotchSpace.xxs) {
                            ForEach(filteredRecordings) { item in
                                RecordingRowView(
                                    item: item,
                                    isSelected: store.selectedRecordingID == item.id && !store.isRecording,
                                    showCategoryBadge: selectedCategory == .all,
                                    availableCategories: categories,
                                    onSelect: { store.selectedRecordingID = item.id },
                                    onAssignCategory: { cat in store.assignRecordingCategory(id: item.id, category: cat) },
                                    onDelete: { onDelete(item.id) }
                                )
                                .id(item.id)
                            }
                        }
                        .padding(NotchSpace.xs)
                    }
                    .notchScroll()
                    .onChange(of: store.selectedRecordingID, initial: true) { _, selectedID in
                        guard let selectedID else { return }
                        proxy.scrollTo(selectedID, anchor: selectedID == filteredRecordings.first?.id ? .top : nil)
                    }
                }
            }
        }
    }

    private var emptyRecordingsMessage: String {
        if let cat = selectedCategory.activeNamedCategory { return "「\(cat)」下还没有录音" }
        if selectedCategory == .unassigned { return "没有未分类录音" }
        return "还没有录音"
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
        let activeCategory = ContentCategoryScope.normalizedCategoryName(item.groupName)

        HStack(spacing: 2) {
            Button(action: onSelect) {
                HStack(spacing: NotchSpace.xs) {
                    NotchMedallion(symbol: "waveform", isSelected: isSelected)
                    VStack(alignment: .leading, spacing: NotchTheme.sidebarLineSpacing) {
                        Text(item.title)
                            .font(isSelected ? NotchType.bodySemibold : NotchType.body)
                            .foregroundStyle(NotchPalette.textPrimary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            if item.processingStatus != .ready {
                                Text(item.processingStatus.displayLabel)
                                    .foregroundStyle(NotchPalette.warning)
                            } else if showCategoryBadge, let category = activeCategory {
                                Text(category)
                                    .font(NotchType.captionMedium)
                                    .foregroundStyle(NotchPalette.textSecondary)
                                Text("·")
                            }
                            Text(NotchFormatters.shortRelativeDate(item.createdAt))
                                .layoutPriority(1)
                            Spacer(minLength: 0)
                            Text(NotchFormatters.clockDuration(item.durationSeconds))
                                .font(NotchType.captionMono)
                                .fixedSize()
                        }
                        .font(NotchType.caption)
                        .lineLimit(1)
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: NotchTheme.sidebarRowHeight, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .notchFocusRing(radius: 12)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction(named: "删除录音") { onDelete() }
            .help(item.title)
            if isHovering || isSelected {
                NotchIconButton(
                    systemName: "trash",
                    tint: isHovering ? NotchPalette.danger : NotchPalette.textTertiary,
                    size: 24,
                    helpText: "删除录音",
                    action: onDelete
                )
                .transition(.opacity)
            } else {
                Color.clear.frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onSelect)
            }
        }
        .padding(.horizontal, 10)
        .notchSelectionRow(selected: isSelected, hovered: isHovering)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isSelected)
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
