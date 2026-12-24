import AppKit
import NotchPanelCore
import SwiftUI

enum SettingsSecondaryPage {
    case clipboard
    case permissions
    case files
}

struct SettingsMonitorAndDataSections: View {
    @Bindable var store: AppStore
    let page: SettingsSecondaryPage

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        switch page {
        case .clipboard:
            clipboardSection
        case .permissions:
            permissionsSection
        case .files:
            filesSection
        }
    }

    private var clipboardSection: some View {
        VStack(alignment: .leading, spacing: NotchSpace.sm) {
            SettingsPageHeader(title: "剪贴板")

            SettingsGroupCard("历史与交互") {
                SettingsFormRow(title: "历史保留上限") {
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
                        width: NotchTheme.settingsDropdownWidth
                    )
                }

                SettingsRowDivider()

                SettingsFormRow(
                    title: "快捷粘贴",
                    hint: "开启后点击卡片直接粘贴到原应用；关闭则仅复制到剪贴板"
                ) {
                    Toggle("", isOn: Binding(
                        get: { store.settings.clipboard.autoPasteOnSelect },
                        set: { val in
                            var next = store.settings
                            next.clipboard.autoPasteOnSelect = val
                            store.saveSettings(next)
                        }
                    ))
                    .notchSwitchStyle()
                }

                SettingsRowDivider()

                SettingsFormRow(
                    title: "忽略密码管理器内容",
                    hint: "自动跳过 1Password 等密码管理器复制的敏感内容，不记入历史"
                ) {
                    Toggle("", isOn: Binding(
                        get: { store.settings.clipboard.ignoreConcealedPasswords },
                        set: { val in
                            var next = store.settings
                            next.clipboard.ignoreConcealedPasswords = val
                            store.saveSettings(next)
                        }
                    ))
                    .notchSwitchStyle()
                }
            }
        }
    }

    private var permissionsSection: some View {
        let axGranted = store.hotkeyStatus == .listening || SystemPermissionHelper.isAccessibilityGranted
        let micState = SystemPermissionHelper.microphoneState

        return VStack(alignment: .leading, spacing: NotchSpace.sm) {
            SettingsPageHeader(title: "权限")

            SettingsGroupCard("系统授权") {
                SettingsFormRow(
                    title: "辅助功能",
                    hint: "全局快捷键与剪贴板快捷粘贴需要此权限"
                ) {
                    if axGranted {
                        NotchStatusBadge(label: "已开启", color: NotchPalette.success)
                    } else {
                        Button("打开系统设置") {
                            Task { _ = await store.services.hotkeyService.requestAccessibilityPermission() }
                            SystemPermissionHelper.openAccessibilitySettings()
                            store.collapseWorkspace()
                        }
                        .buttonStyle(NotchButtonStyle(role: .secondary))
                    }
                }

                SettingsRowDivider()

                SettingsFormRow(
                    title: "麦克风",
                    hint: "本地麦克风与双音源录音需要此权限"
                ) {
                    if micState == .granted {
                        NotchStatusBadge(label: "已开启", color: NotchPalette.success)
                    } else {
                        Button(micState == .notDetermined ? "请求授权" : "打开系统设置") {
                            Task {
                                let granted = await SystemPermissionHelper.requestOrOpenMicrophonePermission()
                                if !granted {
                                    store.collapseWorkspace()
                                }
                            }
                        }
                        .buttonStyle(NotchButtonStyle(role: .secondary))
                    }
                }

                SettingsRowDivider()

                SettingsFormRow(
                    title: "系统音频录制",
                    hint: "采集电脑播放声音且不压低外放音量需要此权限"
                ) {
                    Button("打开系统设置") {
                        SystemPermissionHelper.openSystemAudioSettings()
                        store.collapseWorkspace()
                    }
                    .buttonStyle(NotchButtonStyle(role: .secondary))
                }
            }
        }
    }

    private var filesSection: some View {
        let isCustomDir = store.services.dataDirectoryService?.isCustomDirectory ?? false
        let inboxPath = store.services.todoInboxService?.inboxDirectoryURL.path
            ?? URL(fileURLWithPath: store.settings.dataDirectoryPath, isDirectory: true)
                .appendingPathComponent("todo-inbox", isDirectory: true).path

        return VStack(alignment: .leading, spacing: NotchSpace.sm) {
            SettingsPageHeader(title: "文件与数据")

            SettingsGroupCard("存储位置") {
                HStack(spacing: NotchSpace.xs) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("本地数据目录")
                                .font(NotchType.bodyMedium)
                                .foregroundStyle(NotchPalette.textPrimary)
                            if isCustomDir {
                                Text("自定义")
                                    .font(NotchType.captionMedium)
                                    .foregroundStyle(NotchPalette.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(NotchPalette.selectedTint, in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous))
                            }
                        }
                        Text(store.settings.dataDirectoryPath)
                            .font(NotchType.captionMono)
                            .foregroundStyle(NotchPalette.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: NotchSpace.xs)

                    HStack(spacing: 6) {
                        Button("打开文件夹") {
                            let url = URL(fileURLWithPath: store.settings.dataDirectoryPath, isDirectory: true)
                            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(url)
                        }
                        .buttonStyle(NotchButtonStyle(role: .secondary))

                        Button("更换…") {
                            chooseCustomDataDirectory()
                        }
                        .buttonStyle(NotchButtonStyle(role: .secondary))

                        if isCustomDir {
                            Button("恢复默认") {
                                resetCustomDataDirectory()
                            }
                            .buttonStyle(NotchButtonStyle(role: .secondary))
                        }
                    }
                }
                .padding(.vertical, NotchSpace.xs)

                SettingsRowDivider()

                SettingsFormRow(
                    title: "待办收件箱",
                    hint: "将 JSON 待办放入 todo-inbox 目录，应用每 2 秒自动导入并去重"
                ) {
                    Button("打开收件箱") {
                        let url = URL(fileURLWithPath: inboxPath, isDirectory: true)
                        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(NotchButtonStyle(role: .secondary))
                }
            }

            SettingsGroupCard("本地数据概览") {
                HStack(spacing: 0) {
                    dataStatCell(title: "待办", value: "\(store.todoBoard.items.count)")
                    statDivider
                    dataStatCell(title: "录音", value: "\(store.recordings.count)")
                    statDivider
                    dataStatCell(title: "笔记", value: "\(store.notes.count)")
                    statDivider
                    dataStatCell(title: "剪贴板", value: "\(store.clipboardItems.count)")
                }
                .padding(.vertical, NotchSpace.sm)
            }
        }
    }

    private func chooseCustomDataDirectory() {
        guard let dirService = store.services.dataDirectoryService else { return }
        let panel = NSOpenPanel()
        panel.title = "选择 NotchPanel 数据目录"
        panel.prompt = "迁移并切换"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: store.settings.dataDirectoryPath, isDirectory: true)
        guard panel.runModal() == .OK, let picked = panel.url else { return }

        Task { @MainActor in
            do {
                let target = try await dirService.switchDirectory(to: picked, migrateExisting: true)
                var next = store.settings
                next.dataDirectoryPath = target.path
                store.settings = next
                promptRelaunchAfterDirectoryChange(newPath: target.path)
            } catch {
                store.showNotice("切换目录失败：\(error.localizedDescription)")
            }
        }
    }

    private func resetCustomDataDirectory() {
        guard let dirService = store.services.dataDirectoryService else { return }
        Task { @MainActor in
            do {
                let target = try await dirService.resetToDefault(migrateExisting: true)
                var next = store.settings
                next.dataDirectoryPath = target.path
                store.settings = next
                promptRelaunchAfterDirectoryChange(newPath: target.path)
            } catch {
                store.showNotice("恢复默认目录失败：\(error.localizedDescription)")
            }
        }
    }

    private func promptRelaunchAfterDirectoryChange(newPath: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "数据目录已切换"
        alert.informativeText = "已将数据迁移至：\n\(newPath)\n\n重启 NotchPanel 后立即生效。"
        alert.addButton(withTitle: "立即重启")
        alert.addButton(withTitle: "稍后")
        if alert.runModal() == .alertFirstButtonReturn {
            let bundleURL = Bundle.main.bundleURL
            if bundleURL.pathExtension == "app" {
                let config = NSWorkspace.OpenConfiguration()
                config.createsNewApplicationInstance = true
                NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { _, _ in
                    Task { @MainActor in NSApp.terminate(nil) }
                }
            } else {
                store.showNotice("目录已更新，请重新启动应用")
            }
        } else {
            store.showNotice("数据目录已更新，下次启动生效")
        }
    }

    private var statDivider: some View {
        Rectangle()
            .fill(NotchPalette.separatorColor(for: contrast))
            .frame(width: 0.5, height: 26)
    }

    private func dataStatCell(title: String, value: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(NotchType.title)
                .monospacedDigit()
                .foregroundStyle(NotchPalette.textPrimary)
            Text(title)
                .font(NotchType.caption)
                .foregroundStyle(NotchPalette.textTertiary)
        }
        .frame(maxWidth: .infinity)
    }
}
