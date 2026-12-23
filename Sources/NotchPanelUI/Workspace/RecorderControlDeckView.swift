import NotchPanelCore
import SwiftUI

/// 紧凑单行录音控制条 + 实时流光声波丝带：
/// - 高度收敛为 46pt，按钮缩放至 26pt 与右侧播放控件统一比例，释放更多录音列表空间
/// - 待机显示精巧主录音键、状态与条数；开录后红圆点平滑形变为红方块，右侧滑出暂停/继续键并展现 5 层流光声波
/// - 闲置态完全卸载 TimelineView，保持 0% CPU 占用
struct RecorderControlDeckView: View {
    @Bindable var store: AppStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var dotPulsing = false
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
        ZStack {
            deckBackground

            if store.isRecording {
                RecordingStrandsBackdrop(
                    level: smoothedLevel,
                    isPaused: store.isRecordingPaused,
                    reduceMotion: reduceMotion
                )
                .opacity(store.isRecordingPaused ? 0.30 : 0.96)
                .saturation(store.isRecordingPaused ? 0.55 : 1.18)
                .transition(.opacity.animation(.easeInOut(duration: 0.30)))
                .allowsHitTesting(false)
            }

            controlBarContent
                .padding(.horizontal, 10)
        }
        .frame(height: 46)
        .clipShape(RoundedRectangle(cornerRadius: NotchTheme.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: NotchTheme.cardCornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(store.isRecording ? 0.14 : 0.08), location: 0),
                            .init(color: Color.white.opacity(0.03), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.7
                )
        )
        .shadow(color: Color.black.opacity(0.22), radius: 6, x: 0, y: 2)
        .animation(.easeInOut(duration: 0.24), value: store.isRecording)
        .animation(.easeInOut(duration: 0.20), value: store.isRecordingPaused)
        .onChange(of: store.mixedLevel) { _, _ in updateSmoothedLevel() }
        .onChange(of: store.micLevel) { _, _ in updateSmoothedLevel() }
        .onChange(of: store.systemLevel) { _, _ in updateSmoothedLevel() }
        .onChange(of: isActivelyRecording) { _, active in
            syncDotPulse(active)
            if !active { smoothedLevel = 0 }
        }
        .onAppear {
            syncDotPulse(isActivelyRecording)
        }
    }

    private var deckBackground: some View {
        ZStack {
            LinearGradient(
                colors: store.isRecording
                    ? [Color(red: 0.098, green: 0.102, blue: 0.125), Color(red: 0.055, green: 0.058, blue: 0.072)]
                    : [NotchTheme.surfaceGraphite.opacity(0.90), Color(red: 0.078, green: 0.083, blue: 0.094)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if store.isRecording {
                RadialGradient(
                    colors: [
                        Color(red: 0.365, green: 0.439, blue: 1.0)
                            .opacity(store.isRecordingPaused ? 0.05 : (0.11 + smoothedLevel * 0.24)),
                        Color.clear,
                    ],
                    center: UnitPoint(x: 0.58, y: 0.50),
                    startRadius: 4,
                    endRadius: 130
                )
                .allowsHitTesting(false)
            }
        }
    }

    private var controlBarContent: some View {
        HStack(spacing: 7) {
            // 1. 主圆键（26pt，与右侧播放键等大）：待机为红圆点，开录后平滑形变为圆角红方块
            Button {
                if store.isRecording {
                    Task { await store.stopRecording() }
                } else {
                    Task { await store.startRecording() }
                }
            } label: {
                ZStack {
                    if isActivelyRecording && !reduceMotion {
                        Circle()
                            .stroke(
                                NotchTheme.recordingCrimson.opacity(dotPulsing ? 0.05 : 0.42),
                                lineWidth: 1.1
                            )
                            .frame(width: dotPulsing ? 22 : 13, height: dotPulsing ? 22 : 13)
                    }

                    RoundedRectangle(
                        cornerRadius: store.isRecording ? 2 : 4.25,
                        style: .continuous
                    )
                    .fill(NotchTheme.recordingCrimson)
                    .frame(
                        width: store.isRecording ? 8 : 8.5,
                        height: store.isRecording ? 8 : 8.5
                    )
                    .scaleEffect(isActivelyRecording ? (0.96 + smoothedLevel * 0.14) : 1.0)
                    .shadow(
                        color: store.isRecording
                            ? NotchTheme.recordingCrimson.opacity(
                                store.isRecordingPaused ? 0.30 : (0.56 + smoothedLevel * 0.30)
                            )
                            : .clear,
                        radius: store.isRecording ? (5 + smoothedLevel * 7) : 0
                    )
                    .animation(
                        reduceMotion ? .easeInOut(duration: 0.16) : .spring(response: 0.26, dampingFraction: 0.74),
                        value: store.isRecording
                    )
                }
            }
            .buttonStyle(
                RecorderGlassCircleButtonStyle(
                    size: NotchTheme.controlHeight,
                    isEnabled: !store.isSavingRecording,
                    accentRing: store.isRecording
                )
            )
            .disabled(store.isSavingRecording)
            .help(store.isRecording ? "停止并保存" : "开始录音")

            // 2. 暂停 / 继续键（24pt）：开录后从主圆键右侧平滑滑出
            if store.isRecording {
                Button {
                    Task { await store.toggleRecordingPause() }
                } label: {
                    Image(systemName: store.isRecordingPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(
                            store.isRecordingPaused
                                ? NotchTheme.warningAmber
                                : NotchTheme.textPrimary.opacity(0.92)
                        )
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(
                    RecorderGlassCircleButtonStyle(
                        size: 24,
                        isEnabled: !store.isSavingRecording
                    )
                )
                .disabled(store.isSavingRecording)
                .help(store.isRecordingPaused ? "继续录音" : "暂停录音")
                .transition(
                    reduceMotion
                        ? .opacity
                        : .asymmetric(
                            insertion: .offset(x: -10).combined(with: .opacity).combined(with: .scale(scale: 0.82)),
                            removal: .offset(x: -8).combined(with: .opacity).combined(with: .scale(scale: 0.86))
                        )
                )
            }

            HStack(spacing: 5) {
                if store.isRecording || store.isSavingRecording {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 5.5, height: 5.5)
                        .scaleEffect(isActivelyRecording && dotPulsing ? 0.68 : 1.0)
                        .opacity(isActivelyRecording && dotPulsing ? 0.50 : 1.0)
                }

                Text(statusTitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(statusTextColor)
                    .lineLimit(1)
            }
            .padding(.leading, 1)
            .contentShape(Rectangle())
            .onTapGesture {
                if !store.isRecording && !store.isSavingRecording {
                    Task { await store.startRecording() }
                }
            }

            Spacer(minLength: 4)

            if store.isRecording {
                Text(NotchFormatters.clockDuration(store.recordingElapsed))
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(NotchTheme.textPrimary)
            } else {
                Text("\(store.recordings.count) 条")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(NotchTheme.textTertiary)
            }
        }
        .animation(
            reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.28, dampingFraction: 0.78),
            value: store.isRecording
        )
    }

    private func syncDotPulse(_ active: Bool) {
        if active && !reduceMotion {
            dotPulsing = false
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                dotPulsing = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.2)) {
                dotPulsing = false
            }
        }
    }

    private func updateSmoothedLevel() {
        let target = activeLevel
        let factor = target > smoothedLevel ? 0.36 : 0.14
        smoothedLevel += (target - smoothedLevel) * factor
    }

    private var statusDotColor: Color {
        if store.isSavingRecording { return NotchTheme.quotaNormal }
        if store.isRecording {
            return store.isRecordingPaused ? NotchTheme.warningAmber : NotchTheme.recordingCrimson
        }
        return NotchTheme.textTertiary.opacity(0.6)
    }

    private var statusTextColor: Color {
        if store.isSavingRecording { return NotchTheme.quotaNormal }
        if store.isRecording {
            return store.isRecordingPaused ? NotchTheme.warningAmber : NotchTheme.textPrimary
        }
        return NotchTheme.textSecondary
    }

    private var statusTitle: String {
        if store.isSavingRecording { return "保存中" }
        if store.isRecording {
            return store.isRecordingPaused ? "已暂停" : "录音中"
        }
        return "开始录音"
    }
}

/// 仿 TO-DO Panel 玻璃圆钮：顶部高光渐变 + 0.88 阻尼按压回弹 + 禁用态平滑弱化。
private struct RecorderGlassCircleButtonStyle: ButtonStyle {
    let size: CGFloat
    let isEnabled: Bool
    var accentRing: Bool = false
    @ViewState private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: size, height: size)
            .background(
                LinearGradient(
                    colors: [
                        Color.white.opacity(isHovered && isEnabled ? 0.14 : 0.095),
                        Color.white.opacity(isHovered && isEnabled ? 0.065 : 0.040),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: Circle()
            )
            .overlay(
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: accentRing
                                ? [NotchTheme.recordingCrimson.opacity(0.34), Color.white.opacity(0.06)]
                                : [Color.white.opacity(0.16), Color.white.opacity(0.05)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
            )
            .shadow(color: Color.black.opacity(0.28), radius: 7, x: 0, y: 3)
            .scaleEffect(configuration.isPressed && isEnabled ? 0.88 : 1.0)
            .opacity(isEnabled ? 1.0 : 0.30)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

/// 纯原生 SwiftUI Canvas 实时流光声波丝带（5 层叠加渐变波 + 中心光芯），仅在录音期间运行。
private struct RecordingStrandsBackdrop: View {
    let level: Double
    let isPaused: Bool
    let reduceMotion: Bool

    private static let palettes: [(r: Double, g: Double, b: Double, baseA: Double, boostA: Double)] = [
        (82 / 255, 224 / 255, 255 / 255, 0.20, 0.42),
        (111 / 255, 128 / 255, 255 / 255, 0.22, 0.48),
        (209 / 255, 96 / 255, 255 / 255, 0.19, 0.44),
        (255 / 255, 102 / 255, 184 / 255, 0.17, 0.38),
        (255 / 255, 210 / 255, 91 / 255, 0.14, 0.32),
    ]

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

        for (layerIdx, p) in Self.palettes.enumerated() {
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
        let thickness = 1.8 + level * 1.6
        let rect = CGRect(x: w * 0.08, y: centerY - thickness / 2, width: w * 0.84, height: thickness)

        let gradient = Gradient(stops: [
            .init(color: Color(red: 66 / 255, green: 191 / 255, blue: 1, opacity: 0), location: 0.0),
            .init(color: Color(red: 172 / 255, green: 238 / 255, blue: 1, opacity: 0.28 + level * 0.52), location: 0.34),
            .init(color: Color(red: 1, green: 209 / 255, blue: 1, opacity: 0.36 + level * 0.54), location: 0.58),
            .init(color: Color(red: 1, green: 213 / 255, blue: 117 / 255, opacity: 0.24 + level * 0.46), location: 0.78),
            .init(color: Color(red: 1, green: 130 / 255, blue: 196 / 255, opacity: 0), location: 1.0),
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
