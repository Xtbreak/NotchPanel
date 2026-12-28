import NotchPanelCore
import SwiftUI

struct SettingsAgentMonitorSection: View {
    @Bindable var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: NotchSpace.sm) {
            SettingsPageHeader(title: "AI 监控")
            SettingsGroupCard("基础") {
                SettingsFormRow("启用 AI 监控") {
                    SettingsSwitch(title: "启用 AI 监控", isOn: setting(\.enabled))
                }
                SettingsRowDivider()
                SettingsFormRow("悬停在额度环上显示详情") {
                    SettingsSwitch(title: "悬停在额度环上显示详情", isOn: setting(\.hoverPopoverEnabled))
                }
            }
            sources
            display
        }
    }

    private func setting(_ path: WritableKeyPath<AgentMonitorSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.settings.agentMonitor[keyPath: path] },
            set: { value in
                var next = store.settings
                next.agentMonitor[keyPath: path] = value
                store.saveSettings(next)
            }
        )
    }

    private var refreshButton: some View {
        Button {
            Task { await store.refreshAgentConnectionStatus() }
        } label: {
            HStack(spacing: NotchSpace.xxs) {
                if !store.isRefreshingAgentStatus {
                    Image(systemName: "arrow.clockwise").frame(width: 14, height: 14)
                }
                ZStack {
                    Text("重新检测").hidden()
                    Text(store.isRefreshingAgentStatus ? "检测中" : "重新检测")
                }
            }
        }
        .buttonStyle(NotchButtonStyle(role: .secondary, isLoading: store.isRefreshingAgentStatus))
        .disabled(!store.settings.agentMonitor.enabled || store.isRefreshingAgentStatus)
        .notchHelp(store.settings.agentMonitor.enabled ? "重新检测各监控来源的连接状态" : "请先启用 AI 监控")
        .accessibilityLabel(store.isRefreshingAgentStatus ? "正在检测监控来源" : "重新检测所有监控来源")
    }

    private var sources: some View {
        SettingsGroupCard("监控来源", isDisabled: !store.settings.agentMonitor.enabled) {
            SettingsFormRow("本地连接状态") { refreshButton }
            SettingsRowDivider()
            SettingsAgentSourceRow(store: store, source: .codex, isOn: setting(\.codexEnabled))
            SettingsRowDivider()
            SettingsAgentSourceRow(store: store, source: .claude, isOn: setting(\.claudeEnabled))
            SettingsRowDivider()
            SettingsAgentSourceRow(store: store, source: .antigravity, isOn: setting(\.antigravityEnabled))
            SettingsRowDivider()
            SettingsFormRow(
                "随机延后刷新",
                hint: "每 3 分钟刷新时，随机延后 0 至 60 秒。对话期间刷新间隔缩短至 2 分钟。"
            ) {
                SettingsSwitch(title: "随机延后刷新", isOn: Binding(
                    get: { store.settings.agentMonitor.isPaceSpreadEnabled },
                    set: { enabled in
                        var next = store.settings
                        next.agentMonitor.setAllPaceSpread(enabled)
                        store.saveSettings(next)
                    }
                ))
            }
        }
    }

    private var display: some View {
        let monitor = store.settings.agentMonitor
        let enabledQuota = monitor.enabledQuotaSources
        let slots = store.quotaBarSlots

        return SettingsGroupCard("刘海额度环") {
            if enabledQuota.count >= 2 {
                SettingsFormRow("双环同时显示") {
                    SettingsSwitch(title: "双环同时显示", isOn: setting(\.showDualBars))
                }
                SettingsRowDivider()
                if monitor.showDualBars {
                    SettingsDualRingAssignmentRow(
                        store: store,
                        monitor: monitor,
                        enabledSources: enabledQuota
                    )
                } else {
                    SettingsSingleRingPickerRow(
                        store: store,
                        monitor: monitor,
                        enabledSources: enabledQuota
                    )
                }
                SettingsRowDivider()
            }
            SettingsFormRow("预览闪烁") {
                if !slots.isEmpty {
                    SettingsRingVisualLegend(store: store, slots: slots)
                } else {
                    Text(monitor.enabled ? "未启用监控来源" : "监控已关闭")
                        .font(NotchType.calloutRegular)
                        .foregroundStyle(NotchPalette.textSecondary)
                }
            }
            .disabled(!monitor.enabled)
            SettingsRowDivider()
            SettingsFormRow("剩余额度") {
                SettingsQuotaTierLegendRow()
            }
        }
    }
}
