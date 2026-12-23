import AppKit
import NotchPanelCore
import SwiftUI

public struct SettingsWorkspaceView: View {
    @Bindable public var store: AppStore
    public let onOpenAPIConfig: () -> Void

    @ViewState private var selectedSection: SettingsSection = .general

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
                    Button {
                        selectedSection = section
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: section.symbol)
                                .font(.system(size: 11.5))
                                .frame(width: 16)
                            Text(section.rawValue)
                                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            Spacer()
                        }
                        .foregroundStyle(selected ? NotchTheme.textPrimary : NotchTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7.5)
                        .background(
                            selected ? NotchTheme.surfaceGraphite : Color.clear,
                            in: RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                        )
                        .overlay {
                            if selected {
                                RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                                    .strokeBorder(NotchTheme.cardSpecularStroke(), lineWidth: 0.65)
                            }
                        }
                    }
                    .buttonStyle(.plain)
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
            sectionTitle("本机与唤出", subtitle: "配置全局快捷键、系统权限、默认展开页与登录自启")

            HotkeyRecorderControl(
                title: "面板唤出快捷键",
                subtitle: "在任意应用下快速展开或收起工作台",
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
                subtitle: "直接开始或停止并保存 M4A，不打断当前工作",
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
                    VStack(alignment: .leading, spacing: 2) {
                        Text("默认展开页")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("点击刘海或按快捷键展开时默认进入的标签页")
                            .font(.system(size: 11))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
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
                    VStack(alignment: .leading, spacing: 2) {
                        Text("开机自动启动")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("使用 macOS 原生登录项服务随系统静默启动")
                            .font(.system(size: 11))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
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
            sectionTitle("录音与防降音音频管线", subtitle: "原生双轨采集并禁用系统自动闪避，确保电脑播放与麦克风音轨互不压低")

            settingsCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("录音音源模式")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("切换仅麦克风、系统声音或双音源录制，录音页将直接以此模式开录")
                            .font(.system(size: 11))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
                    Spacer()
                    NotchDropdownPicker(
                        options: [
                            NotchDropdownOption(value: .microphone, title: "仅麦克风", subtitle: "只采集本地麦克风"),
                            NotchDropdownOption(value: .systemAudio, title: "系统声音", subtitle: "只采集电脑播放声音"),
                            NotchDropdownOption(value: .dual, title: "双音源", subtitle: "麦克风 + 系统声音同步录制"),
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
                VStack(alignment: .leading, spacing: 8) {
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
                    Text("提示：佩戴蓝牙耳机播放系统声音时，选择 MacBook 内置麦克风收音可避免蓝牙切入低音质通话模式。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(NotchTheme.textTertiary)
                }
            }

            settingsCard {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("实时转写与智能命名 API")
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
            ? (store.hasASRKey ? "转写：已开启（已存密钥）" : "转写：已开启（未填密钥）")
            : "转写：已关闭"
        let namingPart = store.settings.naming.enabled
            ? (store.hasNamingKey ? "智能命名：已开启（已存密钥）" : "智能命名：已开启（未填密钥）")
            : "智能命名：已关闭"
        return "\(asrPart) · \(namingPart)"
    }

    private var permissionsCard: some View {
        let axGranted = store.hotkeyStatus == .listening || SystemPermissionHelper.isAccessibilityGranted
        return settingsCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("辅助功能权限")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("用于全局组合键、Fn 快捷键及点击剪贴板卡片直接粘贴")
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
    }

    private var audioPermissionsCard: some View {
        let micState = SystemPermissionHelper.microphoneState
        return settingsCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("麦克风权限")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("用于本地收音与双音源人声录制")
                            .font(.system(size: 11))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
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
                        Text("仅采集电脑播放声音以实现双音源防降音，可在「仅系统音频录制」中勾选 NotchPanel")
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

    private func sectionTitle(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(NotchTheme.textPrimary)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(NotchTheme.textSecondary)
        }
        .padding(.bottom, 2)
    }

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
    }
}
