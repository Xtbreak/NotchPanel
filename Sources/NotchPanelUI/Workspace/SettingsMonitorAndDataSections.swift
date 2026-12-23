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

                    SettingsHintToggleRow(
                        title: "快捷粘贴",
                        hint: "开启后点击卡片直接粘贴到原应用；关闭则仅复制到剪贴板",
                        tint: NotchTheme.contextNormal,
                        isOn: Binding(
                            get: { store.settings.clipboard.autoPasteOnSelect },
                            set: { val in
                                var next = store.settings
                                next.clipboard.autoPasteOnSelect = val
                                store.saveSettings(next)
                            }
                        )
                    )

                    Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                    SettingsHintToggleRow(
                        title: "忽略密码管理器内容",
                        hint: "自动跳过 1Password 等密码管理器复制的敏感内容，不记入历史",
                        isOn: Binding(
                            get: { store.settings.clipboard.ignoreConcealedPasswords },
                            set: { val in
                                var next = store.settings
                                next.clipboard.ignoreConcealedPasswords = val
                                store.saveSettings(next)
                            }
                        )
                    )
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

/// 非激活悬浮面板可用的原生悬停提示行：不依赖系统 .help()，悬停整行即在标签旁浮现深色说明气泡且零位移
private struct SettingsHintToggleRow: View {
    let title: String
    let hint: String
    var tint: Color? = nil
    @Binding var isOn: Bool

    @ViewState private var isHovering = false

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(NotchTheme.textPrimary)

                Image(systemName: "info.circle")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isHovering ? NotchTheme.textSecondary : NotchTheme.textTertiary.opacity(0.75))
            }
            .fixedSize(horizontal: true, vertical: false)

            if isHovering {
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundStyle(NotchTheme.textPrimary.opacity(0.92))
                    .lineLimit(1)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 3.5)
                    .background(NotchTheme.popoverGraphite.opacity(0.98), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(NotchTheme.hairlineBorder, lineWidth: 0.65)
                    )
                    .shadow(color: Color.black.opacity(0.32), radius: 6, x: 0, y: 2)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .leading)))
                    .allowsHitTesting(false)
            }

            Spacer(minLength: 8)

            if let tint {
                Toggle("", isOn: $isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(tint)
            } else {
                Toggle("", isOn: $isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
        .frame(height: 22)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
    }
}
