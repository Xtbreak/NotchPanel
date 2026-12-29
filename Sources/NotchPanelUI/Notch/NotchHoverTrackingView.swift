import AppKit

/// 无焦点悬浮面板基类：点击不抢占前台应用焦点，允许键盘输入时由子类按需开启，并补齐非激活窗内的标准编辑快捷键。
class NonActivatingPanel: NSPanel {
    var allowsKeyWindow: Bool = false

    var acceptsClick: ((CGPoint) -> Bool)?
    weak var inlineEditRegion: NSView?
    lazy var helpPresenter = NotchHelpPresenter()

    override func orderOut(_ sender: Any?) {
        helpPresenter.dismiss()
        super.orderOut(sender)
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            helpPresenter.dismiss()
            if acceptsClick?(event.locationInWindow) == false { return }
            if event.type != .scrollWheel { endInlineEditIfOutside(event.locationInWindow) }
        case .keyDown: helpPresenter.dismiss()
        default: break
        }
        super.sendEvent(event)
    }

    /// 非激活面板点空白处不会自动失焦。只结束已登记的行内编辑，原点击继续分发。
    private func endInlineEditIfOutside(_ point: NSPoint) {
        guard let region = inlineEditRegion, region.window === self,
              let editor = firstResponder as? NSTextView, editor.isFieldEditor,
              let field = editor.delegate as? NSTextField, field.currentEditor() === editor else { return }
        // SwiftUI 移除旧编辑框前，系统的共享编辑器可能已转给其他输入框。
        let center = NSPoint(x: field.bounds.midX, y: field.bounds.midY)
        guard region.bounds.contains(field.convert(center, to: region)) else { return }
        let visible = region.bounds.intersection(region.visibleRect)
        if !visible.contains(region.convert(point, from: nil)) { makeFirstResponder(nil) }
    }

    override var canBecomeKey: Bool { allowsKeyWindow }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleStandardEditingKeyEquivalent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private func handleStandardEditingKeyEquivalent(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              let chars = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let selector: Selector?
        if flags == .command {
            switch chars {
            case "v": selector = #selector(NSText.paste(_:))
            case "c": selector = #selector(NSText.copy(_:))
            case "x": selector = #selector(NSText.cut(_:))
            case "a": selector = #selector(NSText.selectAll(_:))
            case "z": selector = Selector(("undo:"))
            default: selector = nil
            }
        } else if flags == [.command, .shift], chars == "z" {
            selector = Selector(("redo:"))
        } else {
            selector = nil
        }

        guard let selector else { return false }
        if let responder = firstResponder, responder.tryToPerform(selector, with: self) {
            return true
        }
        return NSApp.sendAction(selector, to: nil, from: self)
    }
}

/// 使用 AppKit `.activeAlways` 精确追踪指定局部热区（刘海圆环或悬停气泡），
/// 确保非激活 NSPanel 内悬停响应 100% 稳定，且不拦截点击与右键事件。
final class NotchHoverTrackingView: NSView {
    var trackingRectInBounds: CGRect? {
        didSet {
            guard oldValue != trackingRectInBounds else { return }
            updateTrackingAreas()
        }
    }
    var onHoverChange: ((Bool) -> Void)?

    private var activeArea: NSTrackingArea?

    static func wrap(
        _ child: NSView,
        frame: CGRect,
        trackingRect: CGRect? = nil,
        onHover: @escaping (Bool) -> Void
    ) -> NotchHoverTrackingView {
        let container = NotchHoverTrackingView(frame: frame)
        container.autoresizingMask = [.width, .height]
        child.frame = container.bounds
        child.autoresizingMask = [.width, .height]
        container.addSubview(child)
        container.trackingRectInBounds = trackingRect
        container.onHoverChange = onHover
        return container
    }

    override var fittingSize: NSSize {
        subviews.first?.fittingSize ?? super.fittingSize
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if trackingRectInBounds == nil, activeArea?.options.contains(.inVisibleRect) == true { return }
        if let activeArea {
            removeTrackingArea(activeArea)
            self.activeArea = nil
        }
        // inVisibleRect 随布局更新，可在 SwiftUI 首次分配尺寸之前注册。
        if let trackingRectInBounds, trackingRectInBounds.isEmpty { return }
        let rect = trackingRectInBounds ?? .zero
        let options: NSTrackingArea.Options = trackingRectInBounds == nil
            ? [.mouseEnteredAndExited, .activeAlways, .inVisibleRect]
            : [.mouseEnteredAndExited, .activeAlways]
        let area = NSTrackingArea(rect: rect, options: options, owner: self, userInfo: nil)
        addTrackingArea(area)
        activeArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverChange?(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverChange?(false)
    }
}
