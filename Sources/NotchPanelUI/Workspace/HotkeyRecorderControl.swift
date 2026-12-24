import AppKit
import NotchPanelCore
import SwiftUI

/// 原生快捷键录制控件：Fn 单击 / 双击统一采用分段控件，状态采用无胶囊色点徽章，所有操作等高 28pt。
public struct HotkeyRecorderControl: View {
    public let title: String
    public let subtitle: String?
    public let binding: HotkeyBinding?
    public let allowFnModes: Bool
    public let status: HotkeyListenerStatus?
    public let embedded: Bool
    public let onUpdate: (HotkeyBinding?) -> Void
    public let onRequestPermission: (() -> Void)?

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        HStack(alignment: .center, spacing: NotchSpace.xs) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: NotchSpace.xs) {
                    Text(title)
                        .font(NotchType.bodyMedium)
                        .foregroundStyle(NotchPalette.textPrimary)

                    if let status {
                        NotchStatusBadge(
                            label: status.displayLabel,
                            color: statusColor(status),
                            textColor: status == .listening ? NotchPalette.textSecondary : statusColor(status)
                        )
                        if status == .missingPermission, let onRequestPermission {
                            Button("打开设置") { onRequestPermission() }
                                .buttonStyle(.plain)
                                .font(NotchType.captionSemibold)
                                .foregroundStyle(NotchPalette.accent)
                        }
                    }
                }

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(NotchType.caption)
                        .foregroundStyle(NotchPalette.textSecondary)
                }
            }

            Spacer(minLength: NotchSpace.xs)

            if isRecordingCombo {
                HStack(spacing: 6) {
                    Text("按下组合键...")
                        .font(NotchType.callout)
                        .foregroundStyle(NotchPalette.warning)
                        .padding(.horizontal, 10)
                        .frame(height: NotchTheme.controlHeight)
                        .background(
                            NotchPalette.warning.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                                .strokeBorder(NotchPalette.warning.opacity(0.32), lineWidth: 0.75)
                        )

                    if binding != nil {
                        Button("清除") {
                            stopCapturing()
                            onUpdate(nil)
                        }
                        .buttonStyle(NotchButtonStyle(role: .secondary))
                    }

                    Button("取消") {
                        stopCapturing()
                    }
                    .buttonStyle(NotchButtonStyle(role: .secondary))
                }
            } else {
                HStack(spacing: 6) {
                    if allowFnModes {
                        fnSegmentedControl
                    }

                    if !allowFnModes || !isFnBinding {
                        let keyShape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                        Text(binding?.displayLabel ?? "未设置")
                            .font(NotchType.calloutMono)
                            .monospacedDigit()
                            .foregroundStyle(binding == nil ? NotchPalette.textTertiary : NotchPalette.textPrimary)
                            .padding(.horizontal, 10)
                            .frame(height: NotchTheme.controlHeight)
                            .background(NotchPalette.inset, in: keyShape)
                            .overlay(keyShape.strokeBorder(NotchPalette.borderColor(for: contrast), lineWidth: 0.75))
                    }

                    Button(binding == nil ? "录制" : "重新录制") {
                        startCapturing()
                    }
                    .buttonStyle(NotchButtonStyle(role: .secondary))
                }
            }
        }
        .frame(minHeight: 44)
    }

    /// Fn 单击 / 双击统一分段控件：取消突兀实心蓝胶囊，与其他分段控件一致采用 surface1 槽 + surface2/accent 选中态。
    private var fnSegmentedControl: some View {
        let outerShape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        let innerShape = RoundedRectangle(cornerRadius: NotchRadius.s - 2, style: .continuous)
        let options: [(String, HotkeyBinding)] = [
            ("Fn 单击", .fnSingle),
            ("Fn 双击", .fnDouble),
        ]
        return HStack(spacing: 2) {
            ForEach(options, id: \.0) { label, target in
                let selected = binding == target
                Button {
                    stopCapturing()
                    withAnimation(NotchMotion.resolve(NotchMotion.base, reduceMotion: reduceMotion)) {
                        onUpdate(target)
                    }
                } label: {
                    Text(label)
                        .font(selected ? NotchType.calloutSemibold : NotchType.callout)
                        .foregroundStyle(selected ? NotchPalette.accent : NotchPalette.textSecondary)
                        .padding(.horizontal, 10)
                        .frame(maxHeight: .infinity)
                        .background(
                            selected ? NotchPalette.selectedTint : Color.clear,
                            in: innerShape
                        )
                        .overlay {
                            if selected {
                                innerShape.strokeBorder(NotchPalette.accent.opacity(0.32), lineWidth: 0.75)
                            }
                        }
                        .contentShape(innerShape)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .frame(height: NotchTheme.controlHeight)
        .background(NotchPalette.inset, in: outerShape)
        .overlay(outerShape.strokeBorder(NotchPalette.borderColor(for: contrast), lineWidth: 0.75))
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
                .padding(.horizontal, NotchSpace.sm)
                .obsidianCard(cornerRadius: NotchRadius.m)
        }
    }
}
