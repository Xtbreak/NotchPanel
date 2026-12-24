import AppKit
import NotchPanelCore
import SwiftUI

public struct SettingsWorkspaceView: View {
    @Bindable public var store: AppStore
    public let onOpenAPIConfig: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                .padding(NotchSpace.sm)
                .frame(width: 176)

            Rectangle()
                .fill(NotchPalette.separatorColor(for: contrast))
                .frame(width: 0.5)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: NotchSpace.md) {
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
                .padding(NotchSpace.md)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: NotchSpace.md) {
            ForEach(SettingsGroup.allCases, id: \.title) { group in
                VStack(alignment: .leading, spacing: NotchSpace.xxs) {
                    Text(group.title)
                        .font(NotchType.captionMedium)
                        .tracking(0.4)
                        .foregroundStyle(NotchPalette.textTertiary)
                        .padding(.horizontal, NotchSpace.xs)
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
        let rowShape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)

        Button {
            withAnimation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion)) {
                selectedSection = section
            }
        } label: {
            HStack(spacing: NotchSpace.xs) {
                Capsule(style: .continuous)
                    .fill(selected ? NotchPalette.accent : Color.clear)
                    .frame(width: 2, height: 16)

                Image(systemName: section.symbol)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? NotchPalette.accent : (hovered ? NotchPalette.textPrimary : NotchPalette.textSecondary))
                    .frame(width: 16)

                Text(section.rawValue)
                    .font(selected ? NotchType.bodySemibold : NotchType.body)
                    .foregroundStyle(selected ? NotchPalette.textPrimary : (hovered ? NotchPalette.textPrimary : NotchPalette.textSecondary))

                Spacer(minLength: 0)
            }
            .padding(.leading, NotchSpace.xxs)
            .padding(.trailing, NotchSpace.xs)
            .frame(height: 32)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected
                    ? NotchPalette.surface2
                    : (hovered ? NotchPalette.hoverOverlay : Color.clear),
                in: rowShape
            )
            .contentShape(rowShape)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hoveredSection = inside ? section : (hoveredSection == section ? nil : hoveredSection)
        }
    }

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: NotchSpace.sm) {
            SettingsPageHeader(title: "常规")

            SettingsGroupCard("快捷键") {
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

                SettingsRowDivider()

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

            SettingsGroupCard("面板与启动") {
                SettingsFormRow(title: "默认展开页") {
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

                SettingsRowDivider()

                SettingsFormRow(title: "开机自动启动") {
                    Toggle("", isOn: Binding(
                        get: { store.isLaunchAtLoginEnabled },
                        set: { store.setLaunchAtLogin($0) }
                    ))
                    .notchSwitchStyle()
                }
            }
        }
    }

    private var audioSection: some View {
        VStack(alignment: .leading, spacing: NotchSpace.sm) {
            SettingsPageHeader(title: "录音")

            SettingsGroupCard("音频采集") {
                SettingsFormRow(title: "录音音源模式") {
                    NotchSegmentedControl(
                        options: [
                            NotchSegmentedOption(value: AudioSourceMode.microphone, title: "仅麦克风"),
                            NotchSegmentedOption(value: AudioSourceMode.systemAudio, title: "系统声音"),
                            NotchSegmentedOption(value: AudioSourceMode.dual, title: "双音源"),
                        ],
                        selection: Binding(
                            get: { store.settings.audio.defaultSourceMode },
                            set: { mode in
                                var next = store.settings
                                next.audio.defaultSourceMode = mode
                                store.saveSettings(next)
                            }
                        )
                    )
                }

                SettingsRowDivider()

                SettingsFormRow(title: "麦克风输入设备") {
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
            }

            SettingsGroupCard("云端服务") {
                SettingsFormRow(title: "语音转写与命名 API", subtitle: apiConfigSummaryText) {
                    Button("配置 API Key") {
                        onOpenAPIConfig()
                    }
                    .buttonStyle(NotchButtonStyle(role: .secondary))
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
}
