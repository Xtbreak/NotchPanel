import SwiftUI

/// 由同一个焦点目标处理鼠标、方向键和 VoiceOver 调节。父层禁用时不提交定位。
struct RecordingPlaybackProgress: View {
    @Binding var playbackCurrentTime: TimeInterval
    let isLoaded: Bool
    let totalDuration: TimeInterval
    let onSeek: (Double) -> Void
    var height: CGFloat = 28
    var samples: [Float] = []
    var onPreview: ((Double?) -> Void)?

    @Environment(\.isEnabled) private var isEnabled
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
        scrubber(progress: progress)
            .frame(height: height)
            .onHover { isHovered = $0 }
            .onChange(of: scrubFraction) { _, value in onPreview?(value) }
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
    }

    private func scrubber(progress: Double) -> some View {
        GeometryReader { geo in
            let inset: CGFloat = 3
            let travel = max(1, geo.size.width - 2 * inset)
            let offset = inset + travel * CGFloat(progress)
            let engaged = isEnabled && (isHovered || isFocused || scrubFraction != nil)
            Canvas { context, size in
                let highContrast = contrast == .increased
                let remaining = highContrast ? Color.white.opacity(0.60) : (samples.isEmpty ? NotchPalette.borderStrong : NotchPalette.textTertiary)
                let played = highContrast ? Color.white : NotchPalette.accent
                let cursor = highContrast ? Color.white : NotchPalette.actionText
                let path: Path
                let lineWidth: CGFloat
                if samples.isEmpty {
                    // 尚未完成解码、文件离线或不支持解码的音频仍然可以按比例定位。
                    lineWidth = 4
                    var baseline = Path()
                    baseline.move(to: CGPoint(x: inset, y: size.height / 2))
                    baseline.addLine(to: CGPoint(x: size.width - inset, y: size.height / 2))
                    path = baseline
                } else {
                    lineWidth = RecordingWaveGeometry.strokeWidth(in: size, count: samples.count)
                    path = Path(RecordingWaveGeometry.path(in: size, samples: samples))
                }
                let stroke = StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                context.stroke(path, with: .color(remaining), style: stroke)
                var elapsedLayer = context
                elapsedLayer.clip(to: Path(CGRect(x: 0, y: 0, width: offset, height: size.height)))
                elapsedLayer.stroke(path, with: .color(played), style: stroke)
                guard !samples.isEmpty else {
                    if engaged {
                        context.fill(Path(ellipseIn: CGRect(x: offset - 3, y: size.height / 2 - 3, width: 6, height: 6)), with: .color(cursor))
                    }
                    return
                }
                let radius: CGFloat = engaged ? 3 : 2.25
                let width: CGFloat = engaged || highContrast ? 2 : 1.5
                let needle = CGRect(x: offset - width / 2, y: radius, width: width, height: size.height - 2 * radius)
                context.fill(Path(needle), with: .color(cursor))
                for y in [radius, size.height - radius] {
                    let dot = CGRect(x: offset - radius, y: y - radius, width: 2 * radius, height: 2 * radius)
                    context.fill(Path(ellipseIn: dot), with: .color(cursor))
                }
            }
            .overlay {
                if canSeek && isFocused {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(NotchPalette.focusColor(for: contrast), lineWidth: 1.5)
                        .padding(-3)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($scrubFraction) { value, fraction, _ in
                        guard isEnabled else { return }
                        fraction = min(1, max(0, Double((value.location.x - inset) / travel)))
                    }
                    .onChanged { _ in isFocused = true }
                    .onEnded { value in
                        // 时长尚未载入时仍允许按比例定位，播放器会使用文件的实际时长。
                        guard isEnabled else { return }
                        onSeek(min(1, max(0, Double((value.location.x - inset) / travel))))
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
