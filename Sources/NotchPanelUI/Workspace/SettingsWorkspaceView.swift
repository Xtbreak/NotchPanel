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

    private enum SettingsGroup: CaseIterable {
        case workspace
        case system

        var title: String {
            switch self {
            case .workspace: return "通用与功能"
            case .system: return "系统"
            }
        }

        var sections: [SettingsSection] {
            switch self {
            case .workspace: return [.general, .audio, .clipboard, .agentMonitor]
            case .system: return [.permissions, .files]
            }
        }
    }

    private enum SettingsSection: String, Identifiable {
        case general = "常规"
        case audio = "录音"
        case clipboard = "剪贴板"
        case agentMonitor = "AI 监控"
        case permissions = "权限"
        case files = "文件与数据"

        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .general: return "slider.horizontal.3"
            case .audio: return "mic"
            case .clipboard: return "doc.on.clipboard"
            case .agentMonitor: return "sparkles"
            case .permissions: return "lock.shield"
            case .files: return "folder"
            }
        }
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
                .padding(10)
                .frame(width: 174)

            Rectangle()
                .fill(NotchTheme.subtleBorder)
                .frame(width: 0.5)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 11) {
                    switch selectedSection {
                    case .general:
                        generalSection
                    case .audio:
                        audioSection
                    case .clipboard:
                        SettingsMonitorAndDataSections(store: store, page: .clipboard)
                    case .agentMonitor:
                        SettingsAgentMonitorSection(store: store)
                    case .permissions:
                        SettingsMonitorAndDataSections(store: store, page: .permissions)
                    case .files:
                        SettingsMonitorAndDataSections(store: store, page: .files)
                    }
                }
                .padding(16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(SettingsGroup.allCases, id: \.title) { group in
                VStack(alignment: .leading, spacing: 3) {
                    Text(group.title)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(NotchTheme.textTertiary)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 2)

                    ForEach(group.sections) { section in
                        sidebarRow(section)
                    }
                }
            }
            Spacer()
        }
    }

    @ViewBuilder
    private func sidebarRow(_ section: SettingsSection) -> some View {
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

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("常规")

            groupBlock("快捷键") {
                settingsCard {
                    VStack(spacing: 10) {
                        HotkeyRecorderControl(
                            title: "面板唤出快捷键",
                            binding: store.settings.summonShortcut,
                            allowFnModes: false,
                            embedded: true,
                            onUpdate: { newBinding in
                                var next = store.settings
                                next.summonShortcut = newBinding
                                store.saveSettings(next)
                            }
                        )

                        Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                        HotkeyRecorderControl(
                            title: "后台录音快捷键",
                            binding: store.settings.recordingShortcut,
                            allowFnModes: true,
                            status: store.hotkeyStatus,
                            embedded: true,
                            onUpdate: { newBinding in
                                var next = store.settings
                                next.recordingShortcut = newBinding
                                store.saveSettings(next)
                            },
                            onRequestPermission: {
                                Task { _ = await store.services.hotkeyService.requestAccessibilityPermission() }
                                SystemPermissionHelper.openAccessibilitySettings()
                                store.collapseWorkspace()
                            }
                        )
                    }
                }
            }

            groupBlock("面板与启动") {
                settingsCard {
                    VStack(spacing: 10) {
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
                                width: NotchTheme.settingsDropdownWidth
                            )
                        }
                        .frame(minHeight: NotchTheme.controlHeight)

                        Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                        HStack {
                            Text("开机自动启动")
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { store.isLaunchAtLoginEnabled },
                                set: { store.setLaunchAtLogin($0) }
                            ))
                            .notchSwitchStyle()
                        }
                        .frame(minHeight: NotchTheme.controlHeight)
                    }
                }
            }
        }
    }

    private var audioSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("录音")

            groupBlock("音频采集") {
                settingsCard {
                    VStack(spacing: 10) {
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
                                width: NotchTheme.settingsDropdownWidth
                            )
                        }
                        .frame(minHeight: NotchTheme.controlHeight)

                        Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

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
                                width: NotchTheme.settingsDropdownWidth
                            )
                        }
                        .frame(minHeight: NotchTheme.controlHeight)
                    }
                }
            }

            groupBlock("云端服务") {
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
            }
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

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(NotchTheme.textPrimary)
            .padding(.bottom, 2)
    }

    private func groupBlock<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(NotchTheme.textTertiary)
                .padding(.leading, 2)
            content()
        }
    }

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
    }
}
