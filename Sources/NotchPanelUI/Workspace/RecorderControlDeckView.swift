import NotchPanelCore
import SwiftUI

/// 录音与回放共用图形。两个符号的可见边界均为 15 × 17，三角形向右校正重心。
struct RecordingTransportGlyph: View {
    let isPlay: Bool
    let diameter: CGFloat

    var body: some View {
        let side: CGFloat = diameter < 36 ? 17 : 20
        symbol.applying(CGAffineTransform(scaleX: side / 24, y: side / 24))
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }

    private var symbol: Path {
        Path { path in
            if isPlay {
                path.move(to: CGPoint(x: 6.25, y: 5.2))
                path.addQuadCurve(to: CGPoint(x: 7.8, y: 3.5), control: CGPoint(x: 6.25, y: 3.5))
                path.addQuadCurve(to: CGPoint(x: 8.8, y: 3.85), control: CGPoint(x: 8.25, y: 3.5))
                path.addLine(to: CGPoint(x: 20.15, y: 10.55))
                path.addQuadCurve(to: CGPoint(x: 20.15, y: 13.45), control: CGPoint(x: 22.35, y: 12))
                path.addLine(to: CGPoint(x: 8.8, y: 20.15))
                path.addQuadCurve(to: CGPoint(x: 7.8, y: 20.5), control: CGPoint(x: 8.25, y: 20.5))
                path.addQuadCurve(to: CGPoint(x: 6.25, y: 18.8), control: CGPoint(x: 6.25, y: 20.5))
                path.closeSubpath()
            } else {
                for x in [4.5, 14.7] {
                    path.addRoundedRect(
                        in: CGRect(x: x, y: 3.5, width: 4.8, height: 17),
                        cornerSize: CGSize(width: 2, height: 2)
                    )
                }
            }
        }
    }
}

/// 卡片与主按钮位置不随录音生命周期改变，紧凑模式保留至少 36pt 的命中范围。
struct RecorderControlDeckView: View {
    @Bindable var store: AppStore

    @Environment(\.recordingLayout) private var layout
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var changingPause = false

    static func hitSize(for diameter: CGFloat) -> CGFloat { max(36, diameter + 1) }

    private var isIdle: Bool {
        !store.isRecording && !store.isStartingRecording && !store.isSavingRecording
    }

    private var controlsBusy: Bool {
        store.isStartingRecording || store.isSavingRecording || changingPause
    }

    private var hitSize: CGFloat { Self.hitSize(for: layout.discSize) }
    private var statusColor: Color { store.isRecordingPaused ? NotchPalette.warning : NotchPalette.recording }
    private var radius: CGFloat { NotchRadius.m }
    private var leading: CGFloat { layout.padding }
    private var trailing: CGFloat { layout.padding - (hitSize - layout.discSize) / 2 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if isIdle {
                startButton
                    .contextMenu {
                        Button("打开设置") { store.selectedTab = .settings }
                    }
                    .accessibilityAction(named: "打开设置") { store.selectedTab = .settings }
            } else {
                HStack(spacing: max(0, 7 - hitSize + layout.discSize)) {
                    statusInfoColumn
                    Spacer(minLength: 2)
                    if store.isRecording {
                        if !layout.isSmall {
                            RecordingMeter(store: store, source: .combined)
                                .frame(width: layout.isCompact ? 24 : 30, height: 22)
                                .accessibilityHidden(true)
                        }
                        pauseResumeButton
                    }
                    stopButton
                }
                .padding(.leading, leading)
                .padding(.trailing, trailing)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: layout.cardHeight)
        .background {
            shape.fill(NotchPalette.surface1)
            if store.isRecording { shape.fill(statusColor.opacity(0.055)) }
        }
        .overlay {
            shape.strokeBorder(
                store.isRecording ? statusColor.opacity(0.44) : NotchPalette.borderColor(for: contrast),
                lineWidth: contrast == .increased ? 1 : 0.75
            )
            .allowsHitTesting(false)
        }
    }

    private var startButton: some View {
        Button {
            guard isIdle, !controlsBusy else { return }
            Task { await store.startRecording() }
        } label: {
            HStack(spacing: NotchSpace.xs) {
                Text("开始录音")
                    .font(NotchType.calloutSemibold)
                    .foregroundStyle(NotchPalette.textPrimary)
                Spacer(minLength: 0)
                Circle().fill(.white)
                    .frame(width: 10, height: 10)
                    .frame(width: layout.discSize, height: layout.discSize)
                    .background(NotchPalette.recording, in: Circle())
                    .frame(width: hitSize, height: hitSize)
            }
            .padding(.leading, leading)
            .padding(.trailing, trailing)
            .frame(maxWidth: .infinity)
            .frame(height: layout.cardHeight)
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .buttonStyle(RecorderDeckButtonStyle(corner: radius))
        .disabled(controlsBusy)
        .notchFocusRing(radius: radius, outset: 0)
        .notchHelp("开始录音")
        .accessibilityLabel("开始录音")
    }

    private var statusInfoColumn: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(statusTitle)
                    .font(layout.isCompact ? NotchType.captionSemibold : NotchType.bodySemibold)
                    .foregroundStyle(store.isRecordingPaused ? NotchPalette.warning : NotchPalette.textPrimary)
                    .lineLimit(1)
            }
            if store.isRecording || store.isSavingRecording {
                Text(NotchFormatters.clockDuration(store.recordingElapsed))
                    .font(NotchType.captionMono)
                    .monospacedDigit()
                    .contentTransition(.identity)
                    .foregroundStyle(NotchPalette.textSecondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var pauseResumeButton: some View {
        let label = store.isRecordingPaused ? "继续录音" : "暂停录音"
        return Button {
            guard !controlsBusy else { return }
            changingPause = true
            Task {
                defer { changingPause = false }
                await store.toggleRecordingPause()
            }
        } label: {
            RecordingTransportGlyph(isPlay: store.isRecordingPaused, diameter: layout.discSize)
                .foregroundStyle(store.isRecordingPaused ? NotchPalette.warning : NotchPalette.textPrimary)
                .frame(width: layout.discSize, height: layout.discSize)
                .background(store.isRecordingPaused ? NotchPalette.warning.opacity(0.16) : NotchPalette.surface2, in: Circle())
                .overlay(Circle().strokeBorder(store.isRecordingPaused ? NotchPalette.warning.opacity(0.40) : NotchPalette.borderStrong, lineWidth: 0.75))
                .frame(width: hitSize, height: hitSize)
                .contentShape(Circle())
        }
        .buttonStyle(RecorderDeckButtonStyle(corner: hitSize / 2))
        .disabled(controlsBusy)
        .notchFocusRing(radius: hitSize / 2, outset: 1)
        .notchHelp(label)
        .accessibilityLabel(label)
    }

    private var stopButton: some View {
        let label = store.isStartingRecording || store.isSavingRecording ? statusTitle : "停止并保存录音"
        return Button {
            guard store.isRecording, !controlsBusy else { return }
            Task { await store.stopRecording() }
        } label: {
            Group {
                if store.isStartingRecording || store.isSavingRecording {
                    Image(systemName: store.isSavingRecording ? "tray.and.arrow.down.fill" : "hourglass")
                        .font(NotchType.bodySemibold)
                } else {
                    let side: CGFloat = layout.isCompact ? 11 : 13
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .frame(width: side, height: side)
                }
            }
            .foregroundStyle(Color.white)
            .frame(width: layout.discSize, height: layout.discSize)
            .background(NotchPalette.recording, in: Circle())
            .frame(width: hitSize, height: hitSize)
            .contentShape(Circle())
        }
        .buttonStyle(RecorderDeckButtonStyle(corner: hitSize / 2))
        .disabled(controlsBusy)
        .notchFocusRing(radius: hitSize / 2, outset: 1)
        .notchHelp(label)
        .accessibilityLabel(label)
    }

    private var statusTitle: String {
        if store.isStartingRecording { return "正在启动" }
        if store.isSavingRecording { return "正在保存" }
        return store.isRecordingPaused ? "已暂停" : "录音中"
    }
}

private struct RecorderDeckButtonStyle: ButtonStyle {
    let corner: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = isEnabled && configuration.isPressed
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(pressed ? Color.black.opacity(0.16) : NotchPalette.hoverOverlay)
                    .opacity(pressed || (isEnabled && isHovered) ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .opacity(isEnabled ? 1 : 0.65)
            .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: pressed)
            .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isHovered)
            .onHover { isHovered = $0 }
    }
}
