import AppKit
import SwiftUI

/// 将播放时钟和预览游标隔离在播放器内，拖动松手后才提交一次定位。
struct RecordingPlaybackDeck: View {
    let audioURL: URL
    let isLoaded: Bool
    let isPlaying: Bool
    @Binding var playbackCurrentTime: TimeInterval
    let totalDuration: TimeInterval
    let playbackRate: Float
    @Binding var playbackVolume: Float
    let onToggle: () -> Void
    let onSeek: (Double) -> Void
    let onCycleRate: () -> Void
    @Environment(\.recordingLayout) private var layout
    @Environment(\.isEnabled) private var isEnabled
    @ViewState private var hoveringPlay = false
    @ViewState private var showVolume = false
    @ViewState private var samples: [Float] = []
    @ViewState private var previewFraction: Double?

    var body: some View {
        VStack(spacing: layout.transportSpacing) {
            RecordingPlaybackProgress(
                playbackCurrentTime: $playbackCurrentTime,
                isLoaded: isLoaded,
                totalDuration: totalDuration,
                onSeek: onSeek,
                height: layout.waveHeight,
                samples: samples,
                onPreview: { previewFraction = $0 }
            )
            .padding(.horizontal, 1)
            controls
                .frame(height: layout.transportControlsHeight)
        }
        .task(id: audioURL) {
            let peaks = await RecordingWaveformLoader.samples(for: audioURL, count: RecordingWaveGeometry.count)
            guard !Task.isCancelled else { return }
            samples = peaks
        }
        .onReceive(NotificationCenter.default.publisher(for: .notchClosePopovers)) { _ in showVolume = false }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled { showVolume = false }
        }
    }

    private var current: TimeInterval {
        previewFraction.map { $0 * totalDuration } ?? (isLoaded ? playbackCurrentTime : 0)
    }

    private var controls: some View {
        HStack(spacing: layout.isCompact ? 4 : 8) {
            HStack(spacing: 3) {
                Text(NotchFormatters.clockDuration(current))
                    .fontWeight(.semibold)
                    .foregroundStyle(NotchPalette.textPrimary)
                Text("/ " + NotchFormatters.clockDuration(totalDuration))
                    .foregroundStyle(NotchPalette.textSecondary)
            }
            .font(.system(size: layout.isCompact ? 10 : 11))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.78)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: layout.isCompact ? 3 : 9) {
                skipButton(forward: false)
                playButton
                skipButton(forward: true)
            }
            .fixedSize()
            HStack(spacing: layout.isCompact ? 2 : 7) {
                rateButton
                volumeButton
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func skipButton(forward: Bool) -> some View {
        let label = forward ? "快进 10 秒" : "后退 10 秒"
        return Button {
            guard totalDuration > 0 else { return }
            let seconds = current + (forward ? 10 : -10)
            onSeek(min(1, max(0, seconds / totalDuration)))
        } label: {
            Image(systemName: forward ? "goforward.10" : "gobackward.10")
                .font(.system(size: layout.isCompact ? 15 : 17, weight: .medium))
                .frame(width: layout.isCompact ? 26 : 30, height: layout.isCompact ? 26 : 30)
                .contentShape(Circle())
        }
        .buttonStyle(RecordingAccessoryStyle())
        .notchFocusRing(radius: 15)
        .disabled(totalDuration <= 0)
        .help(label)
        .accessibilityLabel(label)
    }

    private var playButton: some View {
        let label = isPlaying ? "暂停播放" : "播放录音"
        return Button(action: onToggle) {
            RecordingTransportGlyph(isPlay: !isPlaying, diameter: layout.discSize)
                .foregroundStyle(NotchPalette.ink)
                .frame(width: layout.discSize, height: layout.discSize)
                .background(hoveringPlay ? NotchPalette.buttonHover : NotchPalette.porcelain, in: Circle())
                .overlay {
                    Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 3)
                        .padding(-3)
                        .opacity(hoveringPlay ? 1 : 0)
                        .allowsHitTesting(false)
                }
                .contentShape(Circle())
        }
        .buttonStyle(NotchPressStyle(scale: 1))
        .notchFocusRing(radius: layout.discSize / 2, outset: 2)
        .help(label)
        .accessibilityLabel(label)
        .onHover { hoveringPlay = $0 }
    }

    private var rateButton: some View {
        let rate = playbackRate.formatted(.number.precision(.fractionLength(0...2))) + "×"
        return Button(action: onCycleRate) {
            Text(rate)
                .font(NotchType.captionSemibold)
                .monospacedDigit()
                .lineLimit(1)
                .padding(.horizontal, 7)
                .frame(minWidth: 32, minHeight: 23)
                .background(NotchPalette.raised, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(RecordingAccessoryStyle())
        .notchFocusRing(radius: 12)
        .help("切换播放倍速")
        .accessibilityLabel("播放倍速")
        .accessibilityValue(Text(rate))
    }

    private var volumeButton: some View {
        Button { showVolume.toggle() } label: {
            Image(systemName: playbackVolume <= 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: layout.isCompact ? 12 : 13))
                .frame(width: layout.isCompact ? 26 : 30, height: layout.isCompact ? 26 : 30)
                .contentShape(Circle())
        }
        .buttonStyle(RecordingAccessoryStyle())
        .notchFocusRing(radius: 15)
        .help("播放音量")
        .accessibilityLabel("播放音量")
        .accessibilityValue(Text(playbackVolume.formatted(.percent.precision(.fractionLength(0)))))
        .popover(isPresented: $showVolume, arrowEdge: .bottom) {
            HStack(spacing: NotchSpace.xs) {
                Slider(value: $playbackVolume, in: 0...1)
                    .accessibilityLabel("播放音量")
                    .tint(NotchPalette.accent)
                Text(playbackVolume.formatted(.percent.precision(.fractionLength(0))))
                    .font(NotchType.caption)
                    .monospacedDigit()
                    .frame(width: 36, alignment: .trailing)
            }
            .padding(NotchSpace.sm)
            .frame(width: 185)
            .preferredColorScheme(.dark)
        }
    }
}

private struct RecordingAccessoryStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @ViewState private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? NotchPalette.textPrimary : NotchPalette.textDisabled)
            .background(hovering && isEnabled ? NotchPalette.hoverOverlay : .clear, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .onHover { hovering = $0 }
    }
}
