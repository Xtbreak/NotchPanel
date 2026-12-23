import AppKit
import NotchPanelCore
import SwiftUI

struct RecordingDetailStageView: View {
    @Bindable var store: AppStore
    let activePlaybackRecordingID: UUID?
    let isPlayingAudio: Bool
    let playbackCurrentTime: TimeInterval
    let playbackDuration: TimeInterval
    let playbackRate: Float
    let onTogglePlayback: (RecordingItem) -> Void
    let onSeekPlayback: (RecordingItem, Double) -> Void
    let onCyclePlaybackRate: () -> Void

    @ViewState private var editingTitleRecordingID: UUID?
    @ViewState private var draftTitle = ""
    @ViewState private var isTitleHovered = false
    @ViewState private var isScrubbing = false
    @ViewState private var scrubFraction: Double = 0
    @ViewState private var isScrubberHovered = false
    @FocusState private var isTitleFieldFocused: Bool

    var body: some View {
        if store.isRecording {
            liveTranscriptStage
        } else if let selected = store.recordings.first(where: { $0.id == store.selectedRecordingID }) {
            selectedRecordingStage(selected)
        } else {
            emptyRecordingStage
        }
    }

    private var emptyRecordingStage: some View {
        VStack(spacing: 8) {
            Image(systemName: "waveform")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(NotchTheme.textTertiary)
            Text(store.recordings.isEmpty ? "点击左侧开始录音" : "选择一条录音查看")
                .font(.system(size: 12))
                .foregroundStyle(NotchTheme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var liveTranscriptStage: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.isRecordingPaused ? "录音已暂停" : "实时转写")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(NotchTheme.textPrimary)
                    Text(liveTranscriptSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(NotchTheme.textSecondary)
                }
                Spacer()
                liveLevelStrip
                    .frame(height: 22)
            }

            Rectangle()
                .fill(NotchTheme.subtleBorder)
                .frame(height: 0.5)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    if store.liveTranscriptFinal.isEmpty && store.liveTranscriptInterim.isEmpty {
                        Text(liveTranscriptEmptyHint)
                            .font(.system(size: 13))
                            .foregroundStyle(NotchTheme.textTertiary)
                    } else {
                        Text(store.liveTranscriptFinal)
                            .font(.system(size: 13.2))
                            .lineSpacing(5.5)
                            .foregroundStyle(NotchTheme.textPrimary)
                            .textSelection(.enabled)
                        if !store.liveTranscriptInterim.isEmpty {
                            Text(store.liveTranscriptInterim)
                                .font(.system(size: 13.2))
                                .lineSpacing(5.5)
                                .foregroundStyle(NotchTheme.textSecondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var liveLevelStrip: some View {
        HStack(spacing: 12) {
            if store.recordingSourceMode != .systemAudio {
                stageLevelBar(label: "麦克风", level: store.micLevel, color: NotchTheme.recordingAmber)
            }
            if store.recordingSourceMode != .microphone {
                stageLevelBar(label: "系统声", level: store.systemLevel, color: NotchTheme.quotaNormal)
            }
        }
        .padding(.trailing, 4)
    }

    private func stageLevelBar(label: String, level: Float, color: Color) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(NotchTheme.textTertiary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(color.opacity(store.isRecordingPaused ? 0.35 : 0.92))
                        .frame(width: max(3, geo.size.width * CGFloat(min(max(level, 0), 1))))
                        .animation(.linear(duration: 0.08), value: level)
                }
            }
            .frame(width: 56, height: 3.5)
        }
    }

    private var liveTranscriptSubtitle: String {
        let mode = store.recordingSourceMode.displayName
        if !store.settings.asr.enabled {
            return "\(mode) · 实时转写已关闭"
        }
        if !store.hasASRKey {
            return "\(mode) · 未配置转写密钥"
        }
        if store.hadAudioGap {
            return "\(mode) · \(store.asrConnectionState.displayLabel) · 重连曾超出 30 秒缓冲（本地录音完整）"
        }
        return "\(mode) · \(store.asrConnectionState.displayLabel)"
    }

    private var liveTranscriptEmptyHint: String {
        if !store.settings.asr.enabled {
            return "实时转写已关闭"
        }
        if !store.hasASRKey {
            return "未配置转写密钥，仅保存本地音频"
        }
        return "正在转写..."
    }

    private func selectedRecordingStage(_ item: RecordingItem) -> some View {
        let isLoaded = activePlaybackRecordingID == item.id
        let totalDuration = isLoaded && playbackDuration > 0 ? playbackDuration : max(item.durationSeconds, 0)
        let currentSeconds = isLoaded
            ? (isScrubbing ? totalDuration * scrubFraction : playbackCurrentTime)
            : (isScrubbing ? totalDuration * scrubFraction : 0)
        let displayedProgress: Double = {
            if isScrubbing { return scrubFraction }
            guard isLoaded, totalDuration > 0 else { return 0 }
            return min(1, max(0, playbackCurrentTime / totalDuration))
        }()

        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    if editingTitleRecordingID == item.id {
                        TextField("录音标题", text: $draftTitle)
                            .textFieldStyle(.plain)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(NotchTheme.textPrimary)
                            .focused($isTitleFieldFocused)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(NotchTheme.surfaceHover, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7)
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
                            HStack(spacing: 5) {
                                Text(item.title)
                                    .font(.system(size: 15.5, weight: .semibold))
                                    .foregroundStyle(NotchTheme.textPrimary)
                                    .lineLimit(1)
                                if isTitleHovered {
                                    Image(systemName: "pencil")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(NotchTheme.textTertiary)
                                }
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(
                                isTitleHovered ? Color.white.opacity(0.05) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .onHover { isTitleHovered = $0 }
                        .help("点击修改录音标题")
                    }

                    HStack(spacing: 8) {
                        let group = item.groupName.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !group.isEmpty && group != "录音" && group != "默认" {
                            Text(group)
                                .foregroundStyle(NotchTheme.textSecondary)
                            Text("·").foregroundStyle(NotchTheme.textTertiary)
                        }
                        Text(NotchFormatters.shortRelativeDate(item.createdAt))
                            .monospacedDigit()
                            .foregroundStyle(NotchTheme.textTertiary)
                        if item.processingStatus != .ready {
                            Text(item.processingStatus.displayLabel)
                                .foregroundStyle(NotchTheme.warningAmber)
                        }
                    }
                    .font(.system(size: 11))
                    .padding(.leading, 4)
                }

                Spacer(minLength: 6)

                HStack(spacing: 5) {
                    quietIconAction("doc.text", title: "总结到笔记") {
                        store.openRecordingSummarySheet(for: item.id)
                    }
                    quietIconAction("sparkles", title: "智能命名") {
                        store.renameRecordingSmartly(id: item.id)
                    }
                    quietIconAction("folder", title: "定位文件", helpText: "在访达中显示音频文件") {
                        store.revealRecordingInFinder(id: item.id)
                    }
                    quietIconAction("doc.on.doc", title: "复制") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.transcript, forType: .string)
                        store.showNotice("已复制转写文本")
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    onTogglePlayback(item)
                } label: {
                    Image(systemName: (isLoaded && isPlayingAudio) ? "pause.fill" : "play.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(NotchTheme.textPrimary)
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.085), in: Circle())
                }
                .buttonStyle(.plain)

                Text(NotchFormatters.clockDuration(currentSeconds))
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(NotchTheme.textSecondary)
                    .frame(minWidth: 34, alignment: .trailing)

                GeometryReader { geo in
                    let width = max(1, geo.size.width)
                    let knobSize: CGFloat = (isScrubberHovered || isScrubbing) ? 10 : 7
                    let filledWidth = width * CGFloat(displayedProgress)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.10))
                            .frame(height: (isScrubberHovered || isScrubbing) ? 4.5 : 3.5)
                        Capsule()
                            .fill(NotchTheme.controlAccent)
                            .frame(width: filledWidth, height: (isScrubberHovered || isScrubbing) ? 4.5 : 3.5)
                        Circle()
                            .fill(Color.white)
                            .frame(width: knobSize, height: knobSize)
                            .shadow(color: Color.black.opacity(0.35), radius: 2, y: 1)
                            .offset(x: min(max(0, filledWidth - knobSize / 2), width - knobSize))
                            .opacity((isScrubberHovered || isScrubbing || displayedProgress > 0) ? 1 : 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let fraction = min(1, max(0, Double(value.location.x / width)))
                                isScrubbing = true
                                scrubFraction = fraction
                            }
                            .onEnded { value in
                                let fraction = min(1, max(0, Double(value.location.x / width)))
                                isScrubbing = false
                                onSeekPlayback(item, fraction)
                            }
                    )
                }
                .frame(height: 18)
                .onHover { isScrubberHovered = $0 }

                Text(NotchFormatters.clockDuration(totalDuration))
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(NotchTheme.textTertiary)
                    .frame(minWidth: 34, alignment: .leading)

                Button {
                    onCyclePlaybackRate()
                } label: {
                    Text(formattedPlaybackRate)
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(playbackRate > 1.01 ? NotchTheme.controlAccent : NotchTheme.textSecondary)
                        .frame(minWidth: 34)
                        .frame(height: 21)
                        .background(
                            playbackRate > 1.01 ? NotchTheme.controlAccent.opacity(0.14) : Color.white.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                .strokeBorder(
                                    playbackRate > 1.01 ? NotchTheme.controlAccent.opacity(0.30) : NotchTheme.subtleBorder,
                                    lineWidth: 0.6
                                )
                        )
                }
                .buttonStyle(.plain)
                .help("切换播放倍速")
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6.5)
            .obsidianCard(cornerRadius: 9)

            ScrollView(.vertical, showsIndicators: false) {
                Text(item.transcript.isEmpty ? "暂无转写内容" : item.transcript)
                    .font(.system(size: 13))
                    .lineSpacing(6)
                    .foregroundStyle(item.transcript.isEmpty ? NotchTheme.textTertiary : NotchTheme.textPrimary.opacity(0.90))
                    .textSelection(.enabled)
                    .frame(maxWidth: 480, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .onChange(of: item.id) { _, _ in
            editingTitleRecordingID = nil
            isScrubbing = false
        }
    }

    private var formattedPlaybackRate: String {
        if abs(playbackRate - 1.0) < 0.01 { return "1x" }
        if abs(playbackRate - 2.0) < 0.01 { return "2x" }
        if abs(playbackRate - 1.5) < 0.01 { return "1.5x" }
        return String(format: "%.2gx", playbackRate)
    }

    private func beginTitleEdit(for item: RecordingItem) {
        draftTitle = item.title
        editingTitleRecordingID = item.id
        DispatchQueue.main.async {
            isTitleFieldFocused = true
        }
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

    private func quietIconAction(_ symbol: String, title: String, helpText: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10))
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(NotchTheme.textSecondary)
            .padding(.horizontal, 7.5)
            .padding(.vertical, 4.5)
            .background(NotchTheme.surfaceGraphite.opacity(0.75), in: Capsule())
            .overlay(Capsule().strokeBorder(NotchTheme.subtleBorder, lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .help(helpText ?? title)
    }
}
