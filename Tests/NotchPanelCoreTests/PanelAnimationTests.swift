import AppKit
@testable import NotchPanelUI
import Testing

@MainActor
@Suite("PanelAnimationTests")
struct PanelAnimationTests {
    private func layers() -> (NSView, NSView) {
        let shell = NSView(frame: CGRect(x: 0, y: 0, width: 324, height: 236))
        let body = NSView(frame: shell.bounds)
        shell.wantsLayer = true
        body.wantsLayer = true
        shell.addSubview(body)
        return (shell, body)
    }

    private func geometries(_ animation: CAAnimation) throws -> [CGPath] {
        if let keyframes = animation as? CAKeyframeAnimation {
            return try #require(keyframes.values as? [CGPath])
        }
        let basic = try #require(animation as? CABasicAnimation)
        let values = [try #require(basic.fromValue), try #require(basic.toValue)]
        return try #require(values as? [CGPath])
    }

    @Test("工作台阴影在窗口左右和底边前淡出，保留面板附近的阴影", arguments: [false, true])
    func workspaceShadowEdges(reduceMotion: Bool) throws {
        let frame = CGRect(x: -2100, y: 80, width: 896, height: 500)
        let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = NSView(frame: CGRect(origin: .zero, size: frame.size))
        root.wantsLayer = true
        let (shell, body) = layers()
        shell.frame = root.bounds
        body.frame = shell.bounds
        root.addSubview(shell)
        window.contentView = root
        let panel = window.convertToScreen(CGRect(x: 28, y: 32, width: 840, height: 468))
        let bar = window.convertToScreen(CGRect(x: 327, y: 468, width: 213, height: 32))
        let animator = NotchShellMorphAnimator()
        let surface = NotchShellMorphAnimator.Surface.workspace(bar: bar, panel: panel)
        animator.run(opening: true, surface: surface, shell: shell, content: body, reduceMotion: reduceMotion)
        let layer = try #require(root.layer)
        let path = try #require(layer.shadowPath)
        #expect(path.boundingBoxOfPath == window.convertFromScreen(panel))
        animator.cancel(shell: shell, content: body, visibleFrame: panel)
        #expect(layer.shadowPath == path)

        // 空图层不会产生阴影，使用与工作台同形的实心底板，隔离各页内容差异。
        let plate = CAShapeLayer()
        plate.frame = layer.bounds
        plate.path = path
        plate.fillColor = NSColor.black.cgColor
        layer.addSublayer(plate)
        // 用真实合成层在白底上读取最后一个像素，避免仅凭阴影参数判断是否会被切断。
        let width = Int(frame.width), height = Int(frame.height)
        let bitmap = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(CGColor(gray: 1, alpha: 1))
        bitmap.fill(root.bounds)
        layer.render(in: bitmap)
        let pixels = try #require(bitmap.data).assumingMemoryBound(to: UInt8.self)
        func value(_ x: Int, _ y: Int) -> UInt8 { pixels[(y * width + x) * 4] }
        #expect(value(0, height / 2) >= 254)
        #expect(value(width - 1, height / 2) >= 254)
        #expect(value(width / 2, height - 1) >= 254)
        // 最外沿透明和中段仍有悬浮感必须同时满足。只测贴边像素会漏掉过窄的阴影。
        let inset = Int(panel.minX - window.frame.minX)
        let bottom = height - Int(panel.minY - window.frame.minY)
        let distance = 12
        #expect((190...225).contains(value(width / 2, bottom + distance - 1)))
        for x in [inset - distance, width - inset + distance - 1] {
            #expect((215...243).contains(value(x, height / 2)))
        }
        #expect(value(width / 2, bottom) < value(width / 2, bottom + distance - 1))
        #expect(value(inset - 1, height / 2) < value(inset - distance, height / 2))
    }

    @Test("工作台遮罩与阴影共用起点、终点和时长，收起不等待内容退场", arguments: [false, true])
    func topAnchoredPaths(solid: Bool) throws {
        let frame = CGRect(x: 110, y: 80, width: 896, height: 500)
        let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = NSView(frame: CGRect(origin: .zero, size: frame.size))
        root.wantsLayer = true
        let (shell, body) = layers()
        shell.frame = root.bounds
        body.frame = shell.bounds
        root.addSubview(shell)
        window.contentView = root
        let panel = window.convertToScreen(CGRect(x: 28, y: 32, width: 840, height: 468))
        let bar = window.convertToScreen(CGRect(x: 327, y: 468, width: 213, height: 32))
        let animator = NotchShellMorphAnimator()
        let surface = NotchShellMorphAnimator.Surface.workspace(bar: bar, panel: panel, solid: solid)
        defer { animator.cancel(shell: shell, content: body) }
        for opening in [true, false] {
            animator.run(opening: opening, surface: surface, shell: shell, content: body, reduceMotion: false)
            let backing = try #require(shell.layer?.sublayers?.compactMap { $0 as? CAGradientLayer }.first)
            #expect((backing.colors == nil) == solid)
            #expect((backing.backgroundColor != nil) == solid)
            let center = CGPoint(x: shell.bounds.midX, y: shell.bounds.midY)
            if opening {
                #expect(!animator.acceptsClick(at: center, shell: shell, content: body))
            }
            let mask = try #require(shell.layer?.mask as? CAShapeLayer)
            let shape = try #require(mask.animation(forKey: "shell.path"))
            let shadow = try #require(root.layer?.animation(forKey: "shell.shadowPath"))
            let paths = try geometries(shape)
            let shadows = try geometries(shadow)
            #expect(paths == shadows)
            let frames = paths.map(\.boundingBoxOfPath)
            let start = try #require(frames.first)
            let end = try #require(mask.path?.boundingBoxOfPath)
            #expect(start.size == (opening ? bar : panel).size)
            #expect(end.size == (opening ? panel : bar).size)
            #expect(frames.last == end)
            #expect(frames.allSatisfy { $0.maxY == frame.height })
            let direction: CGFloat = opening ? 1 : -1
            for (from, to) in zip(frames, frames.dropFirst()) {
                #expect((to.width - from.width) * direction >= 0)
                #expect((to.height - from.height) * direction >= 0)
            }
            if let keyframes = shape as? CAKeyframeAnimation {
                let shadowFrames = try #require(shadow as? CAKeyframeAnimation)
                #expect(keyframes.keyTimes == shadowFrames.keyTimes)
                #expect(frames.count > 2)
                if opening {
                    let leadsInWidth = frames.contains { rect in
                        let x = (rect.width - bar.width) / (panel.width - bar.width)
                        let y = (rect.height - bar.height) / (panel.height - bar.height)
                        return x > y + 0.001
                    }
                    #expect(leadsInWidth)
                }
            }
            #expect(shape.beginTime == 0 && shadow.beginTime == 0)
            #expect(shape.duration == shadow.duration)
            #expect(root.layer?.shadowPath?.boundingBoxOfPath == end)
            animator.cancel(shell: shell, content: body, visibleFrame: panel)
            #expect(animator.acceptsClick(at: center, shell: shell, content: body))
            #expect(root.layer?.shadowPath?.boundingBoxOfPath.size == panel.size)
            #expect(root.layer?.animation(forKey: "shell.shadowPath") == nil)
        }
    }

    @Test("展开首帧切到减少动态效果再收起，保持小遮罩、不闪出全幅正文")
    func enteringReducedMotion() throws {
        let (shell, body) = layers()
        let animator = NotchShellMorphAnimator()
        defer { animator.cancel(shell: shell, content: body) }
        animator.run(opening: true, surface: .popover, shell: shell, content: body, reduceMotion: false)
        animator.run(opening: false, surface: .popover, shell: shell, content: body, reduceMotion: true)

        let mask = try #require(shell.layer?.mask as? CAShapeLayer)
        #expect(mask.path?.boundingBoxOfPath.size == CGSize(width: 28, height: 8))
        #expect(mask.animation(forKey: "shell.path") == nil)
        #expect(body.layer?.animation(forKey: "shell.transform") == nil)
        let center = CGPoint(x: shell.bounds.midX, y: shell.bounds.midY)
        #expect(!animator.acceptsClick(at: center, shell: shell, content: body))

        animator.run(opening: true, surface: .popover, shell: shell, content: body, reduceMotion: false)
        #expect(shell.layer?.mask == nil)
        #expect(body.layer?.animation(forKey: "shell.transform") == nil)
        #expect(!animator.acceptsClick(at: center, shell: shell, content: body))
        animator.cancel(shell: shell, content: body)
        #expect(animator.acceptsClick(at: center, shell: shell, content: body))
        #expect(CATransform3DIsIdentity(try #require(body.layer).transform))
    }

    @Test("减少动态效果时首帧不触发透明按钮")
    func hiddenControls() {
        let (shell, body) = layers()
        let animator = NotchShellMorphAnimator()
        let center = CGPoint(x: shell.bounds.midX, y: shell.bounds.midY)
        animator.run(opening: true, surface: .popover, shell: shell, content: body, reduceMotion: true)
        #expect(!animator.acceptsClick(at: center, shell: shell, content: body))
        animator.cancel(shell: shell, content: body)
        #expect(animator.acceptsClick(at: center, shell: shell, content: body))
    }

    @Test("在首帧提交前反向不重播全程，取消后可再次打开")
    func reverseOnSameFrame() throws {
        let (shell, body) = layers()
        let animator = NotchShellMorphAnimator()
        let content = try #require(body.layer)
        content.allowsGroupOpacity = false
        animator.run(opening: true, surface: .popover, shell: shell, content: body, reduceMotion: false)
        animator.run(opening: false, surface: .popover, shell: shell, content: body, reduceMotion: false)
        #expect(content.allowsGroupOpacity)
        let path = try #require(shell.layer?.mask?.animation(forKey: "shell.path"))
        #expect(path.duration < NotchMotion.popoverCollapseDuration)
        animator.cancel(shell: shell, content: body)
        #expect(!animator.running)
        #expect(!content.allowsGroupOpacity)
        #expect(body.layer?.opacity == 1)
        #expect(shell.layer?.mask == nil)
        animator.run(opening: true, surface: .popover, shell: shell, content: body, reduceMotion: false)
        #expect(shell.layer?.mask?.animation(forKey: "shell.path")?.duration == NotchMotion.popoverExpandDuration)
        animator.cancel(shell: shell, content: body)
    }

    @Test("整组合成仅用于过渡，结束后恢复宿主先前的合成方式", arguments: [false, true])
    func temporaryCompositing(initial: Bool) async throws {
        let (shell, body) = layers()
        let content = try #require(body.layer)
        content.allowsGroupOpacity = initial
        let animator = NotchShellMorphAnimator()
        defer { animator.cancel(shell: shell, content: body) }
        animator.run(opening: true, surface: .popover, shell: shell, content: body, reduceMotion: false)
        #expect(content.allowsGroupOpacity)
        for _ in 0..<100 where animator.running {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!animator.running)
        #expect(content.allowsGroupOpacity == initial)
        #expect(shell.layer?.mask == nil)
    }

    @Test("淡化反向时不会从缩小的几何起点重播，也不会触发旧的完成回调")
    func reduceMotionContinuity() async throws {
        let (shell, body) = layers()
        let animator = NotchShellMorphAnimator()
        var completed: [Bool] = []
        animator.run(opening: false, surface: .popover, shell: shell, content: body, reduceMotion: true) {
            completed.append(false)
        }
        animator.run(opening: true, surface: .popover, shell: shell, content: body, reduceMotion: false) {
            completed.append(true)
        }
        #expect(shell.layer?.mask == nil)
        #expect(body.layer?.animation(forKey: "shell.transform") == nil)
        #expect(shell.layer?.opacity == 1)
        for _ in 0..<100 where completed.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(completed == [true])
        #expect(!animator.running)
    }
}
