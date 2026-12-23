import AppKit
import NotchPanelCore
import SwiftUI

public struct SettingsWorkspaceView: View {
    @Bindable public var store: AppStore
    public let onOpenAPIConfig: () -> Void

    @ViewState private var selectedSection: SettingsSection = .general
    @ViewState private var hoveredSection: SettingsSection?

    public init(store: AppStore, onOpenAPIConfig: @escaping () -> Void) {
        self.store = store
        self.onOpenAPIConfig = onOpenAPIConfig
    }

    private enum SettingsSection: String, CaseIterable, Identifiable {
        case general = "本机与唤出"
        case audio = "录音与音频"
        case agentMonitor = "AI 监控"
        case clipboardData = "剪贴板与数据"

        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .general: return "macbook"
            case .audio: return "mic"
            case .agentMonitor: return "sparkles"
            case .clipboardData: return "externaldrive"
            }
        }
    }

    public var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 3) {
                ForEach(SettingsSection.allCases) { section in
                    let selected = selectedSection == section
                    let hovered = hoveredSection == section
                    let rowShape = RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                    Button {
                        selectedSection = section
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: section.symbol)
                                .font(.system(size: 11.5))
                                .frame(width: 16)
                            Text(section.rawValue)
                                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(selected ? NotchTheme.textPrimary : NotchTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            selected
                                ? NotchTheme.surfaceGraphite
                                : (hovered ? NotchTheme.surfaceHover.opacity(0.65) : Color.clear),
                            in: rowShape
                        )
                        .overlay {
                            if selected {
                                rowShape
                                    .strokeBorder(NotchTheme.cardSpecularStroke(), lineWidth: 0.65)
                            }
                        }
                        .contentShape(rowShape)
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        hoveredSection = inside ? section : (hoveredSection == section ? nil : hoveredSection)
                    }
                }
                Spacer()
            }
            .padding(10)
            .frame(width: 174)

            Rectangle()
                .fill(NotchTheme.subtleBorder)
                .frame(width: 0.5)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 11) {
                    switch selectedSection {
                    case .general: generalSection
                    case .audio: audioSection
                    case .agentMonitor: SettingsMonitorAndDataSections(store: store, showMonitor: true)
                    case .clipboardData: SettingsMonitorAndDataSections(store: store, showMonitor: false)
                    }
                }
                .padding(16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("本机与唤出")

            HotkeyRecorderControl(
                title: "面板唤出快捷键",
                binding: store.settings.summonShortcut,
                allowFnModes: false,
                onUpdate: { newBinding in
                    var next = store.settings
                    next.summonShortcut = newBinding
                    store.saveSettings(next)
                }
            )

            HotkeyRecorderControl(
                title: "后台录音快捷键",
                binding: store.settings.recordingShortcut,
                allowFnModes: true,
                status: store.hotkeyStatus,
                onUpdate: { newBinding in
                    var next = store.settings
                    next.recordingShortcut = newBinding
                    store.saveSettings(next)
                },
                onRequestPermission: {
                    openAccessibilityPermissionSettings()
                }
            )

            permissionsCard

            settingsCard {
                HStack {
                    Text("默认展开页")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    NotchDropdownPicker(
                        options: WorkspaceTab.defaultLandingCandidates.map {
                            NotchDropdownOption(value: $0, title: $0.title)
                        },
                        selection: Binding(
                            get: { store.settings.defaultTab },
                            set: { tab in
                                var next = store.settings
                                next.defaultTab = tab
                                store.saveSettings(next)
                            }
                        ),
                        width: 124
                    )
                }
            }

            settingsCard {
                HStack {
                    Text("开机自动启动")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { store.isLaunchAtLoginEnabled },
                        set: { store.setLaunchAtLogin($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
        }
    }

    private var audioSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("录音与音频")

            settingsCard {
                HStack {
                    Text("录音音源模式")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    NotchDropdownPicker(
                        options: [
                            NotchDropdownOption(value: .microphone, title: "仅麦克风"),
                            NotchDropdownOption(value: .systemAudio, title: "系统声音"),
                            NotchDropdownOption(value: .dual, title: "双音源"),
                        ],
                        selection: Binding(
                            get: { store.settings.audio.defaultSourceMode },
                            set: { mode in
                                var next = store.settings
                                next.audio.defaultSourceMode = mode
                                store.saveSettings(next)
                            }
                        ),
                        width: 148
                    )
                }
            }

            settingsCard {
                HStack {
                    Text("麦克风输入设备")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    NotchDropdownPicker(
                        options: [NotchDropdownOption<String>(value: "", title: "跟随系统默认")]
                            + store.inputDevices.map { NotchDropdownOption(value: $0.uid, title: $0.name) },
                        selection: Binding<String>(
                            get: { store.settings.audio.preferredInputDeviceUID ?? "" },
                            set: { uid in
                                var next = store.settings
                                next.audio.preferredInputDeviceUID = uid.isEmpty ? nil : uid
                                store.saveSettings(next)
                            }
                        ),
                        width: 236
                    )
                }
            }

            settingsCard {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("语音转写与命名 API")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(apiConfigSummaryText)
                            .font(.system(size: 11))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
                    Spacer()
                    Button("配置 API Key") {
                        onOpenAPIConfig()
                    }
                    .buttonStyle(NotchPillButtonStyle(prominent: false))
                }
            }

            audioPermissionsCard
        }
    }

    private var apiConfigSummaryText: String {
        let asrPart = store.settings.asr.enabled
            ? (store.hasASRKey ? "转写 已开启" : "转写 未填密钥")
            : "转写 已关闭"
        let namingPart = store.settings.naming.enabled
            ? (store.hasNamingKey ? "命名 已开启" : "命名 未填密钥")
            : "命名 已关闭"
        return "\(asrPart) · \(namingPart)"
    }

    private var permissionsCard: some View {
        let axGranted = store.hotkeyStatus == .listening || SystemPermissionHelper.isAccessibilityGranted
        return settingsCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("辅助功能权限")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("全局快捷键与直接粘贴需要")
                        .font(.system(size: 11))
                        .foregroundStyle(NotchTheme.textSecondary)
                }
                Spacer()
                if axGranted {
                    permissionStatusBadge(granted: true, label: "已开启")
                } else {
                    Button("打开系统设置") {
                        openAccessibilityPermissionSettings()
                    }
                    .buttonStyle(NotchPillButtonStyle(prominent: false))
                }
            }
        }
    }

    private var audioPermissionsCard: some View {
        let micState = SystemPermissionHelper.microphoneState
        return settingsCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("麦克风权限")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    if micState == .granted {
                        permissionStatusBadge(granted: true, label: "已开启")
                    } else {
                        Button(micState == .notDetermined ? "请求授权" : "打开系统设置") {
                            Task {
                                let granted = await SystemPermissionHelper.requestOrOpenMicrophonePermission()
                                if !granted {
                                    store.collapseWorkspace()
                                }
                            }
                        }
                        .buttonStyle(NotchPillButtonStyle(prominent: false))
                    }
                }

                Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("系统音频录制权限")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("录制电脑播放声音需要")
                            .font(.system(size: 11))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
                    Spacer()
                    Button("打开系统设置") {
                        SystemPermissionHelper.openSystemAudioSettings()
                        store.collapseWorkspace()
                    }
                    .buttonStyle(NotchPillButtonStyle(prominent: false))
                }
            }
        }
    }

    private func permissionStatusBadge(granted: Bool, label: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(granted ? NotchTheme.contextNormal : NotchTheme.warningAmber)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(granted ? NotchTheme.contextNormal : NotchTheme.textSecondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            (granted ? NotchTheme.contextNormal.opacity(0.12) : Color.white.opacity(0.05)),
            in: Capsule()
        )
    }

    private func openAccessibilityPermissionSettings() {
        Task { _ = await store.services.hotkeyService.requestAccessibilityPermission() }
        SystemPermissionHelper.openAccessibilitySettings()
        store.collapseWorkspace()
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(NotchTheme.textPrimary)
            .padding(.bottom, 2)
    }

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
    }
}
