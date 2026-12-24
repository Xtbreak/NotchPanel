import AppKit
import SwiftUI

public struct NotchDropdownOption<Value: Hashable>: Identifiable {
    public var id: Value { value }
    public let value: Value
    public let title: String
    public let subtitle: String?

    public init(value: Value, title: String, subtitle: String? = nil) {
        self.value = value
        self.title = title
        self.subtitle = subtitle
    }
}

/// 统一深色近黑石墨浮动下拉菜单，彻底替代系统浅色 NSPopUpButton。
/// 通过无边框高阶浮动 NSPanel 紧贴触发控件下方展开，零系统灰边框与箭头，支持 ↑/↓/Enter/Esc 键盘导航。
public struct NotchDropdownPicker<Value: Hashable>: View {
    public let options: [NotchDropdownOption<Value>]
    @Binding public var selection: Value
    public let width: CGFloat?
    public let isDisabled: Bool

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isOpen = false
    @ViewState private var isTriggerHovered = false
    @ViewState private var triggerAnchorView: NSView?
    @ViewState private var menuController: DropdownFloatingPanelController<Value>?

    public init(
        options: [NotchDropdownOption<Value>],
        selection: Binding<Value>,
        width: CGFloat? = nil,
        isDisabled: Bool = false
    ) {
        self.options = options
        self._selection = selection
        self.width = width
        self.isDisabled = isDisabled
    }

    private var selectedTitle: String {
        options.first(where: { $0.value == selection })?.title ?? "请选择"
    }

    public var body: some View {
        Button {
            guard !isDisabled else { return }
            toggleMenu()
        } label: {
            HStack(spacing: NotchSpace.xs) {
                Text(selectedTitle)
                    .font(NotchType.callout)
                    .foregroundStyle(isDisabled ? NotchPalette.textDisabled : NotchPalette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: NotchSpace.xxs)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isOpen ? NotchPalette.textPrimary : NotchPalette.textSecondary)
            }
            .padding(.horizontal, 10)
            .frame(minWidth: width ?? NotchTheme.settingsDropdownWidth, maxWidth: width, minHeight: NotchTheme.controlHeight, maxHeight: NotchTheme.controlHeight)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                        .fill(isOpen ? NotchPalette.surface2 : NotchPalette.surface1)
                    if isTriggerHovered && !isOpen && !isDisabled {
                        RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                            .fill(NotchPalette.hoverOverlay)
                    }
                }
            )
            .overlay {
                RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                    .strokeBorder(
                        isOpen
                            ? NotchPalette.accent.opacity(0.45)
                            : NotchPalette.borderColor(for: contrast, strong: isTriggerHovered),
                        lineWidth: contrast == .increased ? 1.0 : 0.75
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous))
            .background(AnchorViewFinder { view in
                triggerAnchorView = view
            })
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.40 : 1.0)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isTriggerHovered)
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isOpen)
        .onHover { isTriggerHovered = $0 }
        .onDisappear { closeMenu() }
    }

    private func toggleMenu() {
        if isOpen {
            closeMenu()
        } else {
            openMenu()
        }
    }

    private func openMenu() {
        guard let anchor = triggerAnchorView, let window = anchor.window else { return }
        let rectInWindow = anchor.convert(anchor.bounds, to: nil)
        let screenRect = window.convertToScreen(rectInWindow)

        let controller = DropdownFloatingPanelController<Value>(
            options: options,
            selectedValue: selection,
            anchorScreenRect: screenRect,
            preferredWidth: max(screenRect.width, width ?? 156),
            onSelect: { chosen in
                selection = chosen
                closeMenu()
            },
            onDismiss: {
                closeMenu()
            }
        )
        menuController = controller
        isOpen = true
        controller.show()
    }

    private func closeMenu() {
        menuController?.close()
        menuController = nil
        isOpen = false
    }
}

private struct AnchorViewFinder: NSViewRepresentable {
    let onResolve: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onResolve(view) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { onResolve(nsView) }
    }
}

@MainActor
final class DropdownMenuState<Value: Hashable>: ObservableObject {
    @Published var focusedIndex: Int
    @Published var hoveredIndex: Int?

    init(focusedIndex: Int) {
        self.focusedIndex = focusedIndex
    }
}

@MainActor
final class DropdownFloatingPanelController<Value: Hashable> {
    private let options: [NotchDropdownOption<Value>]
    private let selectedValue: Value
    private let anchorScreenRect: CGRect
    private let preferredWidth: CGFloat
    private let onSelect: (Value) -> Void
    private let onDismiss: () -> Void
    private let state: DropdownMenuState<Value>

    private var panel: NonActivatingPanel?
    private var localKeyMonitor: Any?
    private var localClickMonitor: Any?
    private var globalClickMonitor: Any?

    init(
        options: [NotchDropdownOption<Value>],
        selectedValue: Value,
        anchorScreenRect: CGRect,
        preferredWidth: CGFloat,
        onSelect: @escaping (Value) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.options = options
        self.selectedValue = selectedValue
        self.anchorScreenRect = anchorScreenRect
        self.preferredWidth = preferredWidth
        self.onSelect = onSelect
        self.onDismiss = onDismiss
        let initialIndex = options.firstIndex(where: { $0.value == selectedValue }) ?? 0
        self.state = DropdownMenuState(focusedIndex: initialIndex)
    }

    private func measuredContentWidth() -> CGFloat {
        let titleFont = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        let subFont = NSFont.systemFont(ofSize: 10, weight: .regular)
        var maxTextWidth: CGFloat = 0
        for option in options {
            let titleWidth = (option.title as NSString).size(withAttributes: [.font: titleFont]).width
            let subWidth = option.subtitle.map {
                ($0 as NSString).size(withAttributes: [.font: subFont]).width
            } ?? 0
            maxTextWidth = max(maxTextWidth, max(titleWidth, subWidth))
        }
        // 外边距(10) + 行内边距(20) + 文本与勾间距(14) + 勾宽(12) + 安全余量(8)
        return ceil(maxTextWidth + 64)
    }

    func show() {
        let targetWidth = min(max(preferredWidth, measuredContentWidth()), 320)
        let menuView = DropdownMenuListView(
            options: options,
            selectedValue: selectedValue,
            state: state,
            menuWidth: targetWidth,
            onSelect: onSelect
        )
        let host = NSHostingView(rootView: menuView)
        let fitting = host.fittingSize
        let menuSize = CGSize(
            width: targetWidth,
            height: min(max(fitting.height, 36), 260)
        )

        let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchorScreenRect) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1512, height: 940)

        // 当展开菜单比触发框更宽时，右缘与触发框对齐并向左平滑延展，避免探出面板右侧
        var originX = menuSize.width > anchorScreenRect.width + 1
            ? (anchorScreenRect.maxX - menuSize.width)
            : anchorScreenRect.minX
        if originX + menuSize.width > visible.maxX - 8 {
            originX = anchorScreenRect.maxX - menuSize.width
        }
        originX = max(visible.minX + 8, originX)

        let belowY = anchorScreenRect.minY - 4 - menuSize.height
        let originY = belowY >= visible.minY + 8 ? belowY : (anchorScreenRect.maxY + 4)

        let frame = CGRect(x: round(originX), y: round(originY), width: ceil(menuSize.width), height: ceil(menuSize.height))
        let popup = NonActivatingPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        popup.allowsKeyWindow = false
        popup.isOpaque = false
        popup.backgroundColor = .clear
        popup.hasShadow = true
        popup.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 4)
        popup.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        popup.hidesOnDeactivate = false

        host.frame = CGRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        popup.contentView = host

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            popup.alphaValue = 1
            popup.orderFrontRegardless()
        } else {
            popup.alphaValue = 0
            popup.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.13
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                popup.animator().alphaValue = 1
            }
        }

        self.panel = popup
        NotchDropdownRegistry.activePanelCount += 1
        installMonitors()
    }

    func close() {
        removeMonitors()
        if let popup = panel {
            popup.orderOut(nil)
            panel = nil
            NotchDropdownRegistry.activePanelCount = max(0, NotchDropdownRegistry.activePanelCount - 1)
        }
    }

    private func installMonitors() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, !self.options.isEmpty else { return event }
            switch event.keyCode {
            case 53: // Esc
                self.onDismiss()
                return nil
            case 125: // Down
                self.state.focusedIndex = (self.state.focusedIndex + 1) % self.options.count
                return nil
            case 126: // Up
                self.state.focusedIndex = (self.state.focusedIndex - 1 + self.options.count) % self.options.count
                return nil
            case 36, 49: // Enter / Space
                let idx = self.state.focusedIndex
                if self.options.indices.contains(idx) {
                    self.onSelect(self.options[idx].value)
                }
                return nil
            default:
                return event
            }
        }

        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let popup = self.panel else { return event }
            if event.window !== popup {
                let mouse = NSEvent.mouseLocation
                if !self.anchorScreenRect.contains(mouse) {
                    self.onDismiss()
                }
            }
            return event
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onDismiss()
            }
        }
    }

    private func removeMonitors() {
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
        if let m = localClickMonitor { NSEvent.removeMonitor(m); localClickMonitor = nil }
        if let m = globalClickMonitor { NSEvent.removeMonitor(m); globalClickMonitor = nil }
    }
}

@MainActor
enum NotchDropdownRegistry {
    static var activePanelCount: Int = 0
}

private struct DropdownMenuListView<Value: Hashable>: View {
    let options: [NotchDropdownOption<Value>]
    let selectedValue: Value
    @ObservedObject var state: DropdownMenuState<Value>
    let menuWidth: CGFloat
    let onSelect: (Value) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                let isSelected = option.value == selectedValue
                let isHighlighted = state.hoveredIndex == index || state.focusedIndex == index

                Button {
                    onSelect(option.value)
                } label: {
                    HStack(spacing: NotchSpace.xs) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title)
                                .font(isSelected ? NotchType.calloutSemibold : NotchType.calloutRegular)
                                .foregroundStyle(isSelected ? NotchPalette.textPrimary : NotchPalette.textPrimary.opacity(0.88))
                                .lineLimit(1)
                                .truncationMode(.middle)

                            if let subtitle = option.subtitle, !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(NotchType.caption)
                                    .foregroundStyle(NotchPalette.textTertiary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: NotchSpace.xs)

                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(NotchPalette.accent)
                            .opacity(isSelected ? 1 : 0)
                            .frame(width: 12)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        isHighlighted ? NotchPalette.hoverOverlay : Color.clear,
                        in: RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    state.hoveredIndex = hovering ? index : (state.hoveredIndex == index ? nil : state.hoveredIndex)
                    if hovering { state.focusedIndex = index }
                }
            }
        }
        .padding(NotchSpace.xxs)
        .frame(width: menuWidth)
        .background {
            ZStack {
                if !reduceTransparency {
                    VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                }
                NotchPalette.surface3.opacity(reduceTransparency ? 1.0 : 0.96)
            }
            .clipShape(RoundedRectangle(cornerRadius: NotchRadius.m, style: .continuous))
        }
        .overlay {
            RoundedRectangle(cornerRadius: NotchRadius.m, style: .continuous)
                .strokeBorder(NotchPalette.borderColor(for: contrast, strong: true), lineWidth: 0.75)
        }
        .preferredColorScheme(.dark)
    }
}
