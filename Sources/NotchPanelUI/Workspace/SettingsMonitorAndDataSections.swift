import AppKit
import NotchPanelCore
import SwiftUI

struct SettingsMonitorAndDataSections: View {
    @Bindable var store: AppStore
    let showMonitor: Bool

    var body: some View {
        if showMonitor {
            agentMonitorSection
        } else {
            clipboardDataSection
        }
    }

    private var agentMonitorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("AI 监控")

            card {
                VStack(spacing: 10) {
                    HStack {
                        Text("启用 AI 监控")
                            .font(.system(size: 12.5, weight: .semibold))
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

                    Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                    HStack {
                        Text("悬停刘海显示详情")
                            .font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { store.settings.agentMonitor.hoverPopoverEnabled },
                            set: { enabled in
                                var next = store.settings
                                next.agentMonitor.hoverPopoverEnabled = enabled
                                store.saveSettings(next)
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                }
            }

            card {
                VStack(alignment: .leading, spacing: 9) {
                    Text("监控来源")
                        .font(.system(size: 12.5, weight: .semibold))

                    sourceRow("Codex", isOn: Binding(
                        get: { store.settings.agentMonitor.codexEnabled },
                        set: { val in
                            var next = store.settings
                            next.agentMonitor.codexEnabled = val
                            store.saveSettings(next)
                        }
                    ))

                    Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                    sourceRow("Claude Code", isOn: Binding(
                        get: { store.settings.agentMonitor.claudeEnabled },
                        set: { val in
                            var next = store.settings
                            next.agentMonitor.claudeEnabled = val
                            store.saveSettings(next)
                        }
                    ))

                    Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                    sourceRow("Antigravity", isOn: Binding(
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

            card {
                HStack {
                    Text("刘海竖条展示来源")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    NotchDropdownPicker(
                        options: AgentBarDisplayPreference.allCases.map {
                            NotchDropdownOption(value: $0, title: $0.displayName)
                        },
                        selection: Binding(
                            get: { store.settings.agentMonitor.barDisplayPreference },
                            set: { pref in
                                var next = store.settings
                                next.agentMonitor.barDisplayPreference = pref
                                store.saveSettings(next)
                            }
                        ),
                        width: 176,
                        isDisabled: !store.settings.agentMonitor.enabled
                    )
                }
            }
        }
    }

    private var clipboardDataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("剪贴板与数据")

            card {
                VStack(spacing: 9) {
                    HStack {
                        Text("历史保留上限")
                            .font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                        NotchDropdownPicker(
                            options: [50, 100, 200, 500].map {
                                NotchDropdownOption(value: $0, title: "\($0) 条")
                            },
                            selection: Binding(
                                get: { store.settings.clipboard.maxItems },
                                set: { cap in
                                    var next = store.settings
                                    next.clipboard.maxItems = cap
                                    store.saveSettings(next)
                                }
                            ),
                            width: 116
                        )
                    }

                    Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                    HStack {
                        Text("点击卡片直接粘贴")
                            .font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { store.settings.clipboard.autoPasteOnSelect },
                            set: { val in
                                var next = store.settings
                                next.clipboard.autoPasteOnSelect = val
                                store.saveSettings(next)
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(NotchTheme.contextNormal)
                    }

                    Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                    HStack {
                        Text("忽略密码管理器内容")
                            .font(.system(size: 12.5, weight: .semibold))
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

            card {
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

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(NotchTheme.textPrimary)
            .padding(.bottom, 2)
    }

    private func sourceRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12, weight: .medium))
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
    }
}
