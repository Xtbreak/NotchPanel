import AppKit
import NotchPanelCore
import SwiftUI

/// 原生快捷键录制控件：黑曜石玻璃卡片风格，支持组合键录制、可选 Fn 单击 / 双击、录入内清除
public struct HotkeyRecorderControl: View {
    public let title: String
    public let subtitle: String?
    public let binding: HotkeyBinding?
    public let allowFnModes: Bool
    public let status: HotkeyListenerStatus?
    public let embedded: Bool
    public let onUpdate: (HotkeyBinding?) -> Void
    public let onRequestPermission: (() -> Void)?

    @ViewState private var isRecordingCombo = false
    @ViewState private var keyMonitor: Any?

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

    private var isFnBinding: Bool {
        binding == .fnSingle || binding == .fnDouble
    }

    public var body: some View {
        rowContent
            .modifier(HotkeyCardWrapper(embedded: embedded))
            .onDisappear { stopCapturing() }
    }

    private var rowContent: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(NotchTheme.textPrimary)

                    if let status {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(statusColor(status))
                                .frame(width: 5.5, height: 5.5)
                            Text(status.displayLabel)
                                .font(.system(size: 10.5))
                                .foregroundStyle(NotchTheme.textSecondary)
                            if status == .missingPermission, let onRequestPermission {
                                Button("打开设置") { onRequestPermission() }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(NotchTheme.quotaNormal)
                            }
                        }
                    }
                }

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(NotchTheme.textSecondary)
                }
            }

            Spacer(minLength: 8)

            if isRecordingCombo {
                HStack(spacing: 6) {
                    Text("按下组合键...")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(NotchTheme.recordingAmber)
                        .padding(.horizontal, 10)
                        .frame(height: NotchTheme.controlHeight)
                        .background(
                            NotchTheme.recordingAmber.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                        )

                    if binding != nil {
                        Button("清除") {
                            stopCapturing()
                            onUpdate(nil)
                        }
                        .buttonStyle(NotchPillButtonStyle(prominent: false))
                    }

                    Button("取消") {
                        stopCapturing()
                    }
                    .buttonStyle(NotchPillButtonStyle(prominent: false))
                }
            } else {
                HStack(spacing: 6) {
                    if allowFnModes {
                        fnChip("Fn 单击", target: .fnSingle)
                        fnChip("Fn 双击", target: .fnDouble)
                    }

                    if !allowFnModes || !isFnBinding {
                        Text(binding?.displayLabel ?? "未设置")
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(binding == nil ? NotchTheme.textTertiary : NotchTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .frame(height: NotchTheme.controlHeight)
                            .background(
                                Color.white.opacity(0.065),
                                in: RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                                    .strokeBorder(NotchTheme.cardSpecularStroke(), lineWidth: 0.7)
                            )
                    }

                    Button(binding == nil ? "录制" : "重新录制") {
                        startCapturing()
                    }
                    .buttonStyle(NotchPillButtonStyle(prominent: false))
                }
            }
        }
        .frame(minHeight: NotchTheme.controlHeight)
    }

    private func fnChip(_ label: String, target: HotkeyBinding) -> some View {
        let selected = binding == target
        let shape = RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
        return Button {
            stopCapturing()
            onUpdate(target)
        } label: {
            Text(label)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.white : NotchTheme.textSecondary)
                .padding(.horizontal, 10)
                .frame(height: NotchTheme.controlHeight)
                .background(
                    selected ? NotchTheme.controlAccent : NotchTheme.surfaceGraphite,
                    in: shape
                )
                .overlay {
                    if !selected {
                        shape.strokeBorder(NotchTheme.cardSpecularStroke(), lineWidth: 0.7)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
    }

    private func statusColor(_ status: HotkeyListenerStatus) -> Color {
        switch status {
        case .listening: return NotchTheme.contextNormal
        case .missingPermission: return NotchTheme.warningAmber
        case .disabled: return NotchTheme.textTertiary
        case .error: return NotchTheme.criticalCoral
        }
    }

    private func startCapturing() {
        stopCapturing()
        isRecordingCombo = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stopCapturing()
                return nil
            }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !flags.isEmpty else { return nil }
            let label = Self.formatCombo(flags: flags, key: event.charactersIgnoringModifiers?.uppercased() ?? "")
            let captured = HotkeyBinding.combo(
                keyCode: event.keyCode,
                modifiers: UInt64(flags.rawValue),
                displayLabel: label
            )
            stopCapturing()
            onUpdate(captured)
            return nil
        }
    }

    private func stopCapturing() {
        isRecordingCombo = false
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private static func formatCombo(flags: NSEvent.ModifierFlags, key: String) -> String {
        var prefix = ""
        if flags.contains(.control) { prefix += "⌃" }
        if flags.contains(.option) { prefix += "⌥" }
        if flags.contains(.shift) { prefix += "⇧" }
        if flags.contains(.command) { prefix += "⌘" }
        return prefix + (key.isEmpty ? "Key" : key)
    }
}

private struct HotkeyCardWrapper: ViewModifier {
    let embedded: Bool

    func body(content: Content) -> some View {
        if embedded {
            content
        } else {
            content
                .padding(11)
                .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
        }
    }
}
