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

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var editingTitleRecordingID: UUID?
    @ViewState private var draftTitle = ""
    @ViewState private var isTitleHovered = false
    @ViewState private var isScrubbing = false
    @ViewState private var scrubFraction: Double = 0
    @ViewState private var isScrubberHovered = false
    @ViewState private var isMoreMenuOpen = false
    @FocusState private var isTitleFieldFocused: Bool

    var body: some View {
        if store.isRecording {
            liveTranscriptStage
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

    private var liveTranscriptStage: some View {
        VStack(alignment: .leading, spacing: NotchSpace.sm) {
            HStack(alignment: .top, spacing: NotchSpace.sm) {
                VStack(alignment: .leading, spacing: NotchSpace.xxs) {
                    Text(store.isRecordingPaused ? "录音已暂停" : "实时转写")
                        .font(NotchType.title)
                        .foregroundStyle(NotchPalette.textPrimary)
                    Text(liveTranscriptSubtitle)
                        .font(NotchType.caption)
                        .foregroundStyle(NotchPalette.textSecondary)
                }
                Spacer()
                liveLevelStrip
                    .frame(height: 24)
            }

            Rectangle()
                .fill(NotchPalette.separatorColor(for: contrast))
                .frame(height: 0.5)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: NotchSpace.xs) {
                    if store.liveTranscriptFinal.isEmpty && store.liveTranscriptInterim.isEmpty {
                        Text(liveTranscriptEmptyHint)
                            .font(NotchType.body)
                            .foregroundStyle(NotchPalette.textTertiary)
                    } else {
                        Text(store.liveTranscriptFinal)
                            .font(NotchType.body)
                            .lineSpacing(6)
                            .foregroundStyle(NotchPalette.textPrimary)
                            .textSelection(.enabled)
                        if !store.liveTranscriptInterim.isEmpty {
                            Text(store.liveTranscriptInterim)
                                .font(NotchType.body)
                                .lineSpacing(6)
                                .foregroundStyle(NotchPalette.textSecondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, NotchSpace.xxs)
            }
        }
        .padding(.horizontal, NotchSpace.md)
        .padding(.vertical, NotchSpace.sm)
    }

    private var liveLevelStrip: some View {
        HStack(spacing: NotchSpace.sm) {
            if store.recordingSourceMode != .systemAudio {
                stageLevelBar(label: "麦克风", level: store.micLevel, color: NotchPalette.warning)
            }
            if store.recordingSourceMode != .microphone {
                stageLevelBar(label: "系统声", level: store.systemLevel, color: NotchPalette.accent)
            }
        }
    }

    private func stageLevelBar(label: String, level: Float, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(NotchType.caption)
                .foregroundStyle(NotchPalette.textTertiary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(NotchPalette.borderHairline)
                    Capsule()
                        .fill(color.opacity(store.isRecordingPaused ? 0.35 : 0.92))
                        .frame(width: max(3, geo.size.width * CGFloat(min(max(level, 0), 1))))
                        .animation(NotchMotion.resolve(.linear(duration: 0.08), reduceMotion: reduceMotion), value: level)
                }
            }
            .frame(width: 56, height: 4)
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
            return "\(mode) · 实时转写\(store.asrConnectionState.displayLabel) · 重连曾超出 30 秒缓冲（本地录音完整）"
        }
        return "\(mode) · 实时转写\(store.asrConnectionState.displayLabel)"
    }

    private var liveTranscriptEmptyHint: String {
        if !store.settings.asr.enabled { return "实时转写已关闭" }
        if !store.hasASRKey { return "未配置转写密钥，仅保存本地音频" }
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

        return VStack(alignment: .leading, spacing: NotchSpace.sm) {
            headerSection(for: item)

            playbackBar(
                item: item,
                isLoaded: isLoaded,
                currentSeconds: currentSeconds,
                totalDuration: totalDuration,
                displayedProgress: displayedProgress
            )

            ScrollView(.vertical, showsIndicators: false) {
                Text(item.transcript.isEmpty ? "暂无转写内容" : item.transcript)
                    .font(NotchType.body)
                    .lineSpacing(6)
                    .foregroundStyle(item.transcript.isEmpty ? NotchPalette.textTertiary : NotchPalette.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: 500, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, NotchSpace.xxs)
                    .padding(.bottom, NotchSpace.md)
            }
        }
        .padding(.horizontal, NotchSpace.md)
        .padding(.vertical, NotchSpace.sm)
        .onChange(of: item.id) { _, _ in
            editingTitleRecordingID = nil
            isScrubbing = false
            isMoreMenuOpen = false
        }
    }

    private func headerSection(for item: RecordingItem) -> some View {
        HStack(alignment: .top, spacing: NotchSpace.sm) {
            VStack(alignment: .leading, spacing: NotchSpace.xxs) {
                if editingTitleRecordingID == item.id {
                    TextField("录音标题", text: $draftTitle)
                        .textFieldStyle(.plain)
                        .font(NotchType.title)
                        .foregroundStyle(NotchPalette.textPrimary)
                        .focused($isTitleFieldFocused)
                        .padding(.horizontal, NotchSpace.xs)
                        .padding(.vertical, 2)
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
                                .foregroundStyle(NotchPalette.textPrimary)
                                .lineLimit(1)
                            if isTitleHovered {
                                Image(systemName: "pencil")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(NotchPalette.textTertiary)
                            }
                        }
                        .padding(.horizontal, NotchSpace.xxs)
                        .padding(.vertical, 1)
                        .background(
                            isTitleHovered ? NotchPalette.hoverOverlay : Color.clear,
                            in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .onHover { isTitleHovered = $0 }
                    .help("点击修改录音标题")
                }

                HStack(spacing: 6) {
                    let group = item.groupName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !group.isEmpty && group != "录音" && group != "默认" {
                        Text(group)
                            .foregroundStyle(NotchPalette.textSecondary)
                        Text("·").foregroundStyle(NotchPalette.textTertiary)
                    }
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
                .padding(.leading, NotchSpace.xxs)
            }

            Spacer(minLength: NotchSpace.xs)

            // 主次分明的操作区：总结到笔记（唯一主按钮）+ 更多操作浮层菜单
            HStack(spacing: 6) {
                Button {
                    store.openRecordingSummarySheet(for: item.id)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 11, weight: .semibold))
                        Text("总结到笔记")
                    }
                }
                .buttonStyle(NotchButtonStyle(role: .primary))

                NotchMoreMenuButton(
                    isOpen: $isMoreMenuOpen,
                    items: [
                        NotchActionMenuItem(symbolName: "sparkles", title: "智能命名") {
                            store.renameRecordingSmartly(id: item.id)
                        },
                        NotchActionMenuItem(symbolName: "folder", title: "在访达中显示") {
                            store.revealRecordingInFinder(id: item.id)
                        },
                        NotchActionMenuItem(symbolName: "doc.on.doc", title: "复制转写文本") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(item.transcript, forType: .string)
                            store.showNotice("已复制转写文本")
                        },
                    ]
                )
            }
        }
    }

    private func playbackBar(
        item: RecordingItem,
        isLoaded: Bool,
        currentSeconds: TimeInterval,
        totalDuration: TimeInterval,
        displayedProgress: Double
    ) -> some View {
        HStack(spacing: 10) {
            NotchIconButton(
                systemName: (isLoaded && isPlayingAudio) ? "pause.fill" : "play.fill",
                isSelected: isLoaded && isPlayingAudio,
                size: NotchTheme.controlHeight,
                helpText: (isLoaded && isPlayingAudio) ? "暂停播放" : "播放录音"
            ) {
                onTogglePlayback(item)
            }

            Text(NotchFormatters.clockDuration(currentSeconds))
                .font(NotchType.captionMono)
                .monospacedDigit()
                .foregroundStyle(NotchPalette.textSecondary)
                .frame(minWidth: 36, alignment: .trailing)

            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let knobSize: CGFloat = (isScrubberHovered || isScrubbing) ? 10 : 7
                let filledWidth = width * CGFloat(displayedProgress)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(NotchPalette.borderStrong)
                        .frame(height: (isScrubberHovered || isScrubbing) ? 4.5 : 3.5)
                    Capsule()
                        .fill(NotchPalette.accent)
                        .frame(width: filledWidth, height: (isScrubberHovered || isScrubbing) ? 4.5 : 3.5)
                    Circle()
                        .fill(NotchPalette.textPrimary)
                        .frame(width: knobSize, height: knobSize)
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
            .frame(height: 20)
            .onHover { isScrubberHovered = $0 }

            Text(NotchFormatters.clockDuration(totalDuration))
                .font(NotchType.captionMono)
                .monospacedDigit()
                .foregroundStyle(NotchPalette.textTertiary)
                .frame(minWidth: 36, alignment: .leading)

            Button {
                onCyclePlaybackRate()
            } label: {
                Text(formattedPlaybackRate)
                    .font(NotchType.captionMono)
                    .monospacedDigit()
                    .frame(minWidth: 28)
            }
            .buttonStyle(NotchButtonStyle(role: playbackRate > 1.01 ? .primary : .secondary, compact: true))
            .help("切换播放倍速")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, NotchSpace.xs)
        .obsidianCard(cornerRadius: NotchRadius.m)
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
