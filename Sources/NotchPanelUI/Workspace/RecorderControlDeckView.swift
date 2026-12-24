import NotchPanelCore
import SwiftUI

/// 紧凑录音控制台 + 实时流光声波丝带：
/// - 全部视觉收敛至墨岩 Token，零硬编码 RGB
/// - 36pt 主录音圆键为唯一视觉焦点，状态旁内嵌可点击音源徽标，录音中呈 2s 呼吸红描边与实时声波
/// - 闲置态完全卸载 TimelineView，保持 0% CPU 占用
struct RecorderControlDeckView: View {
    @Bindable var store: AppStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var breathPhase = false
    @ViewState private var smoothedLevel: Double = 0

    private var activeLevel: Double {
        guard store.isRecording && !store.isRecordingPaused else { return 0 }
        let raw = Double(max(store.mixedLevel, max(store.micLevel, store.systemLevel)))
        return min(1.0, max(0.08, raw * 1.45))
    }

    private var isActivelyRecording: Bool {
        store.isRecording && !store.isRecordingPaused
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.m, style: .continuous)
        ZStack {
            deckBackground

            if store.isRecording {
                RecordingStrandsBackdrop(
                    level: smoothedLevel,
                    isPaused: store.isRecordingPaused,
                    reduceMotion: reduceMotion
                )
                .opacity(store.isRecordingPaused ? 0.25 : 0.85)
                .saturation(store.isRecordingPaused ? 0.50 : 1.08)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.0), location: 0.0),
                            .init(color: Color.white.opacity(0.0), location: 0.52),
                            .init(color: Color.white.opacity(0.88), location: 0.78),
                            .init(color: Color.white.opacity(0.95), location: 1.0),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .transition(.opacity.animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion)))
                .allowsHitTesting(false)
            }

            controlBarContent
                .padding(.horizontal, NotchSpace.sm)
        }
        .frame(height: 60)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(deckBorderColor, lineWidth: isActivelyRecording ? 1.0 : (contrast == .increased ? 1.0 : 0.75))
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
        .onAppear { syncBreathAnimation(isActivelyRecording) }
    }

    private var deckBorderColor: Color {
        if isActivelyRecording {
            return NotchPalette.recording.opacity(breathPhase ? 0.25 : 0.58)
        }
        if store.isRecording && store.isRecordingPaused {
            return NotchPalette.warning.opacity(0.40)
        }
        return NotchPalette.borderColor(for: contrast)
    }

    private var deckBackground: some View {
        ZStack {
            store.isRecording ? NotchPalette.inset : NotchPalette.surface1

            if store.isRecording {
                RadialGradient(
                    colors: [
                        NotchPalette.accent.opacity(store.isRecordingPaused ? 0.05 : (0.10 + smoothedLevel * 0.20)),
                        Color.clear,
                    ],
                    center: UnitPoint(x: 0.62, y: 0.50),
                    startRadius: 4,
                    endRadius: 120
                )
                .allowsHitTesting(false)
            }
        }
    }

    private var controlBarContent: some View {
        HStack(spacing: 10) {
            // 1. 36pt 主录音键：未录红底白芯，开录形变圆角停止方块
            Button {
                if store.isRecording {
                    Task { await store.stopRecording() }
                } else {
                    Task { await store.startRecording() }
                }
            } label: {
                ZStack {
                    if store.isRecording {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.white)
                            .frame(width: 11, height: 11)
                    } else {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 10, height: 10)
                    }
                }
                .animation(NotchMotion.resolve(NotchMotion.base, reduceMotion: reduceMotion), value: store.isRecording)
            }
            .buttonStyle(
                RecordPrimaryCircleButtonStyle(
                    size: 36,
                    isRecording: store.isRecording,
                    isEnabled: !store.isSavingRecording,
                    reduceMotion: reduceMotion
                )
            )
            .disabled(store.isSavingRecording)
            .help(store.isRecording ? "停止并保存录音" : "开始录音")

            // 2. 暂停 / 继续键（28pt，带半透明底板与描边，避免与声波叠合不清）
            if store.isRecording {
                let pauseShape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                NotchIconButton(
                    systemName: store.isRecordingPaused ? "play.fill" : "pause.fill",
                    tint: store.isRecordingPaused ? NotchPalette.warning : NotchPalette.textPrimary,
                    size: NotchTheme.controlHeight,
                    helpText: store.isRecordingPaused ? "继续录音" : "暂停录音"
                ) {
                    Task { await store.toggleRecordingPause() }
                }
                .background(NotchPalette.surface2.opacity(0.88), in: pauseShape)
                .overlay(pauseShape.strokeBorder(NotchPalette.borderStrong, lineWidth: 0.75))
                .disabled(store.isSavingRecording)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .asymmetric(
                            insertion: .offset(x: -8).combined(with: .opacity).combined(with: .scale(scale: 0.88)),
                            removal: .offset(x: -6).combined(with: .opacity)
                        )
                )
            }

            // 3. 状态与计时/条数双行层级
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if store.isRecording || store.isSavingRecording {
                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 6, height: 6)
                            .opacity(isActivelyRecording && breathPhase ? 0.45 : 1.0)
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
                                .background(NotchPalette.hoverOverlay, in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous))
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

            Spacer(minLength: 2)
        }
        .animation(NotchMotion.resolve(NotchMotion.base, reduceMotion: reduceMotion), value: store.isRecording)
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

private struct RecordPrimaryCircleButtonStyle: ButtonStyle {
    let size: CGFloat
    let isRecording: Bool
    let isEnabled: Bool
    let reduceMotion: Bool
    @ViewState private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let scale: CGFloat = {
            if reduceMotion || !isEnabled { return 1.0 }
            if configuration.isPressed { return 0.94 }
            if isHovered { return 1.04 }
            return 1.0
        }()
        configuration.label
            .frame(width: size, height: size)
            .background(
                NotchPalette.recording.opacity(isHovered && isEnabled ? 1.0 : 0.92),
                in: Circle()
            )
            .overlay(
                Circle()
                    .strokeBorder(
                        isRecording ? Color.white.opacity(0.24) : NotchPalette.recording.opacity(0.35),
                        lineWidth: 1.0
                    )
            )
            .scaleEffect(scale)
            .opacity(isEnabled ? 1.0 : 0.40)
            .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: configuration.isPressed)
            .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

/// 纯原生 SwiftUI Canvas 实时流光声波丝带，仅在录音期间运行。
private struct RecordingStrandsBackdrop: View {
    let level: Double
    let isPaused: Bool
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: isPaused || reduceMotion)) { timeline in
            let phase = reduceMotion ? 0.8 : timeline.date.timeIntervalSinceReferenceDate * 1.15
            ZStack {
                Canvas { context, size in
                    drawStrands(in: &context, size: size, phase: phase)
                }
                .blur(radius: 4.5 + level * 4)

                Canvas { context, size in
                    drawCoreRibbon(in: &context, size: size)
                }
                .blur(radius: 1.4)
            }
        }
    }

    private func drawStrands(in context: inout GraphicsContext, size: CGSize, phase: Double) {
        let w = size.width
        let h = size.height
        let centerY = h * 0.50
        let startX = w * 0.04
        let endX = w * 0.96
        let span = max(1, endX - startX)
        let steps = 36

        context.blendMode = .plusLighter

        for (layerIdx, p) in NotchPalette.waveformPalette.enumerated() {
            let layer = Double(layerIdx)
            let heightScale = h * (0.11 + layer * 0.018 + level * (0.28 + layer * 0.02))
            let drift = sin(phase + layer * 0.92) * h * 0.035
            let alpha = (p.baseA + level * p.boostA) * (0.58 - layer * 0.055)
            let midColor = Color(red: p.r, green: p.g, blue: p.b, opacity: alpha)
            let clearColor = Color(red: p.r, green: p.g, blue: p.b, opacity: 0)

            var path = Path()
            path.move(to: CGPoint(x: startX, y: centerY))
            for i in 0...steps {
                let progress = Double(i) / Double(steps)
                let x = startX + span * progress
                let envelope = pow(sin(.pi * progress), 1.45 + layer * 0.08)
                let ripple = sin(progress * .pi * (2.2 + layer * 0.18) + phase + layer) * heightScale * 0.16
                path.addLine(to: CGPoint(x: x, y: centerY - envelope * heightScale - ripple + drift))
            }
            for i in stride(from: steps, through: 0, by: -1) {
                let progress = Double(i) / Double(steps)
                let x = startX + span * progress
                let envelope = pow(sin(.pi * progress), 1.45 + layer * 0.08)
                let ripple = cos(progress * .pi * (2.0 + layer * 0.14) - phase - layer) * heightScale * 0.14
                path.addLine(to: CGPoint(x: x, y: centerY + envelope * heightScale + ripple + drift))
            }
            path.closeSubpath()

            let gradient = Gradient(stops: [
                .init(color: clearColor, location: 0.0),
                .init(color: midColor, location: 0.36 + layer * 0.025),
                .init(color: midColor, location: 0.72 - layer * 0.02),
                .init(color: clearColor, location: 1.0),
            ])
            context.fill(
                path,
                with: .linearGradient(
                    gradient,
                    startPoint: CGPoint(x: w * 0.08, y: centerY),
                    endPoint: CGPoint(x: w * 0.92, y: centerY)
                )
            )
        }
    }

    private func drawCoreRibbon(in context: inout GraphicsContext, size: CGSize) {
        let w = size.width
        let h = size.height
        let centerY = h * 0.50
        let thickness = 1.6 + level * 1.4
        let rect = CGRect(x: w * 0.08, y: centerY - thickness / 2, width: w * 0.84, height: thickness)

        let gradient = Gradient(stops: [
            .init(color: NotchPalette.accent.opacity(0), location: 0.0),
            .init(color: NotchPalette.accent.opacity(0.28 + level * 0.46), location: 0.34),
            .init(color: NotchPalette.claudeLavender.opacity(0.32 + level * 0.48), location: 0.58),
            .init(color: NotchPalette.warning.opacity(0.22 + level * 0.40), location: 0.78),
            .init(color: NotchPalette.danger.opacity(0), location: 1.0),
        ])
        context.blendMode = .plusLighter
        context.fill(
            Path(roundedRect: rect, cornerRadius: thickness / 2),
            with: .linearGradient(
                gradient,
                startPoint: CGPoint(x: w * 0.16, y: centerY),
                endPoint: CGPoint(x: w * 0.84, y: centerY)
            )
        )
    }
}
