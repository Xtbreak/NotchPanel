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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var editingTitleRecordingID: UUID?
    @ViewState private var draftTitle = ""
    @ViewState private var isTitleHovered = false
    @ViewState private var isPlayHovered = false
    @FocusState private var isTitleFieldFocused: Bool

    var body: some View {
        if store.isRecording {
            RecordingLiveTranscriptView(store: store)
        } else if let selected = store.recordings.first(where: { $0.id == store.selectedRecordingID }) {
            selectedRecordingStage(selected)
        } else if store.recordings.isEmpty && !store.isSavingRecording && !store.isStartingRecording {
            NotchEmptyStateView(symbolName: "waveform", message: "还没有录音")
        } else {
            Color.clear
        }
    }

    private func selectedRecordingStage(_ item: RecordingItem) -> some View {
        let isLoaded = activePlaybackRecordingID == item.id
        let totalDuration = isLoaded && playbackDuration > 0 ? playbackDuration : max(item.durationSeconds, 0)
        let hasTranscript = item.transcript.contains { !$0.isWhitespace }
        let canSummarize = hasTranscript && item.processingStatus != .transcribing
        let emptyMessage = item.processingStatus == .transcribing ? "正在完成转写…" : "暂无转写内容"

        return VStack(alignment: .leading, spacing: NotchSpace.sm) {
            headerSection(for: item, hasTranscript: hasTranscript)
                .zIndex(1)

            playbackBar(item: item, isLoaded: isLoaded, totalDuration: totalDuration)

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
        .padding(.horizontal, NotchSpace.md)
        .padding(.vertical, NotchSpace.sm)
        .onChange(of: item.id) { _, _ in
            editingTitleRecordingID = nil
        }
    }

    private func headerSection(for item: RecordingItem, hasTranscript: Bool) -> some View {
        HStack(alignment: .top, spacing: NotchSpace.sm) {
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
                .fixedSize()
                .help("更多操作")
                .accessibilityLabel("更多录音操作")
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func playbackBar(
        item: RecordingItem,
        isLoaded: Bool,
        totalDuration: TimeInterval
    ) -> some View {
        let playing = isLoaded && isPlayingAudio
        return HStack(spacing: 10) {
            Button {
                onTogglePlayback(item)
            } label: {
                NotchMedallion(symbol: playing ? "pause.fill" : "play.fill", isSelected: true, size: 28)
                    .frame(width: 32, height: 32)
                    .overlay {
                        Circle().strokeBorder(NotchPalette.accent, lineWidth: isPlayHovered ? 2 : 0)
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(NotchPressStyle(scale: NotchMotion.iconPressScale))
            .notchFocusRing(radius: 16, outset: 2)
            .help(playing ? "暂停播放" : "播放录音")
            .accessibilityLabel(playing ? "暂停播放" : "播放录音")
            .onHover { isPlayHovered = $0 }
            .animation(reduceMotion ? nil : NotchMotion.fast, value: isPlayHovered)

            RecordingPlaybackProgress(
                playbackCurrentTime: playbackCurrentTime,
                isLoaded: isLoaded,
                totalDuration: totalDuration,
                onSeek: { onSeekPlayback(item, $0) }
            )
            .id(item.id)

            Button {
                onCyclePlaybackRate()
            } label: {
                Text(formattedPlaybackRate)
                    .font(NotchType.captionMono)
                    .monospacedDigit()
                    .frame(width: 38)
                    .lineLimit(1)
            }
            .buttonStyle(NotchButtonStyle(role: playbackRate > 1.01 ? .primary : .secondary, compact: true))
            .help("切换播放倍速")
            .accessibilityLabel("播放倍速")
            .accessibilityValue(Text(formattedPlaybackRate))
        }
        .padding(.horizontal, NotchSpace.xs)
        .padding(.vertical, NotchSpace.xs)
        .obsidianCard(cornerRadius: 24)
    }

    private var formattedPlaybackRate: String {
        if abs(playbackRate - 1.0) < 0.01 { return "1x" }
        if abs(playbackRate - 2.0) < 0.01 { return "2x" }
        if abs(playbackRate - 1.5) < 0.01 { return "1.5x" }
        return String(format: "%.2fx", playbackRate)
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

/// 只有时间和进度条读取播放时钟，拖动取消时自动还原到播放器的位置。
struct RecordingPlaybackProgress: View {
    @Binding var playbackCurrentTime: TimeInterval
    let isLoaded: Bool
    let totalDuration: TimeInterval
    let onSeek: (Double) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var isHovered = false
    @FocusState private var isFocused: Bool
    @GestureState private var scrubFraction: Double? = nil
    private var canSeek: Bool { isEnabled && totalDuration > 0 }

    var body: some View {
        let current = scrubFraction.map { totalDuration * $0 } ?? (isLoaded ? playbackCurrentTime : 0)
        let progress = totalDuration > 0 ? min(1, max(0, current / totalDuration)) : 0
        let elapsed = NotchFormatters.clockDuration(current)
        let duration = NotchFormatters.clockDuration(totalDuration)
        HStack(spacing: 10) {
            Text(elapsed)
                .font(NotchType.calloutMono)
                .monospacedDigit()
                .foregroundStyle(NotchPalette.textPrimary)
                .fixedSize()
                .frame(minWidth: totalDuration >= 3600 ? 60 : 36, alignment: .trailing)

            scrubber(progress: progress)
                .frame(height: 28)
                .onHover { isHovered = $0 }
                .focusable(canSeek)
                .focused($isFocused)
                .focusEffectDisabled()
                .notchNavigationKeys([.leftArrow, .rightArrow], enabled: canSeek) { key in
                    seek(to: current + (key == .rightArrow ? 5 : -5))
                    return .handled
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("播放进度")
                .accessibilityValue(Text("\(elapsed) / \(duration)"))
                .accessibilityAdjustableAction { direction in
                    seek(to: current + (direction == .increment ? 5 : -5))
                }

            Text(duration)
                .font(NotchType.captionMono)
                .monospacedDigit()
                .foregroundStyle(NotchPalette.textSecondary)
                .fixedSize()
                .frame(minWidth: 36, alignment: .leading)
        }
    }

    private func scrubber(progress: Double) -> some View {
        GeometryReader { geo in
            let diameter: CGFloat = 14
            let travel = max(1, geo.size.width - diameter)
            let offset = travel * CGFloat(progress)
            let engaged = isEnabled && (isHovered || isFocused || scrubFraction != nil)
            ZStack(alignment: .leading) {
                Capsule(style: .circular)
                    .fill(NotchPalette.borderColor(for: contrast, strong: true))
                    .frame(height: 5)
                    .padding(.horizontal, diameter / 2)
                Capsule(style: .circular)
                    .fill(NotchPalette.accent)
                    .frame(width: offset, height: 5)
                    .offset(x: diameter / 2)
                Circle()
                    .fill(NotchPalette.selectionFill)
                    .frame(width: diameter, height: diameter)
                    .overlay {
                        if canSeek && isFocused {
                            Circle()
                                .strokeBorder(NotchPalette.focusRing, lineWidth: 2)
                                .padding(-4)
                                .allowsHitTesting(false)
                        }
                    }
                    .scaleEffect(engaged ? 1 : 12 / diameter)
                    .animation(reduceMotion ? nil : NotchMotion.fast, value: engaged)
                    .offset(x: offset)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($scrubFraction) { value, fraction, _ in
                        fraction = min(1, max(0, Double((value.location.x - diameter / 2) / travel)))
                    }
                    .onChanged { _ in isFocused = true }
                    .onEnded { value in
                        // 时长尚未载入时仍允许按比例定位，播放器会使用文件的实际时长。
                        guard isEnabled else { return }
                        onSeek(min(1, max(0, Double((value.location.x - diameter / 2) / travel))))
                    }
            )
            .allowsHitTesting(isEnabled)
        }
    }

    private func seek(to seconds: Double) {
        guard canSeek else { return }
        onSeek(min(1, max(0, seconds / totalDuration)))
    }
}
