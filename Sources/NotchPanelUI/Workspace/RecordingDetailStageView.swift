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
    let onSeekPlayback: (RecordingItem, RecordingSeekTarget) -> Bool
    @ViewState private var seekRevision = 0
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
            NotchEmptyStateView(
                symbolName: "waveform",
                message: store.recordings.isEmpty ? "点击左侧按钮开始录制第一条录音" : "选择一条录音查看转写详情",
                actionTitle: store.recordings.isEmpty ? "开始录音" : nil,
                action: store.recordings.isEmpty ? { Task { await store.startRecording() } } : nil
            )
        }
    }

    private func selectedRecordingStage(_ item: RecordingItem) -> some View {
        let isLoaded = activePlaybackRecordingID == item.id
        let totalDuration = isLoaded && playbackDuration > 0 ? playbackDuration : max(item.durationSeconds, 0)
        let hasTranscript = item.transcript.contains { !$0.isWhitespace }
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
                onSeek: { seek(item, to: .fraction($0)) },
                onCycleRate: onCyclePlaybackRate
            )
            .id(item.id)
        } transcript: {
            if let timeline = RecordingTranscriptTimeline(item, duration: totalDuration) {
                RecordingTranscriptView(
                    timeline: timeline,
                    playbackCurrentTime: isLoaded ? playbackCurrentTime : .constant(0),
                    seekRevision: seekRevision,
                    seek: { seek(item, to: .seconds($0)) }
                )
                .id(item.id)
            } else {
                ScrollView(.vertical) {
                    Text(verbatim: hasTranscript ? item.transcript : emptyMessage)
                        .font(NotchType.reading)
                        .lineSpacing(6)
                        .foregroundStyle(hasTranscript ? NotchPalette.textPrimary : NotchPalette.textTertiary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, NotchSpace.xxs)
                        .padding(.bottom, NotchSpace.md)
                }
                .notchScroll()
                .id(item.id)
            }
        }
        .onChange(of: item.id) { _, _ in
            editingTitleRecordingID = nil
        }
    }

    private func seek(_ item: RecordingItem, to target: RecordingSeekTarget) {
        if onSeekPlayback(item, target) { seekRevision &+= 1 }
    }

    private func headerSection(for item: RecordingItem, hasTranscript: Bool) -> some View {
        let canSummarize = hasTranscript && item.processingStatus != .transcribing
        let emptyMessage = item.processingStatus == .transcribing ? "正在完成转写…" : "暂无转写内容"
        return HStack(alignment: .top, spacing: NotchSpace.xs) {
            VStack(alignment: .leading, spacing: NotchSpace.xxs) {
                if editingTitleRecordingID == item.id {
                    TextField("录音标题", text: $draftTitle)
                        .lineLimit(1)
                        .textFieldStyle(.plain)
                        .font(NotchType.title)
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
                                .font(NotchType.title)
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
                    .notchHelp(item.title + " · 点击修改标题")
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

            Spacer(minLength: NotchSpace.xs)

            HStack(spacing: 6) {
                CategoryPickerButton(
                    store: store,
                    scope: .recording,
                    currentGroupName: item.groupName
                ) { chosen in
                    store.assignRecordingCategory(id: item.id, category: chosen)
                }

                Button {
                    store.openRecordingSummarySheet(for: item.id)
                } label: {
                    HStack(spacing: 6) {
                        NotchSymbol(name: "doc.text", color: canSummarize ? NotchPalette.accent : NotchPalette.textDisabled)
                            .accessibilityHidden(true)
                        Text("总结到笔记").lineLimit(1)
                    }
                }
                .buttonStyle(NotchButtonStyle(role: .primary))
                .fixedSize()
                .disabled(!canSummarize)
                .notchHelp(canSummarize ? "选择总结样式并生成笔记" : emptyMessage)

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
                .background(isMenuHovered ? NotchPalette.hoverOverlay : Color.clear, in: RoundedRectangle(cornerRadius: NotchRadius.s))
                .onHover { isMenuHovered = $0 }
                .notchHelp("更多操作")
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
