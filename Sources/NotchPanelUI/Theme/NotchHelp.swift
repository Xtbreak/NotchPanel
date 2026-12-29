import AppKit
import SwiftUI

private struct HelpSuppressedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var notchHelpSuppressed: Bool {
        get { self[HelpSuppressedKey.self] }
        set { self[HelpSuppressedKey.self] = newValue }
    }
}

extension View {
    /// 明确指定的外层说明优先于内部控件的默认说明，避免同一位置叠出两条提示。
    func notchHelp(_ message: String?, title: String? = nil) -> some View {
        modifier(NotchHelpModifier(message: message, title: title))
    }
}

private struct NotchHelpModifier: ViewModifier {
    let message: String?
    let title: String?
    @Environment(\.notchHelpSuppressed) private var suppressed

    func body(content: Content) -> some View {
        let showsHelp = !suppressed && message?.isEmpty == false
        content
            .environment(\.notchHelpSuppressed, suppressed || showsHelp)
            .accessibilityHint(Text(verbatim: showsHelp && title == nil ? message ?? "" : ""))
            .background {
                if showsHelp, let message {
                    HelpArea(message: message, title: title)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

private struct HelpArea: NSViewRepresentable {
    let message: String
    let title: String?

    func makeNSView(context: Context) -> NotchHelpAnchor {
        NotchHelpAnchor(frame: .zero)
    }

    func updateNSView(_ view: NotchHelpAnchor, context: Context) {
        view.title = title
        view.message = message
    }

    static func dismantleNSView(_ view: NotchHelpAnchor, coordinator: ()) {
        view.endHover()
    }
}

/// 仅接收进入和离开，不参与点击、拖拽、滚动、键盘焦点或辅助功能导航。
final class NotchHelpAnchor: NSView {
    var title: String?
    var message = "" {
        didSet {
            if message != oldValue { presenter?.refresh(self) }
        }
    }
    private weak var presenter: NotchHelpPresenter?

    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
        setAccessibilityElement(false)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                        owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func mouseEntered(with event: NSEvent) {
        guard let panel = window as? NonActivatingPanel else { return }
        presenter = panel.helpPresenter
        presenter?.enter(self)
    }

    override func mouseExited(with event: NSEvent) { endHover() }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { endHover() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidHide() {
        endHover()
        super.viewDidHide()
    }

    func endHover() {
        if presenter?.source === self { presenter?.dismiss() }
        presenter = nil
    }
}

private struct HelpBubble: View {
    let message: String
    let title: String?
    var width: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: NotchSpace.xxs) {
            if let title {
                Text(verbatim: title)
                    .font(NotchType.bodySemibold)
                    .foregroundStyle(NotchPalette.textPrimary)
            }
            Text(verbatim: message)
                .font(NotchType.calloutRegular)
                .foregroundStyle(title == nil ? NotchPalette.textPrimary : NotchPalette.textSecondary)
                .lineLimit(8)
                .lineSpacing(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, title == nil ? 6 : 8)
        .frame(width: width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(NotchPalette.surface3, in: RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                .strokeBorder(NotchPalette.borderStrong, lineWidth: 0.75)
        }
        .accessibilityHidden(true)
        .preferredColorScheme(.dark)
    }
}

/// 每个窗口至多一条提示。窗口外的临时浮层不受滚动容器裁剪，不抢焦点也不截获事件。
@MainActor
final class NotchHelpPresenter: NSObject {
    private(set) weak var source: NotchHelpAnchor?
    private var pending: Task<Void, Never>?
    private var bubble: NSPanel?
    private let pointerInWindow: (NSWindow) -> NSPoint

    init(notifications: NotificationCenter = .default,
         pointerInWindow: @escaping (NSWindow) -> NSPoint = { $0.mouseLocationOutsideOfEventStream }) {
        self.pointerInWindow = pointerInWindow
        super.init()
        notifications.addObserver(self, selector: #selector(closePopovers(_:)), name: .notchClosePopovers, object: nil)
    }

    @objc private func closePopovers(_ notification: Notification) { dismiss() }

    func enter(_ anchor: NotchHelpAnchor) {
        guard source !== anchor else { return }
        dismiss()
        source = anchor
        pending = Task { [weak self, weak anchor] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            if !Task.isCancelled, let anchor, self?.source === anchor {
                self?.present(anchor)
            } else { return }
            // 正常移出立即关闭。列表重排时可能漏掉 mouseExited，只在提示可见期间复核热区。
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                guard let anchor, self.source === anchor, self.isHovered(anchor) else {
                    self.dismiss()
                    return
                }
            }
        }
    }

    private func isHovered(_ anchor: NotchHelpAnchor) -> Bool {
        guard let owner = anchor.window, owner.isVisible, !owner.ignoresMouseEvents,
              !anchor.isHiddenOrHasHiddenAncestor else { return false }
        return anchor.visibleRect.contains(anchor.convert(pointerInWindow(owner), from: nil))
    }

    func refresh(_ anchor: NotchHelpAnchor) {
        if source === anchor, bubble?.isVisible == true { present(anchor) }
    }

    private func present(_ anchor: NotchHelpAnchor) {
        guard let owner = anchor.window, isHovered(anchor),
              !anchor.message.isEmpty, let screen = owner.screen ?? NSScreen.main else {
            dismiss()
            return
        }
        let rect = owner.convertToScreen(anchor.convert(anchor.visibleRect, to: nil))
        let safe = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        let content = HelpBubble(message: String(anchor.message.prefix(600)), title: anchor.title)
        let panel = bubble ?? makePanel()
        let host: NSHostingView<HelpBubble>
        if let existing = panel.contentView as? NSHostingView<HelpBubble> {
            host = existing
            host.rootView = content
        } else {
            host = NSHostingView(rootView: content)
            host.sizingOptions = [.intrinsicContentSize]
            panel.contentView = host
        }
        // AppKit 首次测量没有宽度提议，长文必须按实际行宽再测量一次高度。
        let widthLimit = min(310, safe.width)
        if host.fittingSize.width > widthLimit { host.rootView.width = widthLimit }
        let target = Self.frame(anchor: rect, size: host.fittingSize, safe: safe, leading: anchor.title != nil)
        panel.setFrame(target, display: false)
        if panel.parent !== owner {
            panel.level = owner.level
            panel.alphaValue = owner.alphaValue
            owner.addChildWindow(panel, ordered: .above)
        }
        bubble = panel
    }

    static func frame(anchor: CGRect, size: CGSize, safe: CGRect, leading: Bool) -> CGRect {
        let width = min(ceil(size.width), safe.width)
        let height = min(ceil(size.height), safe.height)
        let x = leading ? anchor.minX : anchor.midX - width / 2
        let below = anchor.minY - height - 6
        let y = below >= safe.minY ? below : anchor.maxY + 6
        return CGRect(x: max(safe.minX, min(round(x), safe.maxX - width)),
                      y: max(safe.minY, min(round(y), safe.maxY - height)), width: width, height: height)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.setAccessibilityElement(false)
        return panel
    }

    func dismiss() {
        pending?.cancel()
        pending = nil
        source = nil
        guard let bubble else { return }
        bubble.parent?.removeChildWindow(bubble)
        bubble.orderOut(nil)
        bubble.contentView = nil
    }
}
