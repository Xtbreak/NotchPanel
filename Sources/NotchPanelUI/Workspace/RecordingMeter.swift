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
            let session: UUID?
        }

        private static let ease = CAMediaTimingFunction(name: .easeOut)
        private let bar = CALayer()
        private let trace = CAShapeLayer()
        private static let liveBarCount = 7
        private var history = [Float](repeating: 0, count: Strip.liveBarCount)
        private var cursor = 0
        private var sessionID: UUID?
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
            if source == .combined {
                trace.fillColor = nil
                trace.lineCap = .round
                layer?.addSublayer(trace)
                drawWaveform()
            } else {
                setAccessibilityRole(.levelIndicator)
                setAccessibilityLabel(source == .microphone ? "麦克风电平" : "系统声电平")
                bar.anchorPoint = CGPoint(x: 0, y: 0.5)
                bar.cornerRadius = 3
                bar.backgroundColor = NSColor(source == .microphone ? NotchPalette.warning : NotchPalette.accent).cgColor
                layer?.addSublayer(bar)
            }
            observation = NotchPanelObservation {
                guard store.isWorkspaceExpanded, store.selectedTab == .recordings, store.isRecording else { return nil }
                let session = store.activeRecordingSessionID
                guard !store.isRecordingPaused else { return Sample(value: 0, paused: true, session: session) }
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
                return Sample(value: value, paused: false, session: session)
            } update: { [weak self] in self?.display($0) }
        }

        func stop() {
            observation = nil
            previous = nil
            currentStore = nil
            trace.removeFromSuperlayer()
            bar.removeFromSuperlayer()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func accessibilityValue() -> Any? { "\(Int(((previous?.value ?? 0) * 100).rounded()))%" }

        override func layout() {
            super.layout()
            if source == .combined {
                drawWaveform()
            } else {
                drawSourceLevel(moving: false, rising: false)
            }
        }

        private func display(_ sample: Sample?) {
            let last = previous
            previous = sample
            guard let sample else {
                if source != .combined { drawSourceLevel(moving: false, rising: false) }
                return
            }
            if source == .combined {
                if sessionID != sample.session {
                    history = [Float](repeating: 0, count: Strip.liveBarCount)
                    cursor = 0
                    sessionID = sample.session
                }
                if !sample.paused {
                    history[cursor] = Float(sample.value)
                    cursor = (cursor + 1) % history.count
                }
                drawWaveform()
            } else if sample != last {
                let moving = !reduceMotion && !sample.paused && last?.paused == false && window?.isVisible == true
                drawSourceLevel(moving: moving, rising: (last?.value ?? 0) <= sample.value)
            }
        }

        /// 一个路径承载所有柱。暂停时冻结，减少动态效果时只原位更新最新的柱。
        private func drawWaveform() {
            guard bounds.width > 0, bounds.height > 0 else { return }
            let paused = previous?.paused == true
            let color = highContrast ? Color.white : (paused ? NotchPalette.warning : NotchPalette.recording)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            trace.frame = bounds
            trace.strokeColor = NSColor(color).cgColor
            trace.lineWidth = RecordingWaveGeometry.strokeWidth(in: bounds.size, count: history.count)
            trace.path = RecordingWaveGeometry.path(in: bounds.size, samples: history, first: reduceMotion ? 0 : cursor)
            CATransaction.commit()
        }

        private func drawSourceLevel(moving: Bool, rising: Bool) {
            let fraction = previous?.value ?? 0
            CATransaction.begin()
            CATransaction.setDisableActions(!moving)
            CATransaction.setAnimationDuration(rising ? 0.036 : 0.086)
            CATransaction.setAnimationTimingFunction(Self.ease)
            if !moving { bar.removeAllAnimations() }
            bar.position = CGPoint(x: 0, y: bounds.midY)
            bar.opacity = fraction > 0 ? 1 : 0
            bar.bounds.size = CGSize(width: bounds.width * fraction, height: bounds.height)
            CATransaction.commit()
        }
    }
}
