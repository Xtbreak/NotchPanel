import AppKit
import NotchPanelCore
import SwiftUI

public struct SettingsWorkspaceView: View {
    @Bindable public var store: AppStore
    public let onOpenAPIConfig: () -> Void
    private let compact: Bool

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var selectedSection: SettingsSection = .general
    @ViewState private var hoveredSection: SettingsSection?
    @FocusState private var focusedSection: SettingsSection?
    @FocusState private var sidebarFocused: Bool

    public init(store: AppStore, compact: Bool = false, onOpenAPIConfig: @escaping () -> Void) {
        self.store = store
        self.compact = compact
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

    private enum SettingsSection: String, CaseIterable, Identifiable {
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
            ScrollView(.vertical) {
                sidebar
                    .padding(compact ? NotchSpace.xs : NotchSpace.sm)
            }
            .notchScroll()
            .frame(width: compact ? 156 : 176)
            .frame(maxHeight: .infinity, alignment: .top)
            .notchSidebarSurface()
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(NotchPalette.separatorColor(for: contrast))
                    .frame(width: contrast == .increased ? 1 : 0.5)
                    .accessibilityHidden(true)
            }

            ScrollView(.vertical) {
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
                .padding(.horizontal, NotchSpace.md)
                .padding(.vertical, compact ? 6 : NotchSpace.md)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .notchScroll()
            .notchPageChange(id: selectedSection, index: SettingsSection.allCases.firstIndex(of: selectedSection), axis: .vertical)
            .clipped()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: store.isWorkspaceExpanded) { _, expanded in
            if !expanded { HotkeyRecorderControl.cancelCapture() }
        }
        .onChange(of: selectedSection) { HotkeyRecorderControl.cancelCapture() }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: compact ? NotchSpace.xs : NotchSpace.md) {
            ForEach(SettingsGroup.allCases, id: \.title) { group in
                VStack(alignment: .leading, spacing: compact ? 2 : NotchSpace.xxs) {
                    Text(group.title)
                        .font(NotchType.captionSemibold)
                        .foregroundStyle(contrast == .increased ? NotchPalette.textSecondary : NotchPalette.textTertiary)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.horizontal, NotchSpace.xs)
                        .padding(.bottom, 2)

                    ForEach(group.sections) { section in
                        sidebarRow(section)
                    }
                }
            }
        }
        .focusable(isEnabled)
        .focused($sidebarFocused)
        .focusEffectDisabled()
        .notchNavigationKeys([.upArrow, .downArrow, .return, .space], enabled: isEnabled) { key in
            let pages = SettingsGroup.allCases.flatMap(\.sections)
            guard let index = pages.firstIndex(of: focusedSection ?? selectedSection) else { return .ignored }
            let step = key == .upArrow ? -1 : key == .downArrow ? 1 : 0
            guard pages.indices.contains(index + step) else { return .handled }
            selectedSection = pages[index + step]
            if focusedSection != nil { focusedSection = selectedSection }
            return .handled
        }
    }

    @ViewBuilder
    private func sidebarRow(_ section: SettingsSection) -> some View {
        let selected = selectedSection == section
        let hovered = isEnabled && hoveredSection == section
        let rowShape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        let focused = isEnabled && (focusedSection == section || (focusedSection == nil && sidebarFocused && selected))

        Button {
            if !selected { selectedSection = section }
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
                    .foregroundStyle(selected || hovered || contrast == .increased ? NotchPalette.textPrimary : NotchPalette.textSecondary)

                Spacer(minLength: 0)
            }
            .padding(.leading, NotchSpace.xxs)
            .padding(.trailing, NotchSpace.xs)
            .frame(height: compact ? 31 : 32)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                rowShape.fill(selected ? NotchPalette.surface2 : NotchPalette.hoverOverlay)
                    .opacity(selected || hovered ? 1 : 0)
                    .animation(reduceMotion ? nil : NotchMotion.fast, value: selected)
                    .animation(reduceMotion ? nil : NotchMotion.fast, value: hovered)
            }
            .contentShape(rowShape)
        }
        .buttonStyle(NotchPressStyle(scale: NotchMotion.tabPressScale))
        .focused($focusedSection, equals: section)
        .focusEffectDisabled()
        .notchFocusRing(focused, cornerRadius: NotchRadius.s)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { inside in
            hoveredSection = inside ? section : (hoveredSection == section ? nil : hoveredSection)
        }
    }

    private func openAccessibilitySettings() {
        SystemPermissionHelper.openAccessibilitySettings()
        store.collapseWorkspace()
    }

    private var duplicateShortcuts: Bool {
        guard case let .combo(panelKey, panelFlags, _) = store.settings.summonShortcut,
              case let .combo(recordingKey, recordingFlags, _) = store.settings.recordingShortcut else { return false }
        return panelKey == recordingKey && (panelFlags ^ recordingFlags) & 0x1e0000 == 0
    }

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : NotchSpace.sm) {
            SettingsPageHeader(title: "常规")

            SettingsGroupCard("快捷键", spacing: compact ? NotchSpace.xxs : NotchSpace.xs) {
                HotkeyRecorderControl(
                    title: "面板唤出快捷键",
                    binding: store.settings.summonShortcut,
                    allowFnModes: false,
                    status: store.settings.summonShortcut == nil ? .disabled : store.hotkeyStatus,
                    embedded: true,
                    onUpdate: { newBinding in
                        var next = store.settings
                        next.summonShortcut = newBinding
                        store.saveSettings(next)
                    },
                    onRequestPermission: openAccessibilitySettings
                )

                SettingsRowDivider()

                HotkeyRecorderControl(
                    title: "后台录音快捷键",
                    binding: store.settings.recordingShortcut,
                    allowFnModes: true,
                    status: store.settings.recordingShortcut == nil ? .disabled : store.hotkeyStatus,
                    embedded: true,
                    onUpdate: { newBinding in
                        var next = store.settings
                        next.recordingShortcut = newBinding
                        store.saveSettings(next)
                    },
                    onRequestPermission: openAccessibilitySettings
                )

                if duplicateShortcuts {
                    Label("两个动作使用相同的快捷键，请重新录制其中一个。", systemImage: "exclamationmark.triangle.fill")
                        .font(NotchType.calloutRegular)
                        .foregroundStyle(NotchPalette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, NotchSpace.xs)
                }
            }

            SettingsGroupCard("面板与启动", spacing: compact ? NotchSpace.xxs : NotchSpace.xs) {
                SettingsFormRow("默认展开页") {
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
                    .accessibilityLabel("默认展开页")
                    .accessibilityValue(store.settings.defaultTab.title)
                }

                SettingsRowDivider()

                SettingsFormRow("在程序坞中显示", hint: "点击程序坞图标展开工作台，菜单栏入口始终保留。") {
                    SettingsSwitch(title: "在程序坞中显示", isOn: Binding(
                        get: { store.settings.showInDock },
                        set: { show in
                            var next = store.settings
                            next.showInDock = show
                            store.saveSettings(next)
                        }
                    ))
                }

                SettingsRowDivider()

                SettingsFormRow("开机自动启动") {
                    SettingsSwitch(title: "开机自动启动", isOn: Binding(
                        get: { store.isLaunchAtLoginEnabled },
                        set: { store.setLaunchAtLogin($0) }
                    ))
                }
            }
        }
    }

    private var audioSection: some View {
        VStack(alignment: .leading, spacing: NotchSpace.sm) {
            SettingsPageHeader(title: "录音")

            SettingsGroupCard("音频采集") {
                SettingsFormRow("默认音源") {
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
                        ),
                        equalWidth: true
                    )
                    .frame(width: 196)
                }

                SettingsRowDivider()

                SettingsFormRow("麦克风输入设备", subtitle: missingDevice ? "所选设备未连接" : nil) {
                    NotchDropdownPicker(
                        options: deviceOptions,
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
                    .accessibilityLabel("麦克风输入设备")
                    .accessibilityValue(deviceLabel)
                    .help(deviceLabel)
                }
            }

            SettingsGroupCard("云端服务") {
                SettingsFormRow("语音转写与命名 API", subtitle: apiConfigSummaryText) {
                    Button("配置 API…") {
                        onOpenAPIConfig()
                    }
                    .buttonStyle(NotchButtonStyle(role: .secondary))
                }
            }
        }
    }

    private var missingDevice: Bool {
        guard let uid = store.settings.audio.preferredInputDeviceUID, !uid.isEmpty else { return false }
        return !store.inputDevices.contains { $0.uid == uid }
    }

    private var deviceOptions: [NotchDropdownOption<String>] {
        var devices = [NotchDropdownOption(value: "", title: "跟随系统默认")]
        var seen: Set<String> = [""]
        for device in store.inputDevices where seen.insert(device.uid).inserted {
            devices.append(NotchDropdownOption(value: device.uid, title: device.name))
        }
        if missingDevice, let uid = store.settings.audio.preferredInputDeviceUID {
            devices.append(NotchDropdownOption(value: uid, title: "设备不可用"))
        }
        return devices
    }

    private var deviceLabel: String {
        let uid = store.settings.audio.preferredInputDeviceUID ?? ""
        return deviceOptions.first { $0.value == uid }?.title ?? "设备不可用"
    }

    private var apiConfigSummaryText: String {
        let asrPart = store.settings.asr.enabled
            ? (store.hasASRKey ? "转写已开启" : "转写未填密钥")
            : "转写已关闭"
        let namingPart = store.settings.naming.enabled
            ? (store.hasNamingKey ? "命名已开启" : "命名未填密钥")
            : "命名已关闭"
        return "\(asrPart) · \(namingPart)"
    }
}
