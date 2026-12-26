import AppKit
import QuartzCore
import SwiftUI

/// 仅动画合成层。shell 是固定尺寸的容器，content 是其中的 SwiftUI 宿主。
@MainActor
final class NotchShellMorphAnimator {
    enum Surface {
        case workspace(bar: CGRect, panel: CGRect)
        case popover
    }

    private let mask = CAShapeLayer()
    private let backing = CAGradientLayer()
    private weak var shadowLayer: CALayer?
    private var generation: UInt64 = 0
    private(set) var running = false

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
        let shadow: CALayer?
        switch surface {
        case let .workspace(bar, panel):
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
            small = CGRect(x: bounds.midX - 14, y: flipped ? bounds.minY : bounds.maxY - 8,
                           width: 28, height: 8)
            full = bounds
            popover = true
            shadow = nil
        }

        let closedPath = path(small, radius: 8, flipped: flipped, roundAllCorners: popover)
        let openPath = path(full, radius: popover ? NotchRadius.l : NotchRadius.panel, flipped: flipped, roundAllCorners: popover)
        shadowLayer = shadow
        let fadeLayer = shadow ?? host
        // 如果上一段已退化为淡化，反向时沿用透明度，不能重新从刘海的几何起点放大。
        let reduced = reduceMotion || (interrupted && host.mask !== mask)
        let currentAlpha = visibleOpacity(fadeLayer)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        CATransaction.setCompletionBlock { [weak self, weak host] in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                self.running = false
                if opening {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    host?.mask = nil
                    self.backing.removeFromSuperlayer()
                    CATransaction.commit()
                }
                completion()
            }
        }

        // 阴影路径与遮罩同拍，放在未裁剪的父层，保留左右及底部留白。
        if let shadow {
            shadow.shadowColor = NSColor.black.cgColor
            shadow.shadowRadius = 20
            shadow.shadowOpacity = 0.45
            shadow.shadowOffset = CGSize(width: 0, height: shadow.isGeometryFlipped ? 10 : -10)
            shadow.shadowPath = openPath
        }
        let fade = Timing(duration: NotchMotion.fastDuration, delay: 0, curve: .init(name: .easeOut))
        let alpha: Float = opening || !reduced ? 1 : 0
        fadeLayer.opacity = alpha
        if reduced {
            animate(fadeLayer, "opacity", from: opening && !interrupted ? 0 : currentAlpha, to: alpha, timing: fade)
            host.mask = nil
            mask.removeAllAnimations()
            backing.removeAllAnimations()
            backing.removeFromSuperlayer()
            shadow?.removeAnimation(forKey: "shell.shadowPath")
            resetContent(body)
            return
        }

        let previous = interrupted && host.mask === mask
            ? mask.presentation()?.path ?? initialValue(mask, "path") ?? mask.path : nil
        let start = previous ?? (opening ? closedPath : openPath)
        let end = opening ? openPath : closedPath
        let morph = morphTiming(opening: opening, popover: popover, previous: previous,
                                small: small, full: full)
        let reveal = contentTiming(opening: opening, popover: popover,
                                   reversing: previous != nil, travel: morph.duration)
        mask.frame = bounds
        mask.isGeometryFlipped = flipped
        mask.path = end
        host.mask = mask
        animate(mask, "path", from: start, to: end, timing: morph)
        if let shadow {
            shadow.shadowPath = end
            animate(shadow, "shadowPath", from: start, to: end, timing: morph)
        }

        // 宿主包含背景，内容不可见期间用同色衬底保持外壳可见。
        let oldBacking = interrupted && backing.superlayer != nil ? visibleOpacity(backing) : (opening ? 1 : 0)
        backing.frame = full
        backing.cornerRadius = popover ? NotchRadius.l : 0
        backing.cornerCurve = .continuous
        let base = NSColor(popover ? NotchPalette.surface3 : NotchPalette.canvas).cgColor
        // 衬底上边缘延续实体刘海的黑色。内容消失时不露出一块平灰色的矩形。
        let top = popover ? base : NSColor.black.cgColor
        let stop = min(0.13, max(0.02, (max(small.height, 40) - 8) / max(full.height, 1)))
        backing.startPoint = CGPoint(x: 0.5, y: flipped ? 0 : 1)
        backing.endPoint = CGPoint(x: 0.5, y: flipped ? 1 : 0)
        backing.colors = [top, top, base, base]
        backing.locations = [0, NSNumber(value: Double(stop)), NSNumber(value: Double(stop + 0.043)), 1]
        if backing.superlayer == nil { host.insertSublayer(backing, at: 0) }
        backing.opacity = opening ? 0 : 1
        let blend = Timing(duration: 0.04, delay: opening ? reveal.delay + reveal.duration - 0.04 : 0,
                           curve: NotchMotion.expoOutCurve)
        animate(backing, "opacity", from: oldBacking, to: backing.opacity, timing: blend)

        let offset = CATransform3DMakeTranslation(0, flipped ? -3 : 3, 0)
        let oldOpacity = interrupted ? visibleOpacity(body) : (opening ? 0 : 1)
        let oldTransform = interrupted ? body.presentation()?.transform ?? initialValue(body, "transform") ?? body.transform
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
        let duration = opening ? NotchMotion.contentInDuration : (popover ? 0.08 : NotchMotion.contentOutDuration)
        // 收起时同步淡出，不再先等 50ms。反向时立即从可见位置接续，避免短暂空白。
        return Timing(duration: min(duration, travel - delay), delay: delay,
                      curve: opening ? .init(controlPoints: 0.20, 0.45, 0.25, 1)
                                     : .init(controlPoints: 0.27, 0, 0.38, 1))
    }

    func cancel(shell: NSView?, content: NSView?, visibleFrame: CGRect? = nil) {
        generation &+= 1
        running = false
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
            parent.shadowPath = path(frame, radius: NotchRadius.panel,
                                     flipped: parent.isGeometryFlipped, roundAllCorners: false)
        }
        if let body = content?.layer { resetContent(body) }
        CATransaction.commit()
    }

    /// AppKit 的点击区域不会随展示层遮罩缩放，尚未显现的控件不可接收按下事件。
    func acceptsClick(at point: CGPoint, shell: NSView, content: NSView) -> Bool {
        guard running else { return true }
        guard let host = shell.layer, let body = content.layer else { return false }
        if host.mask === mask {
            guard visibleOpacity(body) >= 0.25,
                  let path = mask.presentation()?.path ?? initialValue(mask, "path") ?? mask.path else { return false }
            return path.contains(shell.convert(point, from: nil))
        }
        return visibleOpacity(shadowLayer ?? host) >= 0.25
    }

    private func resetContent(_ body: CALayer) {
        body.removeAnimation(forKey: "shell.opacity")
        body.removeAnimation(forKey: "shell.transform")
        body.opacity = 1
        body.transform = CATransform3DIdentity
    }

    // 同一帧内反向时可能还没有 presentation，沿用上次动画起点。
    private func initialValue<T>(_ layer: CALayer, _ key: String) -> T? {
        let animation = layer.animation(forKey: "shell." + key)
        let first = (animation as? CAAnimationGroup)?.animations?.first ?? animation
        return (first as? CABasicAnimation)?.fromValue as? T
    }

    private func visibleOpacity(_ layer: CALayer) -> Float {
        layer.presentation()?.opacity ?? initialValue(layer, "opacity") ?? layer.opacity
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

    // 两端保持相同的路径指令；工作台顶角直角贴合刘海，悬停弹层四角圆角避免移除遮罩时跳变。
    private func path(_ rect: CGRect, radius: CGFloat, flipped: Bool, roundAllCorners: Bool) -> CGPath {
        if roundAllCorners {
            let r = min(radius, rect.width / 2, rect.height / 2)
            return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        }
        let top = flipped ? rect.minY : rect.maxY
        let bottom = flipped ? rect.maxY : rect.minY
        let r = min(radius, rect.width / 2, rect.height / 2)
        let tangent = bottom + (flipped ? -r : r)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX, y: top))
        path.addLine(to: CGPoint(x: rect.maxX, y: top))
        path.addLine(to: CGPoint(x: rect.maxX, y: tangent))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: bottom), control: CGPoint(x: rect.maxX, y: bottom))
        path.addLine(to: CGPoint(x: rect.minX + r, y: bottom))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: tangent), control: CGPoint(x: rect.minX, y: bottom))
        path.closeSubpath()
        return path
    }
}
