import AppKit
import QuartzCore
import SwiftUI

/// 保持窗口和鼠标区域不变。底部扣除下移后留出两倍模糊半径，让投影在边界处淡出。
enum WorkspaceShadow {
    static let horizontalPadding: CGFloat = 28
    static let bottomPadding: CGFloat = 32
    static let drop: CGFloat = 7
    static let radius = min(horizontalPadding, bottomPadding - drop) / 2
    static let opacity: Float = 0.49
}

/// 仅动画合成层。shell 是固定尺寸的容器，content 是其中的 SwiftUI 宿主。
@MainActor
final class NotchShellMorphAnimator {
    enum Surface {
        case workspace(bar: CGRect, panel: CGRect, solid: Bool = false)
        case popover
    }

    private let mask = CAShapeLayer()
    private let backing = CAGradientLayer()
    private weak var shadowLayer: CALayer?
    private var generation: UInt64 = 0
    private(set) var running = false
    private var fading = false
    private var acceptingInput = true
    private var savedGroupOpacity: Bool?

    private struct Timing {
        let duration: Double
        let delay: Double
        let curve: CAMediaTimingFunction
    }

    func run(
        opening: Bool, surface: Surface, shell: NSView, content: NSView,
        reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
        completion: @escaping @MainActor () -> Void = {}
    ) {
        generation &+= 1
        let token = generation
        guard let host = shell.layer, let body = content.layer else {
            running = false
            completion()
            return
        }
        let interrupted = running
        running = true
        let flipped = host.isGeometryFlipped
        let bounds = host.bounds
        let small: CGRect
        let full: CGRect
        let popover: Bool
        let solid: Bool
        let shadow: CALayer?
        switch surface {
        case let .workspace(bar, panel, useSolid):
            solid = useSolid
            guard let window = shell.window else {
                running = false
                completion()
                return
            }
            // 屏幕坐标从下向上，投影时保留左侧指示区带来的非对称偏移。
            func project(_ rect: CGRect) -> CGRect {
                let local = window.convertFromScreen(rect)
                return CGRect(x: bounds.minX + local.minX,
                              y: flipped ? bounds.maxY - local.maxY : bounds.minY + local.minY,
                              width: local.width, height: local.height)
            }
            small = project(bar)
            full = project(panel)
            popover = false
            // 首次 orderFront 前 AppKit 尚未挂接 CALayer 树，视图层级此时已经可靠。
            shadow = shell.superview?.layer
        case .popover:
            solid = false
            small = CGRect(x: bounds.midX - 14, y: flipped ? bounds.minY : bounds.maxY - 8,
                           width: 28, height: 8)
            full = bounds
            popover = true
            shadow = nil
        }

        let geometry = NotchMorphGeometry(small: small, full: full, flipped: flipped, popover: popover)
        let previous = interrupted && host.mask === mask ? visiblePath() : nil
        acceptingInput = opening
        shadowLayer = shadow
        let fadeLayer = shadow ?? host
        // 如果上一段已退化为淡化，反向时沿用透明度，不能重新从刘海的几何起点放大。
        fading = reduceMotion || (interrupted && fading)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        CATransaction.setCompletionBlock { [weak self, weak host, weak body] in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                self.running = false
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.restoreCompositing(body)
                if opening {
                    host?.mask = nil
                    self.backing.removeFromSuperlayer()
                }
                CATransaction.commit()
                completion()
            }
        }

        // 阴影路径与遮罩同拍，放在未裁剪的父层，保留左右及底部留白。
        if let shadow {
            shadow.shadowColor = NSColor.black.cgColor
            shadow.shadowRadius = WorkspaceShadow.radius
            shadow.shadowOpacity = WorkspaceShadow.opacity
            let drop = WorkspaceShadow.drop
            shadow.shadowOffset = CGSize(width: 0, height: shadow.isGeometryFlipped ? drop : -drop)
        }
        if fading {
            fade(opening: opening, interrupted: interrupted, previous: previous, full: full,
                 host: host, body: body, layer: fadeLayer)
            return
        }

        // NSHostingView 默认对每个子层单独淡化，材质会透过黑色顶栏。仅在过渡期间合成整组。
        if savedGroupOpacity == nil { savedGroupOpacity = body.allowsGroupOpacity }
        body.allowsGroupOpacity = true
        fadeLayer.opacity = 1
        let paths = geometry.paths(opening: opening, previous: previous)
        let end = paths[paths.count - 1]
        let morph = morphTiming(opening: opening, popover: popover, previous: previous,
                                small: small, full: full)
        let reveal = contentTiming(opening: opening, popover: popover,
                                   reversing: previous != nil, travel: morph.duration)
        mask.frame = bounds
        mask.isGeometryFlipped = flipped
        mask.path = end
        host.mask = mask
        animatePath(mask, key: "path", paths: paths, timing: morph)
        if let shadow {
            shadow.shadowPath = end
            animatePath(shadow, key: "shadowPath", paths: paths, timing: morph)
        }

        // 宿主包含背景，内容不可见期间用同色衬底保持外壳可见。
        let oldBacking = interrupted && backing.superlayer != nil ? visibleOpacity(backing) : (opening ? 1 : 0)
        backing.frame = full
        backing.cornerRadius = popover ? NotchRadius.notch : 0
        backing.cornerCurve = .continuous
        backing.backgroundColor = solid ? NSColor.black.cgColor : nil
        if solid {
            backing.colors = nil
            backing.locations = nil
        } else if popover {
            // 与额度浮层共用从刘海黑到工作台底色的渐变，淡入时不闪灰。
            backing.startPoint = CGPoint(x: 0.5, y: flipped ? 0 : 1)
            backing.endPoint = CGPoint(x: 0.5, y: flipped ? 1 : 0)
            backing.colors = [NSColor.black.cgColor, NSColor(NotchPalette.canvas).cgColor]
            backing.locations = nil
        } else {
            let base = NSColor(NotchPalette.canvas).cgColor
            let black = NSColor.black.cgColor
            let stop = min(0.13, max(0.02, max(small.height, 32) / max(full.height, 1)))
            backing.startPoint = CGPoint(x: 0.5, y: flipped ? 0 : 1)
            backing.endPoint = CGPoint(x: 0.5, y: flipped ? 1 : 0)
            backing.colors = [black, black, base, base]
            backing.locations = [0, NSNumber(value: Double(stop)), NSNumber(value: Double(stop + 0.043)), 1]
        }
        if backing.superlayer == nil { host.insertSublayer(backing, at: 0) }
        backing.opacity = opening ? 0 : 1
        let blend = Timing(duration: 0.04, delay: opening ? reveal.delay + reveal.duration - 0.04 : 0,
                           curve: NotchMotion.expoOutCurve)
        animate(backing, "opacity", from: oldBacking, to: backing.opacity, timing: blend)

        let offset = CATransform3DMakeTranslation(0, flipped ? -3 : 3, 0)
        let oldOpacity = interrupted ? visibleOpacity(body) : (opening ? 0 : 1)
        let oldTransform = interrupted ? visibleTransform(body)
            : (opening ? offset : CATransform3DIdentity)
        body.opacity = opening ? 1 : 0
        body.transform = opening ? CATransform3DIdentity : offset
        animate(body, "opacity", from: oldOpacity, to: body.opacity, timing: reveal)
        animate(body, "transform", from: oldTransform, to: body.transform, timing: reveal)
    }

    /// 反向只走剩余行程。用高度和宽度共同计算，兼顾长条形浮窗。
    private func morphTiming(opening: Bool, popover: Bool, previous: CGPath?,
                             small: CGRect, full: CGRect) -> Timing {
        let duration = opening
            ? (popover ? NotchMotion.popoverExpandDuration : NotchMotion.shellExpandDuration)
            : (popover ? NotchMotion.popoverCollapseDuration : NotchMotion.shellCollapseDuration)
        let curve = opening ? NotchMotion.islandMorphCurve : NotchMotion.softCollapseCurve
        guard let current = previous?.boundingBoxOfPath else {
            return Timing(duration: duration, delay: 0, curve: curve)
        }
        let target = opening ? full : small
        let span = hypot(full.width - small.width, full.height - small.height)
        let remaining = hypot(target.width - current.width, target.height - current.height)
        let ratio = min(1, Double(remaining / max(1, span)))
        return Timing(duration: max(0.08, duration * sqrt(ratio)), delay: 0,
                      curve: .init(controlPoints: 0.26, 0.16, 0.24, 1))
    }

    private func contentTiming(opening: Bool, popover: Bool, reversing: Bool, travel: Double) -> Timing {
        let delay = opening && !reversing
            ? (popover ? NotchMotion.popoverContentInDelay : NotchMotion.contentInDelay) : 0
        let duration = opening ? NotchMotion.contentInDuration : (popover ? 0.10 : NotchMotion.contentOutDuration)
        // 收起时同步淡出，不再先等 50ms。反向时立即从可见位置接续，避免短暂空白。
        return Timing(duration: min(duration, travel - delay), delay: delay,
                      curve: opening ? .init(controlPoints: 0.20, 0.45, 0.25, 1)
                                     : .init(controlPoints: 0.32, 0, 0.5, 1))
    }

    func cancel(shell: NSView?, content: NSView?, visibleFrame: CGRect? = nil) {
        generation &+= 1
        running = false
        acceptingInput = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shell?.layer?.mask = nil
        mask.removeAllAnimations()
        backing.removeAllAnimations()
        backing.removeFromSuperlayer()
        let parent = shadowLayer ?? (visibleFrame != nil ? shell?.superview?.layer : nil)
        shadowLayer = nil
        for layer in [shell?.layer, parent].compactMap({ $0 }) {
            layer.removeAnimation(forKey: "shell.shadowPath")
            layer.removeAnimation(forKey: "shell.opacity")
            layer.opacity = 1
        }
        if let visibleFrame, let shell, let window = shell.window, let parent {
            let local = window.convertFromScreen(visibleFrame)
            let y = parent.isGeometryFlipped ? parent.bounds.maxY - local.maxY : local.minY
            let frame = CGRect(x: local.minX, y: y, width: local.width, height: local.height)
            parent.shadowPath = NotchMorphGeometry.path(
                frame, radius: NotchRadius.panel, flipped: parent.isGeometryFlipped, roundAllCorners: false
            )
        }
        restoreCompositing(content?.layer)
        if let body = content?.layer { resetContent(body) }
        CATransaction.commit()
    }

    /// AppKit 的点击区域不会随展示层遮罩缩放，尚未显现的控件不可接收按下事件。
    func acceptsClick(at point: CGPoint, shell: NSView, content: NSView) -> Bool {
        guard acceptingInput else { return false }
        guard running else { return true }
        guard let host = shell.layer, let body = content.layer,
              visibleOpacity(body) * visibleOpacity(shadowLayer ?? host) >= 0.25 else { return false }
        if host.mask === mask {
            guard let path = visiblePath() else { return false }
            return path.contains(shell.convert(point, from: nil))
        }
        return true
    }

    private func restoreCompositing(_ body: CALayer?) {
        if let savedGroupOpacity { body?.allowsGroupOpacity = savedGroupOpacity }
        savedGroupOpacity = nil
    }

    private func resetContent(_ body: CALayer) {
        body.removeAnimation(forKey: "shell.opacity")
        body.removeAnimation(forKey: "shell.transform")
        body.opacity = 1
        body.transform = CATransform3DIdentity
    }

    /// 同一事务未提交时，presentation 可能仍为上一帧的值；先取新动画的明确起点。
    private func visibleValue<T>(_ layer: CALayer, _ key: String, presentation: T?, model: T) -> T {
        if let animation = layer.animation(forKey: "shell." + key),
           animation.beginTime == 0 || presentation == nil {
            let first = (animation as? CAAnimationGroup)?.animations?.first ?? animation
            let value = (first as? CABasicAnimation)?.fromValue ?? (first as? CAKeyframeAnimation)?.values?.first
            if let start = value as? T { return start }
        }
        return presentation ?? model
    }

    private func visiblePath() -> CGPath? {
        guard let target = mask.path else { return nil }
        return visibleValue(mask, "path", presentation: mask.presentation()?.path, model: target)
    }

    private func visibleOpacity(_ layer: CALayer) -> Float {
        visibleValue(layer, "opacity", presentation: layer.presentation()?.opacity, model: layer.opacity)
    }

    private func visibleTransform(_ layer: CALayer) -> CATransform3D {
        visibleValue(layer, "transform", presentation: layer.presentation()?.transform, model: layer.transform)
    }

    private func animatePath(_ layer: CALayer, key: String, paths: [CGPath], timing: Timing) {
        let animation = CAKeyframeAnimation(keyPath: key)
        animation.values = paths
        animation.duration = timing.duration
        animation.timingFunction = timing.curve
        layer.add(animation, forKey: "shell." + key)
    }

    private func fade(opening: Bool, interrupted: Bool, previous: CGPath?, full: CGRect,
                      host: CALayer, body: CALayer, layer: CALayer) {
        var start = opening && !interrupted ? 0 : visibleOpacity(layer)
        shadowLayer?.removeAnimation(forKey: "shell.shadowPath")
        mask.removeAllAnimations()
        if let previous, !opening {
            // 收起中切到减少动态效果，固定已显示的轮廓、位置与亮度，避免瞬间露出整页。
            mask.path = previous
            shadowLayer?.shadowPath = previous
            let opacity = visibleOpacity(body)
            let transform = visibleTransform(body)
            let fill = visibleOpacity(backing)
            resetContent(body)
            body.opacity = opacity
            body.transform = transform
            backing.removeAllAnimations()
            backing.opacity = fill
        } else {
            if previous != nil { start *= visibleOpacity(body) }
            host.mask = nil
            backing.removeAllAnimations()
            backing.removeFromSuperlayer()
            shadowLayer?.shadowPath = NotchMorphGeometry.path(
                full, radius: NotchRadius.panel, flipped: host.isGeometryFlipped, roundAllCorners: false
            )
            resetContent(body)
        }

        let end: Float = opening ? 1 : 0
        layer.opacity = end
        let fade = Timing(duration: NotchMotion.fastDuration, delay: 0, curve: .init(name: .easeOut))
        animate(layer, "opacity", from: start, to: end, timing: fade)
    }

    private func animate(_ layer: CALayer, _ key: String, from: Any, to: Any, timing: Timing) {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = timing.duration
        animation.timingFunction = timing.curve
        // 使用同一次 Core Animation 提交的本地时间。首次排版很慢时也不吞掉前几帧。
        if timing.delay > 0 {
            animation.beginTime = timing.delay
            animation.fillMode = .backwards
            let group = CAAnimationGroup()
            group.animations = [animation]
            group.duration = timing.delay + timing.duration
            layer.add(group, forKey: "shell." + key)
        } else {
            layer.add(animation, forKey: "shell." + key)
        }
    }

}
