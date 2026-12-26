import AppKit
import SwiftUI

/// 高频电平只更新独立图层，不让录音页跟随每个音频样本重算。
struct RecordingMeter: NSViewRepresentable {
    enum Source { case combined, microphone, system }
    let store: AppStore
    let source: Source
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> Strip { Strip() }

    func updateNSView(_ view: Strip, context: Context) {
        view.configure(store: store, source: source, reduceMotion: reduceMotion, highContrast: contrast == .increased)
    }

    static func dismantleNSView(_ view: Strip, coordinator: ()) { view.stop() }

    final class Strip: NSView {
        private struct Sample: Equatable {
            let value: CGFloat
            let paused: Bool
        }

        private static let weights: [CGFloat] = [0.32, 0.72, 1, 0.60, 0.88, 0.50, 0.35]
        private static let ease = CAMediaTimingFunction(name: .easeOut)
        private var bars: [CALayer] = []
        private var observation: NotchPanelObservation<Sample?>?
        private weak var currentStore: AppStore?
        private var source: Source = .combined
        private var reduceMotion = false
        private var highContrast = false
        private var previous: Sample?

        func configure(store: AppStore, source: Source, reduceMotion: Bool, highContrast: Bool) {
            guard currentStore !== store || self.source != source ||
                    self.reduceMotion != reduceMotion || self.highContrast != highContrast else { return }
            stop()
            currentStore = store
            self.source = source
            self.reduceMotion = reduceMotion
            self.highContrast = highContrast
            wantsLayer = true
            setAccessibilityElement(source != .combined)
            if source != .combined {
                setAccessibilityRole(.levelIndicator)
                setAccessibilityLabel(source == .microphone ? "麦克风电平" : "系统声电平")
            }
            let waveform = source == .combined
            for index in 0..<(waveform ? Self.weights.count : 1) {
                let bar = CALayer()
                bar.cornerRadius = waveform ? 1 : 3
                if waveform {
                    bar.position = CGPoint(x: 1 + CGFloat(index) * 4.5, y: 8)
                } else {
                    bar.anchorPoint = CGPoint(x: 0, y: 0.5)
                    bar.position = CGPoint(x: 0, y: 3)
                }
                layer?.addSublayer(bar)
                bars.append(bar)
            }
            observation = NotchPanelObservation {
                guard store.isWorkspaceExpanded, store.selectedTab == .recordings, store.isRecording else { return nil }
                guard !store.isRecordingPaused else { return Sample(value: 0, paused: true) }
                func clamped(_ sample: Float) -> CGFloat {
                    sample.isFinite ? CGFloat(min(1, max(0, sample))) : 0
                }
                let value: CGFloat
                switch source {
                case .combined:
                    let peak = max(clamped(store.mixedLevel), clamped(store.micLevel), clamped(store.systemLevel))
                    value = min(1, 1.5 * peak)
                case .microphone: value = clamped(store.micLevel)
                case .system: value = clamped(store.systemLevel)
                }
                return Sample(value: value, paused: false)
            } update: { [weak self] in self?.display($0) }
        }

        func stop() {
            observation = nil
            previous = nil
            currentStore = nil
            bars.forEach { $0.removeFromSuperlayer() }
            bars.removeAll()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func accessibilityValue() -> Any? { "\(Int(((previous?.value ?? 0) * 100).rounded()))%" }

        private func display(_ sample: Sample?) {
            // 收起时保留最后一帧，重新展开时直接显示当前电平。
            guard let sample else { previous = nil; return }
            guard sample != previous else { return }
            let moving = !reduceMotion && !sample.paused && previous?.paused == false && window?.isVisible == true
            let fraction = sample.value
            let rising = (previous?.value ?? 0) <= fraction
            let updateColor = previous?.paused != sample.paused
            previous = sample
            // 25 Hz 的显示采样每 40 ms 一次，上升在下一帧前触顶，回落略缓。
            CATransaction.begin()
            CATransaction.setDisableActions(!moving)
            CATransaction.setAnimationDuration(rising ? 0.036 : 0.086)
            CATransaction.setAnimationTimingFunction(Self.ease)
            for (index, bar) in bars.enumerated() {
                if !moving { bar.removeAllAnimations() }
                if updateColor {
                    let color = source == .combined ? (sample.paused ? NotchPalette.warning : NotchPalette.recording)
                        : source == .microphone ? NotchPalette.warning : NotchPalette.accent
                    bar.backgroundColor = NSColor(color).cgColor
                }
                if source == .combined {
                    let amplitude = Self.weights[index] * fraction
                    bar.opacity = highContrast ? 1 : Float(0.80 + 0.20 * amplitude)
                    bar.bounds.size = CGSize(width: 2, height: 3 + 13 * amplitude)
                } else {
                    bar.opacity = fraction > 0 ? 1 : 0
                    bar.bounds.size = CGSize(width: 64 * fraction, height: 6)
                }
            }
            CATransaction.commit()
        }
    }
}
