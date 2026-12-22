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
            case .audio: return "mic.badge.plus"
            case .agentMonitor: return "sparkles.rectangle.stack"
            case .clipboardData: return "externaldrive"
            }
        }
    }

    public var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 4) {
                ForEach(SettingsSection.allCases) { section in
                    let selected = selectedSection == section
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            selectedSection = section
                        }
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
                        .padding(.vertical, 7)
                        .background(
                            selected ? NotchTheme.cardSurfaceSelected : Color.clear,
                            in: RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(8)
            .frame(width: 168)
            .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    switch selectedSection {
                    case .general: generalSection
                    case .audio: audioSection
                    case .agentMonitor: agentMonitorSection
                    case .clipboardData: clipboardDataSection
                    }
                }
                .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
        }
        .padding(NotchTheme.outerPadding)
    }

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("本机与唤出", subtitle: "配置全局快捷键、默认展开页与登录自启")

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
                    Task { _ = await store.services.hotkeyService.requestAccessibilityPermission() }
                }
            )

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
                    Picker("", selection: Binding(
                        get: { store.settings.defaultTab },
                        set: { tab in
                            var next = store.settings
                            next.defaultTab = tab
                            store.saveSettings(next)
                        }
                    )) {
                        ForEach(WorkspaceTab.defaultLandingCandidates) { tab in
                            Text(tab.title).tag(tab)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 110)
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
                VStack(alignment: .leading, spacing: 8) {
                    Text("默认录音音源")
                        .font(.system(size: 12.5, weight: .semibold))
                    Picker("", selection: Binding(
                        get: { store.settings.audio.defaultSourceMode },
                        set: { mode in
                            var next = store.settings
                            next.audio.defaultSourceMode = mode
                            store.saveSettings(next)
                        }
                    )) {
                        ForEach(AudioSourceMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }

            settingsCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("麦克风输入设备")
                            .font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                        Picker("", selection: Binding<String>(
                            get: { store.settings.audio.preferredInputDeviceUID ?? "" },
                            set: { uid in
                                var next = store.settings
                                next.audio.preferredInputDeviceUID = uid.isEmpty ? nil : uid
                                store.saveSettings(next)
                            }
                        )) {
                            Text("跟随系统默认").tag("")
                            ForEach(store.inputDevices) { dev in
                                Text(dev.name).tag(dev.uid)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 240)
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
                        Text("转写：\(store.settings.asr.enabled ? "已开启" : "已关闭") · 智能命名：\(store.settings.naming.enabled ? "已开启" : "已关闭")")
                            .font(.system(size: 11))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
                    Spacer()
                    Button("配置与测试连接") {
                        onOpenAPIConfig()
                    }
                    .buttonStyle(NotchPillButtonStyle(prominent: false))
                }
            }
        }
    }

    private var agentMonitorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("AI 状态监控与刘海竖条", subtitle: "内核事件驱动监听，关闭开关后立即释放文件监听资源")

            settingsCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("启用 AI 监控与脉冲完成提醒")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("在刘海左侧固定区展示额度 / 上下文两根竖条，回复完成时脉冲闪烁")
                            .font(.system(size: 11))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { store.settings.agentMonitor.enabled },
                        set: { enabled in
                            var next = store.settings
                            next.agentMonitor.enabled = enabled
                            store.saveSettings(next)
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }

            settingsCard {
                VStack(alignment: .leading, spacing: 9) {
                    Text("监控来源开关")
                        .font(.system(size: 12.5, weight: .semibold))

                    sourceToggleRow("Codex", subtitle: "解析本机会话上下文、5 小时与周额度、轮次完成", isOn: Binding(
                        get: { store.settings.agentMonitor.codexEnabled },
                        set: { val in
                            var next = store.settings
                            next.agentMonitor.codexEnabled = val
                            store.saveSettings(next)
                        }
                    ))

                    Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                    sourceToggleRow("Claude Code", subtitle: "监听本地会话日志与状态栏额度上报", isOn: Binding(
                        get: { store.settings.agentMonitor.claudeEnabled },
                        set: { val in
                            var next = store.settings
                            next.agentMonitor.claudeEnabled = val
                            store.saveSettings(next)
                        }
                    ))

                    Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                    sourceToggleRow("Antigravity（反重力）", subtitle: "只读监听本地对话日志估算上下文并检测回复完成闪烁", isOn: Binding(
                        get: { store.settings.agentMonitor.antigravityEnabled },
                        set: { val in
                            var next = store.settings
                            next.agentMonitor.antigravityEnabled = val
                            store.saveSettings(next)
                        }
                    ))
                }
                .disabled(!store.settings.agentMonitor.enabled)
                .opacity(store.settings.agentMonitor.enabled ? 1 : 0.45)
            }

            settingsCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("刘海竖条展示来源")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("悬停刘海始终可查看所有活跃会话明细")
                            .font(.system(size: 11))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
                    Spacer()
                    Picker("", selection: Binding(
                        get: { store.settings.agentMonitor.barDisplayPreference },
                        set: { pref in
                            var next = store.settings
                            next.agentMonitor.barDisplayPreference = pref
                            store.saveSettings(next)
                        }
                    )) {
                        ForEach(AgentBarDisplayPreference.allCases) { pref in
                            Text(pref.displayName).tag(pref)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
                .disabled(!store.settings.agentMonitor.enabled)
            }
        }
    }

    private var clipboardDataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("剪贴板与数据目录", subtitle: "业务数据存入系统 SQLite，API 密钥存入系统 Keychain")

            settingsCard {
                VStack(spacing: 9) {
                    HStack {
                        Text("剪贴板历史保留上限")
                            .font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                        Picker("", selection: Binding(
                            get: { store.settings.clipboard.maxItems },
                            set: { cap in
                                var next = store.settings
                                next.clipboard.maxItems = cap
                                store.saveSettings(next)
                            }
                        )) {
                            ForEach([50, 100, 200, 500], id: \.self) { count in
                                Text("\(count) 条").tag(count)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 100)
                    }

                    Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("跳过密码管理器敏感内容")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("自动忽略系统标记的隐私 / 临时剪贴板类型")
                                .font(.system(size: 11))
                                .foregroundStyle(NotchTheme.textSecondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { store.settings.clipboard.ignoreConcealedPasswords },
                            set: { val in
                                var next = store.settings
                                next.clipboard.ignoreConcealedPasswords = val
                                store.saveSettings(next)
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                }
            }

            settingsCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("本地数据目录")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(store.settings.dataDirectoryPath)
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(NotchTheme.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Button("打开文件夹") {
                        let url = URL(fileURLWithPath: store.settings.dataDirectoryPath, isDirectory: true)
                        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(NotchPillButtonStyle(prominent: false))
                }
            }
        }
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

    private func sourceToggleRow(_ title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(NotchTheme.textTertiary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
    }
}
