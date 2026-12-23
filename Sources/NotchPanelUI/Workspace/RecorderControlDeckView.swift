import NotchPanelCore
import SwiftUI

/// 参考 TO-DO Panel 录音卡片的纯原生双键控制舱与实时声波丝带动画：
/// - 待机仅展示主录音圆键；开录后红圆点平滑形变为红方块（停止并保存），右侧滑出暂停/继续键，切换零位移
/// - 录音期间由纯 SwiftUI Canvas 绘制五层流光声波丝带，闲置态完全卸载 TimelineView 保持 0% CPU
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
                .transition(.opacity.animation(.easeInOut(duration: 0.32)))
                .allowsHitTesting(false)
            }

            VStack(alignment: .leading, spacing: 0) {
                headerRow
                Spacer(minLength: 8)
                controlsRow
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
        }
        .frame(height: 102)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(store.isRecording ? 0.13 : 0.08), location: 0),
                            .init(color: Color.white.opacity(0.03), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
        )
        .shadow(color: Color.black.opacity(0.28), radius: 8, x: 0, y: 4)
        .animation(.easeInOut(duration: 0.28), value: store.isRecording)
        .animation(.easeInOut(duration: 0.22), value: store.isRecordingPaused)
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
                    : [NotchTheme.surfaceGraphite.opacity(0.92), Color(red: 0.075, green: 0.080, blue: 0.090)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if store.isRecording {
                RadialGradient(
                    colors: [
                        Color(red: 0.365, green: 0.439, blue: 1.0)
                            .opacity(store.isRecordingPaused ? 0.05 : (0.10 + smoothedLevel * 0.22)),
                        Color.clear,
                    ],
                    center: UnitPoint(x: 0.60, y: 0.94),
                    startRadius: 4,
                    endRadius: 150
                )
                .allowsHitTesting(false)
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 7, height: 7)
                .scaleEffect(isActivelyRecording && dotPulsing ? 0.65 : 1.0)
                .opacity(isActivelyRecording && dotPulsing ? 0.52 : 1.0)
                .shadow(
                    color: isActivelyRecording ? NotchTheme.recordingCrimson.opacity(0.65) : .clear,
                    radius: 5
                )

            Text(statusTitle)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(statusTextColor)

            Spacer()

            Text(NotchFormatters.clockDuration(store.isRecording ? store.recordingElapsed : 0))
                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(store.isRecording ? NotchTheme.textPrimary : NotchTheme.textTertiary)
        }
    }

    private var controlsRow: some View {
        HStack(spacing: 10) {
            // 1. 主圆键：待机为红圆点（开始录音），开录后平滑形变为圆角红方块（停止并保存）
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
                                NotchTheme.recordingCrimson.opacity(dotPulsing ? 0.05 : 0.40),
                                lineWidth: 1.2
                            )
                            .frame(width: dotPulsing ? 28 : 17, height: dotPulsing ? 28 : 17)
                    }

                    RoundedRectangle(
                        cornerRadius: store.isRecording ? 2.5 : 6,
                        style: .continuous
                    )
                    .fill(NotchTheme.recordingCrimson)
                    .frame(
                        width: store.isRecording ? 10 : 12,
                        height: store.isRecording ? 10 : 12
                    )
                    .scaleEffect(isActivelyRecording ? (0.96 + smoothedLevel * 0.14) : 1.0)
                    .shadow(
                        color: store.isRecording
                            ? NotchTheme.recordingCrimson.opacity(
                                store.isRecordingPaused ? 0.32 : (0.58 + smoothedLevel * 0.30)
                            )
                            : .clear,
                        radius: store.isRecording ? (7 + smoothedLevel * 9) : 0
                    )
                    .animation(
                        reduceMotion ? .easeInOut(duration: 0.16) : .spring(response: 0.28, dampingFraction: 0.72),
                        value: store.isRecording
                    )
                }
            }
            .buttonStyle(
                RecorderGlassCircleButtonStyle(
                    size: 34,
                    isEnabled: !store.isSavingRecording,
                    accentRing: store.isRecording
                )
            )
            .disabled(store.isSavingRecording)
            .help(store.isRecording ? "停止并保存" : "开始录音")

            // 2. 暂停 / 继续键：待机隐藏，开录后从主圆键右侧平滑滑出
            if store.isRecording {
                Button {
                    Task { await store.toggleRecordingPause() }
                } label: {
                    Image(systemName: store.isRecordingPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(
                            store.isRecordingPaused
                                ? NotchTheme.warningAmber
                                : NotchTheme.textPrimary.opacity(0.92)
                        )
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(
                    RecorderGlassCircleButtonStyle(
                        size: 30,
                        isEnabled: !store.isSavingRecording
                    )
                )
                .disabled(store.isSavingRecording)
                .help(store.isRecordingPaused ? "继续录音" : "暂停录音")
                .transition(
                    reduceMotion
                        ? .opacity
                        : .asymmetric(
                            insertion: .offset(x: -14).combined(with: .opacity).combined(with: .scale(scale: 0.82)),
                            removal: .offset(x: -10).combined(with: .opacity).combined(with: .scale(scale: 0.86))
                        )
                )
            }

            Spacer()
        }
        .frame(height: 34)
        .animation(
            reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.30, dampingFraction: 0.78),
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
        return "准备就绪"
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
                .blur(radius: 7 + level * 6)

                Canvas { context, size in
                    drawCoreRibbon(in: &context, size: size)
                }
                .blur(radius: 1.8)
            }
        }
    }

    private func drawStrands(in context: inout GraphicsContext, size: CGSize, phase: Double) {
        let w = size.width
        let h = size.height
        let centerY = h * 0.56
        let startX = w * 0.04
        let endX = w * 0.96
        let span = max(1, endX - startX)
        let steps = 36

        context.blendMode = .plusLighter

        for (layerIdx, p) in Self.palettes.enumerated() {
            let layer = Double(layerIdx)
            let heightScale = h * (0.065 + layer * 0.012 + level * (0.20 + layer * 0.015))
            let drift = sin(phase + layer * 0.92) * h * 0.025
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
        let centerY = h * 0.56
        let thickness = 2.4 + level * 2.0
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
