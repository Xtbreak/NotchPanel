import NotchPanelCore
import SwiftUI

/// 录音控制卡片：
/// - 左信息、中精雕实时音柱、右等大双圆钮（32×32 圆形，暂停与停止严格同形同大）
/// - 干净墨岩底配合细微呼吸描边，彻底去除模糊色雾；闲置态零后台动画占用
struct RecorderControlDeckView: View {
    @Bindable var store: AppStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var breathPhase = false
    @ViewState private var smoothedLevel: Double = 0

    private static let buttonSize: CGFloat = 32

    private var activeLevel: Double {
        guard store.isRecording && !store.isRecordingPaused else { return 0 }
        let raw = Double(max(store.mixedLevel, max(store.micLevel, store.systemLevel)))
        return min(1.0, max(0.08, raw * 1.5))
    }

    private var isActivelyRecording: Bool {
        store.isRecording && !store.isRecordingPaused
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.m, style: .continuous)
        HStack(spacing: NotchSpace.xs) {
            // 1. 左侧：状态与计时/条数双行层级
            statusInfoColumn

            Spacer(minLength: NotchSpace.xxs)

            // 2. 中部（仅录音中）：干净锐利的实时细竖条音柱，零模糊脏底
            if store.isRecording {
                RecordingMeterBars(
                    level: smoothedLevel,
                    isPaused: store.isRecordingPaused,
                    reduceMotion: reduceMotion
                )
                .transition(.opacity)
            }

            // 3. 右侧：严格等大（32×32 圆形）的暂停与录音/停止按钮组
            HStack(spacing: NotchSpace.xs) {
                if store.isRecording {
                    pauseResumeButton
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .asymmetric(
                                    insertion: .scale(scale: 0.85).combined(with: .opacity),
                                    removal: .scale(scale: 0.85).combined(with: .opacity)
                                )
                        )
                }

                primaryRecordButton
            }
        }
        .padding(.horizontal, NotchSpace.sm)
        .frame(height: 58)
        .background { deckBackground.clipShape(shape) }
        .overlay(
            shape.strokeBorder(
                deckBorderColor,
                lineWidth: isActivelyRecording ? 1.0 : (contrast == .increased ? 1.0 : 0.75)
            )
        )
        .animation(NotchMotion.resolve(NotchMotion.base, reduceMotion: reduceMotion), value: store.isRecording)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: store.isRecordingPaused)
        .onChange(of: store.mixedLevel) { _, _ in updateSmoothedLevel() }
        .onChange(of: store.micLevel) { _, _ in updateSmoothedLevel() }
        .onChange(of: store.systemLevel) { _, _ in updateSmoothedLevel() }
        .onChange(of: isActivelyRecording) { _, active in
            syncBreathAnimation(active)
            if !active { smoothedLevel = 0 }
        }
        .onAppear {
            syncBreathAnimation(isActivelyRecording)
            smoothedLevel = activeLevel
        }
    }

    // MARK: - 左侧状态区
    private var statusInfoColumn: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if store.isRecording || store.isSavingRecording {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 6, height: 6)
                        .opacity(isActivelyRecording && breathPhase ? 0.42 : 1.0)
                }

                Text(statusTitle)
                    .font(NotchType.calloutSemibold)
                    .foregroundStyle(statusTextColor)
                    .lineLimit(1)

                if !store.isRecording && !store.isSavingRecording {
                    Button {
                        store.selectedTab = .settings
                    } label: {
                        Text(store.recordingSourceMode.displayName)
                            .font(NotchType.caption)
                            .foregroundStyle(NotchPalette.textTertiary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(
                                NotchPalette.hoverOverlay,
                                in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("在设置中切换录音音源")
                }
            }

            if store.isRecording {
                Text(NotchFormatters.clockDuration(store.recordingElapsed))
                    .font(NotchType.calloutMono)
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.textPrimary)
            } else {
                Text("\(store.recordings.count) 条历史录音")
                    .font(NotchType.caption)
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.textTertiary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if !store.isRecording && !store.isSavingRecording {
                Task { await store.startRecording() }
            }
        }
    }

    // MARK: - 右侧等大圆形按钮组（32×32）
    private var pauseResumeButton: some View {
        Button {
            Task { await store.toggleRecordingPause() }
        } label: {
            Image(systemName: store.isRecordingPaused ? "play.fill" : "pause.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(store.isRecordingPaused ? NotchPalette.warning : NotchPalette.textPrimary)
                .offset(x: store.isRecordingPaused ? 0.5 : 0)
        }
        .buttonStyle(
            RecorderDeckCircleButtonStyle(
                size: Self.buttonSize,
                variant: store.isRecordingPaused ? .warning : .neutral,
                isEnabled: !store.isSavingRecording,
                reduceMotion: reduceMotion
            )
        )
        .disabled(store.isSavingRecording)
        .help(store.isRecordingPaused ? "继续录音" : "暂停录音")
    }

    private var primaryRecordButton: some View {
        Button {
            if store.isRecording {
                Task { await store.stopRecording() }
            } else {
                Task { await store.startRecording() }
            }
        } label: {
            Group {
                if store.isRecording {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 10, height: 10)
                } else {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 9.5, height: 9.5)
                }
            }
            .animation(NotchMotion.resolve(NotchMotion.base, reduceMotion: reduceMotion), value: store.isRecording)
        }
        .buttonStyle(
            RecorderDeckCircleButtonStyle(
                size: Self.buttonSize,
                variant: .record,
                isEnabled: !store.isSavingRecording,
                reduceMotion: reduceMotion
            )
        )
        .disabled(store.isSavingRecording)
        .help(store.isRecording ? "停止并保存录音" : "开始录音")
    }

    // MARK: - 背景与边框（干净纯色层次，无模糊雾团）
    private var deckBackground: some View {
        ZStack {
            NotchPalette.surface1
            if store.isRecording {
                (store.isRecordingPaused ? NotchPalette.warning : NotchPalette.recording)
                    .opacity(0.05)
            }
        }
    }

    private var deckBorderColor: Color {
        if isActivelyRecording {
            return NotchPalette.recording.opacity(breathPhase ? 0.24 : 0.50)
        }
        if store.isRecording && store.isRecordingPaused {
            return NotchPalette.warning.opacity(0.38)
        }
        return NotchPalette.borderColor(for: contrast)
    }

    private func syncBreathAnimation(_ active: Bool) {
        if active && !reduceMotion {
            breathPhase = false
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                breathPhase = true
            }
        } else {
            withAnimation(NotchMotion.fast) {
                breathPhase = false
            }
        }
    }

    private func updateSmoothedLevel() {
        let target = activeLevel
        let factor = target > smoothedLevel ? 0.36 : 0.14
        smoothedLevel += (target - smoothedLevel) * factor
    }

    private var statusDotColor: Color {
        if store.isSavingRecording { return NotchPalette.accent }
        if store.isRecording {
            return store.isRecordingPaused ? NotchPalette.warning : NotchPalette.recording
        }
        return NotchPalette.textTertiary
    }

    private var statusTextColor: Color {
        if store.isSavingRecording { return NotchPalette.accent }
        if store.isRecording {
            return store.isRecordingPaused ? NotchPalette.warning : NotchPalette.textPrimary
        }
        return NotchPalette.textPrimary
    }

    private var statusTitle: String {
        if store.isSavingRecording { return "保存中" }
        if store.isRecording {
            return store.isRecordingPaused ? "已暂停" : "录音中"
        }
        return "准备就绪"
    }
}

/// 录音卡片等大圆形按钮样式（主录音红圆 / 中性暂停圆 / 暂停恢复琥珀圆），统一 32×32 圆形几何。
private struct RecorderDeckCircleButtonStyle: ButtonStyle {
    enum Variant {
        case record
        case neutral
        case warning
    }

    let size: CGFloat
    let variant: Variant
    let isEnabled: Bool
    let reduceMotion: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let active = isEnabled
        let pressed = configuration.isPressed && active
        let scale: CGFloat = (reduceMotion || !active) ? 1.0 : (pressed ? 0.94 : (isHovered ? 1.03 : 1.0))

        configuration.label
            .frame(width: size, height: size)
            .background(fillColor(hovered: isHovered && active, pressed: pressed), in: Circle())
            .overlay(
                Circle().strokeBorder(borderColor(hovered: isHovered && active), lineWidth: 0.75)
            )
            .contentShape(Circle())
            .scaleEffect(scale)
            .opacity(active ? 1.0 : 0.40)
            .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: pressed)
            .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isHovered)
            .onHover { isHovered = $0 }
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
            return Color.white.opacity(hovered ? 0.24 : 0.14)
        case .neutral:
            return NotchPalette.borderColor(for: contrast, strong: hovered)
        case .warning:
            return NotchPalette.warning.opacity(0.38)
        }
    }
}

/// 精雕实时电平细柱（7 根 2pt 胶囊条），零模糊脏雾，仅在录音中驱动。
private struct RecordingMeterBars: View {
    let level: Double
    let isPaused: Bool
    let reduceMotion: Bool

    private static let weights: [Double] = [0.42, 0.72, 1.0, 0.84, 0.96, 0.64, 0.38]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: isPaused || reduceMotion)) { timeline in
            let t = reduceMotion ? 0.0 : timeline.date.timeIntervalSinceReferenceDate * 5.2
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<Self.weights.count, id: \.self) { idx in
                    let wave = isPaused
                        ? 0.0
                        : (0.65 + 0.35 * sin(t + Double(idx) * 0.95))
                    let baseFloor = 0.20 * Self.weights[idx]
                    let normalized = isPaused ? 0.0 : min(1.0, max(baseFloor, level * Self.weights[idx] * wave))
                    let barHeight: CGFloat = isPaused ? 3.5 : (4 + CGFloat(normalized) * 18)
                    Capsule(style: .continuous)
                        .fill(
                            isPaused
                                ? NotchPalette.warning.opacity(0.45)
                                : NotchPalette.recording.opacity(0.45 + normalized * 0.45)
                        )
                        .frame(width: 2, height: barHeight)
                }
            }
            .frame(height: 22)
        }
    }
}
