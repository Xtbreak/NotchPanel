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
            sectionHeader("AI 状态监控与刘海竖条", subtitle: "内核事件驱动监听，关闭开关后立即释放文件监听资源")

            card {
                VStack(spacing: 10) {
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

                    Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("悬停刘海显示 AI 详情气泡")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("鼠标移到刘海条上时弹出活跃会话、额度与上下文详情，关闭后仅点击展开查看")
                                .font(.system(size: 11))
                                .foregroundStyle(NotchTheme.textSecondary)
                        }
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
                    Text("监控来源开关")
                        .font(.system(size: 12.5, weight: .semibold))

                    sourceRow("Codex", subtitle: "解析本机会话上下文、5 小时与周额度、轮次完成", isOn: Binding(
                        get: { store.settings.agentMonitor.codexEnabled },
                        set: { val in
                            var next = store.settings
                            next.agentMonitor.codexEnabled = val
                            store.saveSettings(next)
                        }
                    ))

                    Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                    sourceRow("Claude Code", subtitle: "监听本地会话日志与状态栏额度上报", isOn: Binding(
                        get: { store.settings.agentMonitor.claudeEnabled },
                        set: { val in
                            var next = store.settings
                            next.agentMonitor.claudeEnabled = val
                            store.saveSettings(next)
                        }
                    ))

                    Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                    sourceRow("Antigravity（反重力）", subtitle: "只读监听本地对话日志估算上下文并检测回复完成闪烁", isOn: Binding(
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
                    VStack(alignment: .leading, spacing: 2) {
                        Text("刘海竖条展示来源")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("悬停刘海始终可查看所有活跃会话明细")
                            .font(.system(size: 11))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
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
            sectionHeader("剪贴板与数据目录", subtitle: "业务数据存入系统 SQLite，API 密钥存入系统 Keychain")

            card {
                VStack(spacing: 9) {
                    HStack {
                        Text("剪贴板历史保留上限")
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
                        VStack(alignment: .leading, spacing: 2) {
                            Text("点击卡片直接粘贴到原应用")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("开启后点击卡片自动收起并粘贴；关闭后点击仅复制到剪贴板")
                                .font(.system(size: 11))
                                .foregroundStyle(NotchTheme.textSecondary)
                        }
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

    private func sectionHeader(_ title: String, subtitle: String) -> some View {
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

    private func sourceRow(_ title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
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

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
    }
}
