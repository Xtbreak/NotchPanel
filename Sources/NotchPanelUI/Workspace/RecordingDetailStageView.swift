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
    @ViewState private var renamingID: UUID?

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
                    store: store,
                    recordingID: item.id,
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
    }

    private func seek(_ item: RecordingItem, to target: RecordingSeekTarget) {
        if onSeekPlayback(item, target) { seekRevision &+= 1 }
    }

    private func headerSection(for item: RecordingItem, hasTranscript: Bool) -> some View {
        let canSummarize = hasTranscript && item.processingStatus != .transcribing
        let emptyMessage = item.processingStatus == .transcribing ? "正在完成转写…" : "暂无转写内容"
        return ReadingCardHeader(
            store: store, scope: .recording, itemID: item.id, title: item.title,
            date: item.createdAt, groupName: item.groupName, renamingID: $renamingID
        ) {
            if let noteID = store.summaryNoteID(for: item.id) {
                Button("查看笔记") {
                    store.selectNote(id: noteID)
                    store.selectedTab = .notes
                }
                .buttonStyle(NotchLinkStyle())
                .notchFocusRing()
                .fixedSize()
            }
            if item.processingStatus != .ready {
                Text("·").foregroundStyle(NotchPalette.textTertiary)
                Text(item.processingStatus.displayLabel)
                    .foregroundStyle(NotchPalette.warning)
            }
        } primary: {
            summaryButton(for: item.id, available: canSummarize, emptyMessage: emptyMessage)
        } items: {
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
        }
    }

    private func summaryButton(for id: UUID, available: Bool, emptyMessage: String) -> some View {
        let running = store.summaryJob?.recordingID == id
        let needsSave = store.summaryNeedsSave(for: id)
        let failure = store.summaryFailure(for: id)
        let enabled = (available || needsSave) && !store.isGeneratingSummary
        let title: String
        let hint: String
        if running {
            title = store.summaryJob?.isSaving == true ? "保存笔记中" : "后台生成中"
            hint = "可以切换页面或收起面板"
        } else if needsSave {
            title = "重试保存"
            hint = "笔记保留在本机内存中，点击重新保存"
        } else {
            title = failure == nil ? "总结到笔记" : "重试总结"
            hint = available ? (failure ?? "选择总结样式并生成笔记") : emptyMessage
        }
        return ReadingCardAction(symbol: running ? "hourglass" : "doc.text", title: title,
                                 running: running, enabled: enabled) {
            if needsSave {
                store.retrySummarySave(for: id)
            } else {
                store.openRecordingSummarySheet(for: id)
            }
        }
        .notchHelp(!running && store.isGeneratingSummary ? "另一条录音正在生成笔记" : hint)
    }
}
