import AppKit
import NotchPanelCore
import SwiftUI

struct SettingsAgentMonitorSection: View {
    @Bindable var store: AppStore

    var body: some View {
        let monitor = store.settings.agentMonitor
        let enabledQuota = monitor.enabledQuotaSources
        let slots = store.quotaBarSlots

        VStack(alignment: .leading, spacing: NotchSpace.sm) {
            SettingsPageHeader(title: "AI 监控")

            SettingsGroupCard("基础") {
                SettingsFormRow(title: "启用 AI 监控") {
                    Toggle("", isOn: Binding(
                        get: { monitor.enabled },
                        set: { enabled in
                            var next = store.settings
                            next.agentMonitor.enabled = enabled
                            store.saveSettings(next)
                        }
                    ))
                    .notchSwitchStyle()
                }

                SettingsRowDivider()

                SettingsFormRow(title: "触碰额度环显示详情") {
                    Toggle("", isOn: Binding(
                        get: { monitor.hoverPopoverEnabled },
                        set: { enabled in
                            var next = store.settings
                            next.agentMonitor.hoverPopoverEnabled = enabled
                            store.saveSettings(next)
                        }
                    ))
                    .notchSwitchStyle()
                }
            }

            SettingsGroupCard("监控来源", isDisabled: !monitor.enabled) {
                SettingsFormRow(title: "本地连接状态") {
                    Button {
                        Task { await store.refreshAgentConnectionStatus() }
                    } label: {
                        HStack(spacing: NotchSpace.xxs) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(store.isRefreshingAgentStatus ? "检测中" : "重新检测")
                        }
                    }
                    .buttonStyle(NotchButtonStyle(role: .secondary, isLoading: store.isRefreshingAgentStatus))
                    .disabled(!monitor.enabled || store.isRefreshingAgentStatus)
                }

                SettingsRowDivider()

                SettingsAgentSourceRow(
                    store: store,
                    source: .codex,
                    isOn: Binding(
                        get: { monitor.codexEnabled },
                        set: { val in
                            var next = store.settings
                            next.agentMonitor.codexEnabled = val
                            store.saveSettings(next)
                        }
                    )
                )

                SettingsRowDivider()

                SettingsAgentSourceRow(
                    store: store,
                    source: .claude,
                    isOn: Binding(
                        get: { monitor.claudeEnabled },
                        set: { val in
                            var next = store.settings
                            next.agentMonitor.claudeEnabled = val
                            store.saveSettings(next)
                        }
                    )
                )

                SettingsRowDivider()

                SettingsAgentSourceRow(
                    store: store,
                    source: .antigravity,
                    isOn: Binding(
                        get: { monitor.antigravityEnabled },
                        set: { val in
                            var next = store.settings
                            next.agentMonitor.antigravityEnabled = val
                            store.saveSettings(next)
                        }
                    )
                )

                SettingsRowDivider()

                SettingsFormRow(
                    title: "随机延后抖动",
                    hint: "只向后随机推迟（3 分钟档延后 0–60 秒），对话运行中自动缩至 2/3 间隔"
                ) {
                    Toggle("", isOn: Binding(
                        get: { monitor.isPaceSpreadEnabled },
                        set: { enabled in
                            var next = store.settings
                            next.agentMonitor.setAllPaceSpread(enabled)
                            store.saveSettings(next)
                        }
                    ))
                    .notchSwitchStyle()
                }
            }

            SettingsGroupCard("刘海显示", isDisabled: !monitor.enabled) {
                SettingsFormRow(title: "刘海额度环") {
                    if !slots.isEmpty {
                        SettingsRingVisualLegend(store: store, slots: slots)
                    }
                }

                SettingsQuotaTierLegendRow()
                    .padding(.bottom, NotchSpace.sm)

                if enabledQuota.count >= 2 {
                    SettingsRowDivider()

                    SettingsFormRow(title: "双环同时显示") {
                        Toggle("", isOn: Binding(
                            get: { monitor.showDualBars },
                            set: { dual in
                                var next = store.settings
                                next.agentMonitor.showDualBars = dual
                                store.saveSettings(next)
                            }
                        ))
                        .notchSwitchStyle()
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
                }
            }
        }
    }
}
