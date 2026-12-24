import AppKit
import NotchPanelCore
import SwiftUI

struct SettingsAgentMonitorSection: View {
    @Bindable var store: AppStore

    var body: some View {
        let monitor = store.settings.agentMonitor
        let enabledQuota = monitor.enabledQuotaSources
        let slots = store.quotaBarSlots

        VStack(alignment: .leading, spacing: 12) {
            Text("AI 监控")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(NotchTheme.textPrimary)
                .padding(.bottom, 2)

            groupBlock("基础") {
                card {
                    VStack(spacing: 10) {
                        HStack {
                            Text("启用 AI 监控")
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer()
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
                        .frame(minHeight: NotchTheme.controlHeight)

                        Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                        HStack {
                            Text("悬停刘海显示详情")
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer()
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
                        .frame(minHeight: NotchTheme.controlHeight)
                    }
                }
            }

            groupBlock("监控来源") {
                card {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("本地连接状态")
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer()
                            Button {
                                Task { await store.refreshAgentConnectionStatus() }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text(store.isRefreshingAgentStatus ? "检测中" : "重新检测")
                                }
                            }
                            .buttonStyle(NotchPillButtonStyle(prominent: false))
                            .disabled(!monitor.enabled || store.isRefreshingAgentStatus)
                        }
                        .frame(minHeight: NotchTheme.controlHeight)

                        Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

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

                        Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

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

                        Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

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

                        Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                        SettingsPaceSpreadRow(
                            isOn: Binding(
                                get: { monitor.isPaceSpreadEnabled },
                                set: { enabled in
                                    var next = store.settings
                                    next.agentMonitor.setAllPaceSpread(enabled)
                                    store.saveSettings(next)
                                }
                            )
                        )
                    }
                    .disabled(!monitor.enabled)
                    .opacity(monitor.enabled ? 1 : 0.45)
                }
            }

            groupBlock("刘海显示") {
                card {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("刘海额度环")
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer()
                            if !slots.isEmpty {
                                SettingsRingVisualLegend(store: store, slots: slots)
                            }
                        }
                        .frame(minHeight: NotchTheme.controlHeight)

                        SettingsQuotaTierLegendRow()

                        if enabledQuota.count >= 2 {
                            Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                            HStack {
                                Text("双环同时显示")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Spacer()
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
                            .frame(minHeight: NotchTheme.controlHeight)

                            Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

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
                    .disabled(!monitor.enabled)
                    .opacity(monitor.enabled ? 1 : 0.45)
                }
            }
        }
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

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
    }
}
