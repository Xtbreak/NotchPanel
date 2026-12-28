import AppKit
import NotchPanelCore
import Observation
import SwiftUI

/// 设置窗口内同一时刻只有一行接收按键，切换行或失焦立即注销本地监听。
@MainActor
@Observable
private final class HotkeyCaptureSession {
    static let shared = HotkeyCaptureSession()
    private(set) var owner: UUID?
    @ObservationIgnored private var keyMonitor: Any?

    func begin(id: UUID, handleKey: @escaping @MainActor (NSEvent) -> Void) {
        end()
        owner = id
        let window = NSApp.keyWindow
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
            guard let self, self.owner == id else { return event }
            guard let window, event.window === window, window.isKeyWindow else {
                self.end()
                return event
            }
            guard !event.isARepeat else { return nil }
            handleKey(event)
            return nil
        }
    }

    func end() {
        guard owner != nil else { return }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        owner = nil
    }
}

public struct HotkeyRecorderControl: View {
    public let title: String
    public let subtitle: String?
    public let binding: HotkeyBinding?
    public let allowFnModes: Bool
    public let status: HotkeyListenerStatus?
    public let embedded: Bool
    public let onUpdate: (HotkeyBinding?) -> Void
    public let onRequestPermission: (() -> Void)?

    @Environment(\.isEnabled) private var isEnabled
    @ViewState private var id = UUID()
    @ViewState private var needsModifier = false
    private let session = HotkeyCaptureSession.shared
    private var isRecordingCombo: Bool { session.owner == id }
    static var isCapturing: Bool { HotkeyCaptureSession.shared.owner != nil }
    static func cancelCapture() { HotkeyCaptureSession.shared.end() }

    public init(
        title: String,
        subtitle: String? = nil,
        binding: HotkeyBinding?,
        allowFnModes: Bool,
        status: HotkeyListenerStatus? = nil,
        embedded: Bool = false,
        onUpdate: @escaping (HotkeyBinding?) -> Void,
        onRequestPermission: (() -> Void)? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.binding = binding
        self.allowFnModes = allowFnModes
        self.status = status
        self.embedded = embedded
        self.onUpdate = onUpdate
        self.onRequestPermission = onRequestPermission
    }

    public var body: some View {
        HStack(spacing: NotchSpace.xs) {
            let labelLayout = status == .listening && subtitle == nil
                ? AnyLayout(HStackLayout(spacing: NotchSpace.xs))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            labelLayout {
                Text(title)
                    .font(NotchType.bodyMedium)
                    .foregroundStyle(NotchPalette.textPrimary)
                if let status {
                    HStack(spacing: 6) {
                        NotchStatusBadge(
                            label: status == .missingPermission ? "缺少权限" : status.displayLabel,
                            color: statusColor(status),
                            textColor: status == .listening ? NotchPalette.textSecondary : statusColor(status)
                        )
                        .notchHelp(status.displayLabel)
                        if status == .missingPermission, let onRequestPermission {
                            Button("打开设置", action: onRequestPermission)
                                .buttonStyle(NotchLinkStyle())
                                .notchFocusRing(radius: 4)
                                .fixedSize()
                        }
                    }
                }
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(NotchType.caption)
                        .foregroundStyle(NotchPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isRecordingCombo {
                captureControls
            } else {
                bindingControls
            }
        }
        .padding(.vertical, NotchSpace.xs)
        .frame(minHeight: 44)
        .modifier(HotkeyCardWrapper(embedded: embedded))
        .accessibilityElement(children: .contain)
        .onDisappear { stopCapturing() }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled { stopCapturing() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            stopCapturing()
        }
    }

    private var captureControls: some View {
        HStack(spacing: NotchSpace.xs) {
            Text(needsModifier ? "请同时按住修饰键" : "请按下组合键")
                .font(NotchType.callout)
                .foregroundStyle(needsModifier ? NotchPalette.warning : NotchPalette.accent)
                .frame(width: 120)
                .modifier(SettingsInsetControl(focused: true))
                .notchHelp("按住修饰键，再按另一个键。按 Esc 取消。")
                .accessibilityHint("按住 Command、Option、Control 或 Shift，再按另一个键。按 Esc 取消。")
            if binding != nil {
                Button("清除") {
                    stopCapturing()
                    onUpdate(nil)
                }
                .buttonStyle(NotchButtonStyle(role: .danger, compact: true))
                .accessibilityLabel("清除\(title)")
            }
            Button("取消", action: stopCapturing)
                .buttonStyle(NotchButtonStyle(role: .secondary, compact: true))
        }
        .fixedSize()
    }

    private var bindingControls: some View {
        HStack(spacing: NotchSpace.xs) {
            if allowFnModes {
                NotchSegmentedControl(
                    options: [
                        NotchSegmentedOption<HotkeyBinding?>(value: .fnSingle, title: "Fn 单击"),
                        NotchSegmentedOption<HotkeyBinding?>(value: .fnDouble, title: "Fn 双击")
                    ],
                    selection: Binding(get: { binding }, set: { value in
                        session.end()
                        onUpdate(value)
                    }),
                    equalWidth: true
                )
                .frame(width: 132)
            }
            if !allowFnModes || (binding != .fnSingle && binding != .fnDouble) {
                let label = binding?.displayLabel ?? "未设置"
                Text(label)
                    .font(binding == nil ? NotchType.callout : NotchType.bodySemibold)
                    .foregroundStyle(binding == nil ? NotchPalette.textSecondary : NotchPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.86)
                    .padding(.horizontal, NotchSpace.xs)
                    .frame(minWidth: 42, maxWidth: allowFnModes ? 86 : 132)
                    .fixedSize(horizontal: true, vertical: false)
                    .modifier(SettingsInsetControl())
                    .notchHelp(label)
            }
            Button(binding == nil ? "录制" : "重新录制", action: startCapturing)
                .buttonStyle(NotchButtonStyle(role: .secondary))
                .fixedSize()
                .accessibilityLabel("录制\(title)")
                .accessibilityValue(binding?.displayLabel ?? "未设置")
                .notchHelp("按下组合键完成录制，Esc 取消")
        }
    }

    private func statusColor(_ status: HotkeyListenerStatus) -> Color {
        switch status {
        case .listening: return NotchPalette.success
        case .missingPermission: return NotchPalette.warning
        case .disabled: return NotchPalette.textTertiary
        case .error: return NotchPalette.danger
        }
    }

    private func startCapturing() {
        needsModifier = false
        session.begin(id: id) { event in
            if event.keyCode == 53 { stopCapturing(); return }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !flags.isEmpty else { needsModifier = true; return }
            let label = Self.formatCombo(flags: flags, event: event)
            stopCapturing()
            onUpdate(.combo(keyCode: event.keyCode, modifiers: UInt64(flags.rawValue), displayLabel: label))
        }
    }

    private func stopCapturing() {
        if isRecordingCombo { session.end() }
    }

    private static func formatCombo(flags: NSEvent.ModifierFlags, event: NSEvent) -> String {
        var prefix = ""
        if flags.contains(.control) { prefix += "⌃" }
        if flags.contains(.option) { prefix += "⌥" }
        if flags.contains(.shift) { prefix += "⇧" }
        if flags.contains(.command) { prefix += "⌘" }
        let symbols: [UInt16: String] = [
            36: "↩", 48: "⇥", 49: "空格", 51: "⌫", 76: "⌤", 115: "↖", 116: "⇞", 117: "⌦",
            119: "↘", 121: "⇟", 123: "←", 124: "→", 125: "↓", 126: "↑"
        ]
        if let symbol = symbols[event.keyCode] { return prefix + symbol }
        let key = event.charactersIgnoringModifiers?.uppercased() ?? ""
        if let code = key.unicodeScalars.first?.value, (0xF704...0xF726).contains(code) {
            return prefix + "F\(code - 0xF703)"
        }
        return prefix + (key.isEmpty ? "键 \(event.keyCode)" : key)
    }
}

private struct HotkeyCardWrapper: ViewModifier {
    let embedded: Bool

    func body(content: Content) -> some View {
        if embedded {
            content
        } else {
            content
                .padding(.horizontal, NotchSpace.sm)
                .obsidianCard(cornerRadius: NotchRadius.m)
        }
    }
}
