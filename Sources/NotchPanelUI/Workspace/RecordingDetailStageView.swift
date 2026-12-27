import AppKit
import NotchPanelCore
import SwiftUI

struct RecordingDetailStageView: View {
    @Bindable var store: AppStore
    let activePlaybackRecordingID: UUID?
    let isPlayingAudio: Bool
    let playbackCurrentTime: Binding<TimeInterval>
    let playbackDuration: TimeInterval
    let playbackRate: Float
    let onTogglePlayback: (RecordingItem) -> Void
    let onSeekPlayback: (RecordingItem, Double) -> Void
    let onCyclePlaybackRate: () -> Void

    @Binding var playbackVolume: Float
    @Environment(\.recordingLayout) private var layout
    @ViewState private var editingTitleRecordingID: UUID?
    @ViewState private var draftTitle = ""
    @ViewState private var isTitleHovered = false
    @ViewState private var isMenuHovered = false
    @FocusState private var isTitleFieldFocused: Bool

    var body: some View {
        if store.isRecording || store.isStartingRecording || store.isSavingRecording {
            RecordingLiveTranscriptView(store: store)
        } else if let selected = store.recordings.first(where: { $0.id == store.selectedRecordingID }) {
            selectedRecordingStage(selected)
        } else {
            // 首次录音及空筛选也保持同一张卡片，不展示上次的转写或计时。
            RecordingLiveTranscriptView(store: store, standby: true)
        }
    }

    private func selectedRecordingStage(_ item: RecordingItem) -> some View {
        let isLoaded = activePlaybackRecordingID == item.id
        let totalDuration = isLoaded && playbackDuration > 0 ? playbackDuration : max(item.durationSeconds, 0)
        let hasTranscript = item.transcript.contains { !$0.isWhitespace }
        let canSummarize = hasTranscript && item.processingStatus != .transcribing
        let emptyMessage = item.processingStatus == .transcribing ? "正在完成转写…" : "暂无转写内容"

        return RecordingStageLayout {
            headerSection(for: item, hasTranscript: hasTranscript)
        } transport: {
            RecordingPlaybackDeck(
                audioURL: store.services.recordingStore.audioFileURL(for: item.relativeAudioPath),
                isLoaded: isLoaded,
                isPlaying: isLoaded && isPlayingAudio,
                playbackCurrentTime: playbackCurrentTime,
                totalDuration: totalDuration,
                playbackRate: playbackRate,
                playbackVolume: $playbackVolume,
                onToggle: { onTogglePlayback(item) },
                onSeek: { onSeekPlayback(item, $0) },
                onCycleRate: onCyclePlaybackRate
            )
            .id(item.id)
        } sectionHeader: {
            HStack(spacing: NotchSpace.xs) {
                Text("转写正文")
                    .font(NotchType.headline)
                    .foregroundStyle(NotchPalette.textPrimary)
                Spacer(minLength: 0)
                Button {
                    store.openRecordingSummarySheet(for: item.id)
                } label: {
                    HStack(spacing: 6) {
                        NotchSymbol(name: "sparkles", color: canSummarize ? NotchPalette.ink : NotchPalette.textDisabled)
                            .accessibilityHidden(true)
                        Text("总结到笔记").lineLimit(1)
                    }
                }
                .buttonStyle(NotchButtonStyle(role: .primary))
                .fixedSize()
                .disabled(!canSummarize)
                .help(canSummarize ? "选择总结样式并生成笔记" : emptyMessage)
            }
        } transcript: {
            ScrollView(.vertical) {
                Text(verbatim: hasTranscript ? item.transcript : emptyMessage)
                    .font(NotchType.reading)
                    .lineSpacing(NotchType.readingSpacing)
                    .foregroundStyle(hasTranscript ? NotchPalette.textPrimary : NotchPalette.textTertiary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, NotchSpace.md)
            }
            .notchScroll(trailingGutter: NotchSpace.sm)
            .id(item.id)
        }
        .onChange(of: item.id) { _, _ in
            editingTitleRecordingID = nil
        }
    }

    private func headerSection(for item: RecordingItem, hasTranscript: Bool) -> some View {
        HStack(alignment: .center, spacing: NotchSpace.xs) {
            VStack(alignment: .leading, spacing: NotchSpace.xxs) {
                if editingTitleRecordingID == item.id {
                    TextField("录音标题", text: $draftTitle)
                        .lineLimit(1)
                        .textFieldStyle(.plain)
                        .font(.system(size: layout.isCompact ? 16 : 18, weight: .semibold))
                        .foregroundStyle(NotchPalette.textPrimary)
                        .focused($isTitleFieldFocused)
                        .padding(.horizontal, NotchSpace.xxs)
                        .padding(.vertical, 1)
                        .background(NotchPalette.surface2, in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                                .strokeBorder(NotchPalette.accent.opacity(0.65), lineWidth: 1.0)
                        )
                        .iBeamCursor()
                        .onSubmit { commitTitleEdit(for: item) }
                        .onExitCommand { cancelTitleEdit() }
                        .onChange(of: isTitleFieldFocused) { _, focused in
                            if !focused && editingTitleRecordingID == item.id {
                                commitTitleEdit(for: item)
                            }
                        }
                } else {
                    Button {
                        beginTitleEdit(for: item)
                    } label: {
                        HStack(spacing: 6) {
                            Text(item.title)
                                .font(.system(size: layout.isCompact ? 16 : 18, weight: .semibold))
                                .minimumScaleFactor(0.89)
                                .foregroundStyle(NotchPalette.textPrimary)
                                .lineLimit(1)
                            Image(systemName: "pencil")
                                .font(NotchType.captionMedium)
                                .foregroundStyle(NotchPalette.textTertiary)
                                .opacity(isTitleHovered ? 1 : 0)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, NotchSpace.xxs)
                        .padding(.vertical, 1)
                        .background(
                            isTitleHovered ? NotchPalette.hoverOverlay : Color.clear,
                            in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .notchFocusRing()
                    .onHover { isTitleHovered = $0 }
                    .help(item.title + " · 点击修改标题")
                    .accessibilityHint("修改录音标题")
                }

                HStack(spacing: 6) {
                    Text(NotchFormatters.shortRelativeDate(item.createdAt))
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textTertiary)
                    if item.processingStatus != .ready {
                        Text("·").foregroundStyle(NotchPalette.textTertiary)
                        Text(item.processingStatus.displayLabel)
                            .foregroundStyle(NotchPalette.warning)
                    }
                }
                .font(NotchType.caption)
                .lineLimit(1)
                .foregroundStyle(NotchPalette.textSecondary)
                .padding(.leading, NotchSpace.xxs)
            }
            .padding(.leading, -NotchSpace.xxs)

            Spacer(minLength: NotchSpace.xs)

            HStack(spacing: 6) {
                CategoryPickerButton(
                    store: store,
                    scope: .recording,
                    currentGroupName: item.groupName
                ) { chosen in
                    store.assignRecordingCategory(id: item.id, category: chosen)
                }

                Menu {
                    Button("智能命名", systemImage: "sparkles") {
                        store.renameRecordingSmartly(id: item.id)
                    }
                    .disabled(!hasTranscript || item.processingStatus == .naming)
                    Button("在访达中显示", systemImage: "folder") {
                        store.revealRecordingInFinder(id: item.id)
                    }
                    Button("复制转写文本", systemImage: "doc.on.doc") {
                        guard hasTranscript else { return }
                        NSPasteboard.general.clearContents()
                        let copied = NSPasteboard.general.setString(item.transcript, forType: .string)
                        store.showNotice(copied ? "已复制转写文本" : "复制失败，请重试")
                    }
                    .disabled(!hasTranscript)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(NotchType.headline)
                        .foregroundStyle(NotchPalette.textSecondary)
                        .frame(width: NotchTheme.controlHeight, height: NotchTheme.controlHeight)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: NotchTheme.controlHeight, height: NotchTheme.controlHeight)
                .contentShape(Circle())
                .background(isMenuHovered ? NotchPalette.surface3 : NotchPalette.surface1, in: Circle())
                .onHover { isMenuHovered = $0 }
                .help("更多操作")
                .accessibilityLabel("更多录音操作")
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func beginTitleEdit(for item: RecordingItem) {
        draftTitle = item.title
        editingTitleRecordingID = item.id
        DispatchQueue.main.async { isTitleFieldFocused = true }
    }

    private func commitTitleEdit(for item: RecordingItem) {
        store.renameRecording(id: item.id, title: draftTitle)
        editingTitleRecordingID = nil
        isTitleFieldFocused = false
    }

    private func cancelTitleEdit() {
        editingTitleRecordingID = nil
        isTitleFieldFocused = false
    }
}
