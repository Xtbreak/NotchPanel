import NotchPanelCore
import SwiftUI

/// 录音控制台。电平取自采集事件，暂停时停止动画。
struct RecorderControlDeckView: View {
    @Bindable var store: AppStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var changingPause = false

    /// 缩小视觉圆盘，保留原有鼠标命中范围和键盘焦点环。
    static let buttonSize: CGFloat = 36
    static let discSize: CGFloat = 30
    static let cardHeight: CGFloat = 52

    private var isIdle: Bool {
        !store.isRecording && !store.isStartingRecording && !store.isSavingRecording
    }

    private var controlsBusy: Bool {
        store.isStartingRecording || store.isSavingRecording || changingPause
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchTheme.cardCornerRadius, style: .continuous)
        Group {
            if isIdle {
                primaryRecordButton
                    .contextMenu {
                        Button("打开设置") { store.selectedTab = .settings }
                    }
                    .accessibilityAction(named: "打开设置") { store.selectedTab = .settings }
            } else {
                HStack(spacing: NotchSpace.xs) {
                    statusInfoColumn
                    Spacer(minLength: NotchSpace.xxs)
                    if store.isRecording {
                        RecordingMeterBars(store: store, reduceMotion: reduceMotion)
                            .accessibilityHidden(true)
                        pauseResumeButton
                    }
                    primaryRecordButton
                }
                .padding(.horizontal, NotchSpace.sm)
            }
        }
        .frame(height: Self.cardHeight)
        .background {
            shape.fill(LinearGradient(
                colors: [NotchPalette.surface3, NotchPalette.surface2],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            if store.isRecording {
                shape.fill(LinearGradient(
                    colors: [statusDotColor.opacity(0.11), statusDotColor.opacity(0.02)],
                    startPoint: .leading, endPoint: .trailing
                ))
            }
        }
        .overlay {
            shape.strokeBorder(
                store.isRecording ? statusDotColor.opacity(contrast == .increased ? 0.75 : 0.35)
                    : NotchPalette.borderColor(for: contrast),
                lineWidth: contrast == .increased ? 1 : 0.75
            )
            .allowsHitTesting(false)
        }
    }

    private var statusInfoColumn: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 5, height: 5)
                    .accessibilityHidden(true)
                Text(statusTitle)
                    .font(store.isRecording ? NotchType.captionSemibold : NotchType.bodySemibold)
                    .foregroundStyle(statusTextColor)
                    .lineLimit(1)
            }
            if store.isRecording {
                Text(NotchFormatters.clockDuration(store.recordingElapsed))
                    .font(NotchType.headline)
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.textPrimary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - 录音控制
    private var pauseResumeButton: some View {
        Button {
            guard !controlsBusy else { return }
            changingPause = true
            Task {
                defer { changingPause = false }
                await store.toggleRecordingPause()
            }
        } label: {
            Image(systemName: store.isRecordingPaused ? "play.fill" : "pause.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(store.isRecordingPaused ? NotchPalette.warning : NotchPalette.textPrimary)
                .offset(x: store.isRecordingPaused ? 0.5 : 0)
                .contentTransition(.opacity)
                .animation(reduceMotion ? nil : NotchMotion.fast, value: store.isRecordingPaused)
        }
        .buttonStyle(
            RecorderDeckCircleButtonStyle(
                variant: store.isRecordingPaused ? .warning : .neutral,
                isEnabled: !controlsBusy,
                reduceMotion: reduceMotion
            )
        )
        .disabled(controlsBusy)
        .notchFocusRing(radius: Self.buttonSize / 2)
        .help(store.isRecordingPaused ? "继续录音" : "暂停录音")
        .accessibilityLabel(store.isRecordingPaused ? "继续录音" : "暂停录音")
    }

    private var primaryRecordButton: some View {
        let startTitle = isIdle ? "开始录音" : nil
        return Button {
            guard !controlsBusy else { return }
            if store.isRecording {
                Task { await store.stopRecording() }
            } else {
                Task { await store.startRecording() }
            }
        } label: {
            Group {
                if store.isStartingRecording || store.isSavingRecording {
                    NotchSymbol(
                        name: store.isSavingRecording ? "tray.and.arrow.down.fill" : "hourglass",
                        color: NotchPalette.textPrimary
                    )
                    .font(NotchType.bodySemibold)
                } else if store.isRecording {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 8, height: 8)
                } else {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 8, height: 8)
                }
            }
            .animation(reduceMotion ? nil : NotchMotion.fast, value: store.isRecording)
        }
        .buttonStyle(
            RecorderDeckCircleButtonStyle(
                variant: store.isStartingRecording || store.isSavingRecording ? .neutral : .record,
                isEnabled: !controlsBusy,
                reduceMotion: reduceMotion,
                title: startTitle
            )
        )
        .disabled(controlsBusy)
        .notchFocusRing(radius: isIdle ? NotchTheme.cardCornerRadius : Self.buttonSize / 2)
        .help(startTitle ?? primaryButtonTitle)
        .accessibilityLabel(startTitle ?? primaryButtonTitle)
    }

    // MARK: - 录音状态
    private var primaryButtonTitle: String {
        if store.isStartingRecording || store.isSavingRecording { return statusTitle }
        return "停止并保存录音"
    }

    private var statusDotColor: Color {
        if store.isStartingRecording || store.isSavingRecording { return NotchPalette.accent }
        if store.isRecording {
            return store.isRecordingPaused ? NotchPalette.warning : NotchPalette.recording
        }
        return NotchPalette.textTertiary
    }

    private var statusTextColor: Color {
        if store.isStartingRecording || store.isSavingRecording { return NotchPalette.accent }
        if store.isRecording {
            return store.isRecordingPaused ? NotchPalette.warning : NotchPalette.textPrimary
        }
        return NotchPalette.textPrimary
    }

    private var statusTitle: String {
        if store.isStartingRecording { return "正在启动" }
        if store.isSavingRecording { return "正在保存" }
        if store.isRecording {
            return store.isRecordingPaused ? "已暂停" : "录音中"
        }
        return "准备就绪"
    }
}

private struct RecorderDeckCircleButtonStyle: ButtonStyle {
    enum Variant {
        case record
        case neutral
        case warning
    }

    let variant: Variant
    let isEnabled: Bool
    let reduceMotion: Bool
    var title: String? = nil
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var isHovered = false

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        let active = isEnabled
        let pressed = configuration.isPressed && active
        let scale: CGFloat = (reduceMotion || !active) ? 1.0 : (pressed ? 0.94 : (isHovered ? 1.03 : 1.0))

        let disc = RecorderControlDeckView.discSize
        let target = RecorderControlDeckView.buttonSize
        let control = configuration.label
            .frame(width: disc, height: disc)
            .background {
                let hovered = isHovered && active
                let fill = fillColor(hovered: hovered, pressed: pressed)
                Circle().fill(NotchPalette.inset.opacity(0.60))
                Circle()
                    .fill(fill)
                    .overlay {
                        Circle().fill(LinearGradient(
                            colors: [Color.white.opacity(hovered ? 0.20 : 0.12), .clear, Color.black.opacity(0.10)],
                            startPoint: .top, endPoint: .bottom
                        ))
                    }
                    .padding(variant == .record ? 3 : 0)
                Circle().strokeBorder(
                    borderColor(hovered: hovered), lineWidth: contrast == .increased ? 1.5 : 1
                )
            }
            .scaleEffect(scale)
            .frame(width: target, height: target)
            .contentShape(Circle())
            .opacity(active ? 1.0 : 0.62)
            .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: pressed)
            .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isHovered)
        if let title {
            HStack {
                Text(title)
                    .font(NotchType.bodySemibold)
                    .foregroundStyle(isHovered ? NotchPalette.actionText : NotchPalette.textPrimary)
                Spacer(minLength: NotchSpace.xs)
                control
            }
            .padding(.horizontal, NotchSpace.sm)
            .frame(height: RecorderControlDeckView.cardHeight)
            .contentShape(RoundedRectangle(cornerRadius: NotchTheme.cardCornerRadius, style: .continuous))
            .onHover { isHovered = $0 }
        } else {
            control.onHover { isHovered = $0 }
        }
    }

    private func fillColor(hovered: Bool, pressed: Bool) -> Color {
        switch variant {
        case .record:
            if pressed { return NotchPalette.recording.opacity(0.80) }
            return NotchPalette.recording.opacity(hovered ? 1.0 : 0.92)
        case .neutral:
            if pressed { return NotchPalette.surface3 }
            return hovered ? NotchPalette.surface3.opacity(0.85) : NotchPalette.surface2
        case .warning:
            if pressed { return NotchPalette.warning.opacity(0.26) }
            return NotchPalette.warning.opacity(hovered ? 0.22 : 0.16)
        }
    }

    private func borderColor(hovered: Bool) -> Color {
        switch variant {
        case .record:
            return NotchPalette.recording.opacity(hovered || contrast == .increased ? 1 : 0.70)
        case .neutral:
            return NotchPalette.borderColor(for: contrast, strong: hovered)
        case .warning:
            return NotchPalette.warning.opacity(0.38)
        }
    }
}

/// 仅在电平视图读取高频数据，避免刷新整个录音控制台。
private struct RecordingMeterBars: View {
    let store: AppStore
    let reduceMotion: Bool

    private let weights: [Double] = [0.32, 0.72, 1, 0.60, 0.88, 0.50, 0.35]

    var body: some View {
        let isPaused = store.isRecordingPaused
        let raw = isPaused ? 0 : Double(max(store.mixedLevel, max(store.micLevel, store.systemLevel)))
        let level = raw.isFinite ? min(1, max(0, raw * 1.5)) : 0
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(weights.indices, id: \.self) { index in
                let amplitude = weights[index] * level
                Capsule(style: .circular)
                    .fill(isPaused ? NotchPalette.warning : NotchPalette.recording)
                    .opacity(0.55 + amplitude * 0.45)
                    .frame(width: 2, height: 3 + CGFloat(amplitude) * 13)
            }
        }
        .frame(height: 16)
        .animation(reduceMotion ? nil : .linear(duration: 0.06), value: level)
    }
}
