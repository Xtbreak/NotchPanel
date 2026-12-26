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

    @Test("工作台遮罩与阴影共用起点、终点和时长，收起不等待内容退场")
    func topAnchoredPaths() throws {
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
        let surface = NotchShellMorphAnimator.Surface.workspace(bar: bar, panel: panel)
        defer { animator.cancel(shell: shell, content: body) }
        for opening in [true, false] {
            animator.run(opening: opening, surface: surface, shell: shell, content: body, reduceMotion: false)
            let center = CGPoint(x: shell.bounds.midX, y: shell.bounds.midY)
            if opening {
                #expect(!animator.acceptsClick(at: center, shell: shell, content: body))
            }
            let mask = try #require(shell.layer?.mask as? CAShapeLayer)
            let shape = try #require(mask.animation(forKey: "shell.path") as? CABasicAnimation)
            let shadow = try #require(root.layer?.animation(forKey: "shell.shadowPath") as? CABasicAnimation)
            let startValue = try #require(shape.fromValue)
            let start = (startValue as! CGPath).boundingBoxOfPath
            let end = try #require(mask.path?.boundingBoxOfPath)
            #expect(start.size == (opening ? bar : panel).size)
            #expect(end.size == (opening ? panel : bar).size)
            #expect(start.maxY == end.maxY)
            #expect(shape.beginTime == 0 && shadow.beginTime == 0)
            #expect(shape.duration == shadow.duration)
            #expect(root.layer?.shadowPath?.boundingBoxOfPath == end)
            animator.cancel(shell: shell, content: body, visibleFrame: panel)
            #expect(animator.acceptsClick(at: center, shell: shell, content: body))
            #expect(root.layer?.shadowPath?.boundingBoxOfPath.size == panel.size)
            #expect(root.layer?.animation(forKey: "shell.shadowPath") == nil)
        }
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
        animator.run(opening: true, surface: .popover, shell: shell, content: body, reduceMotion: false)
        animator.run(opening: false, surface: .popover, shell: shell, content: body, reduceMotion: false)
        let path = try #require(shell.layer?.mask?.animation(forKey: "shell.path"))
        #expect(path.duration < NotchMotion.popoverCollapseDuration)
        animator.cancel(shell: shell, content: body)
        #expect(!animator.running)
        #expect(body.layer?.opacity == 1)
        #expect(shell.layer?.mask == nil)
        animator.run(opening: true, surface: .popover, shell: shell, content: body, reduceMotion: false)
        #expect(shell.layer?.mask?.animation(forKey: "shell.path")?.duration == NotchMotion.popoverExpandDuration)
        animator.cancel(shell: shell, content: body)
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
