import AppKit
import NotchPanelCore
import SwiftUI

struct SettingsMonitorAndDataSections: View {
    @Bindable var store: AppStore
    let showMonitor: Bool

    var body: some View {
        if showMonitor {
            SettingsAgentMonitorSection(store: store)
        } else {
            clipboardDataSection
        }
    }

    private var clipboardDataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("剪贴板与数据")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(NotchTheme.textPrimary)
                .padding(.bottom, 2)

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
                        Text("快捷粘贴")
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
                    .contentShape(Rectangle())
                    .help("开启：点击剪贴板卡片自动粘贴到原应用；关闭：点击仅复制到剪贴板")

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

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
    }
}
