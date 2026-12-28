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
    @ViewState private var isChangingDirectory = false
    @ViewState private var requestingMicrophone = false
    @ViewState private var microphoneState: PermissionGrantState = .notDetermined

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
                SettingsFormRow("历史记录上限", hint: "超过上限时，优先保留置顶记录。") {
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
                    .accessibilityLabel("历史记录上限")
                    .accessibilityValue("\(store.settings.clipboard.maxItems) 条")
                }

                SettingsRowDivider()

                SettingsFormRow("快捷粘贴",
                    hint: "点击卡片时粘贴到原应用。关闭后只复制。"
                ) {
                    SettingsSwitch(title: "快捷粘贴", isOn: Binding(
                        get: { store.settings.clipboard.autoPasteOnSelect },
                        set: { val in
                            var next = store.settings
                            next.clipboard.autoPasteOnSelect = val
                            store.saveSettings(next)
                        }
                    ))
                }

                SettingsRowDivider()

                SettingsFormRow("忽略密码管理器内容",
                    subtitle: passwordFilterPending ? passwordFilterDescription : nil,
                    hint: passwordFilterPending ? nil : passwordFilterDescription
                ) {
                    SettingsSwitch(title: "忽略密码管理器内容", isOn: Binding(
                        get: { store.settings.clipboard.ignoreConcealedPasswords },
                        set: { val in
                            var next = store.settings
                            next.clipboard.ignoreConcealedPasswords = val
                            store.saveSettings(next)
                        }
                    ))
                }
            }
        }
    }

    private var passwordFilterPending: Bool {
        guard let initial = store.initialIgnoreConcealedPasswords else { return false }
        return initial != store.settings.clipboard.ignoreConcealedPasswords
    }

    private var passwordFilterDescription: String {
        if passwordFilterPending {
            return store.settings.clipboard.ignoreConcealedPasswords
                ? "重启后开始过滤。当前仍会记录密码管理器标记的内容。"
                : "重启后停止过滤。当前仍会跳过密码管理器标记的内容。"
        }
        return "跳过 1Password 等密码管理器标记为敏感的内容。"
    }

    private func permissionBadge(_ label: String) -> some View {
        NotchStatusBadge(label: label, color: NotchPalette.success, textColor: NotchPalette.success)
    }

    private var permissionsSection: some View {
        let axGranted = SystemPermissionHelper.isAccessibilityGranted
        let micState = microphoneState

        return VStack(alignment: .leading, spacing: NotchSpace.sm) {
            SettingsPageHeader(title: "权限")

            SettingsGroupCard("系统授权") {
                SettingsFormRow("辅助功能",
                    hint: "允许将剪贴板内容粘贴到原应用。"
                ) {
                    if axGranted {
                        permissionBadge("已开启")
                    } else {
                        Button("打开系统设置") {
                            SystemPermissionHelper.openAccessibilitySettings()
                            store.collapseWorkspace()
                        }
                        .buttonStyle(NotchButtonStyle(role: .secondary))
                        .accessibilityLabel("打开辅助功能设置")
                    }
                }

                SettingsRowDivider()

                SettingsFormRow("输入监控", hint: "全局快捷键可通过输入监控或辅助功能监听。") {
                    if axGranted {
                        permissionBadge("可通过辅助功能监听")
                    } else if SystemPermissionHelper.isInputMonitoringGranted {
                        permissionBadge("已开启")
                    } else {
                        Button("打开系统设置") {
                            SystemPermissionHelper.openInputMonitoringSettings()
                            store.collapseWorkspace()
                        }
                        .buttonStyle(NotchButtonStyle(role: .secondary))
                        .accessibilityLabel("打开输入监控设置")
                    }
                }

                SettingsRowDivider()

                SettingsFormRow("麦克风",
                    hint: "用于麦克风录音和双音源录音。"
                ) {
                    if micState == .granted {
                        permissionBadge("已开启")
                    } else {
                        Button(micState == .notDetermined ? "请求授权" : "打开系统设置") {
                            requestingMicrophone = true
                            Task {
                                defer { requestingMicrophone = false }
                                let granted = await SystemPermissionHelper.requestOrOpenMicrophonePermission()
                                microphoneState = SystemPermissionHelper.microphoneState
                                if !granted {
                                    store.collapseWorkspace()
                                }
                            }
                        }
                        .buttonStyle(NotchButtonStyle(role: .secondary))
                        .disabled(requestingMicrophone)
                        .accessibilityLabel(micState == .notDetermined ? "请求麦克风授权" : "打开麦克风设置")
                    }
                }

                SettingsRowDivider()

                SettingsFormRow("系统音频录制",
                    hint: "用于录制此 Mac 播放的声音。"
                ) {
                    Button("打开系统设置") {
                        SystemPermissionHelper.openSystemAudioSettings()
                        store.collapseWorkspace()
                    }
                    .buttonStyle(NotchButtonStyle(role: .secondary))
                    .accessibilityLabel("打开系统音频录制设置")
                }
            }
        }
        .onChange(of: store.isWorkspaceExpanded, initial: true) { _, expanded in
            if expanded { microphoneState = SystemPermissionHelper.microphoneState }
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
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: NotchSpace.xs) {
                            Text("本地数据目录")
                                .font(NotchType.bodyMedium)
                                .foregroundStyle(NotchPalette.textPrimary)
                            if isChangingDirectory {
                                NotchStatusBadge(label: "迁移中", color: NotchPalette.warning)
                            } else if isCustomDir {
                                NotchStatusBadge(label: "自定义", color: NotchPalette.accent)
                            }
                        }
                        Text(store.settings.dataDirectoryPath)
                            .font(NotchType.captionMono)
                            .foregroundStyle(NotchPalette.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .help(store.settings.dataDirectoryPath)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: NotchSpace.xs) {
                        Button("打开文件夹") {
                            openFolder(URL(fileURLWithPath: store.settings.dataDirectoryPath, isDirectory: true))
                        }
                        if isCustomDir {
                            Button("恢复默认", action: resetCustomDataDirectory)
                        }
                        Button("更换…", action: chooseCustomDataDirectory)
                            .disabled(store.services.dataDirectoryService == nil)
                    }
                    .buttonStyle(NotchButtonStyle(role: .secondary, compact: true))
                    .fixedSize()
                    .disabled(isChangingDirectory)
                }
                .padding(.vertical, NotchSpace.xs)

                SettingsRowDivider()

                SettingsFormRow("待办收件箱",
                    hint: "每 2 秒从 todo-inbox 自动导入 JSON 文件并去重。"
                ) {
                    Button("打开收件箱") {
                        openFolder(URL(fileURLWithPath: inboxPath, isDirectory: true))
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

    private func openFolder(_ url: URL) {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            if !NSWorkspace.shared.open(url) { store.showNotice("无法打开文件夹") }
        } catch {
            store.showNotice("无法访问文件夹，请检查目录权限")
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

        isChangingDirectory = true
        Task { @MainActor in
            defer { isChangingDirectory = false }
            guard await store.prepareDirectoryChange() else { return }
            do {
                let target = try await dirService.switchDirectory(to: picked, migrateExisting: true)
                var next = store.settings
                next.dataDirectoryPath = target.path
                store.settings = next
                await promptRelaunchAfterDirectoryChange(newPath: target.path)
            } catch {
                await store.finishDirectoryChange()
                store.showNotice("切换目录失败：\(error.localizedDescription)")
            }
        }
    }

    private func resetCustomDataDirectory() {
        guard let dirService = store.services.dataDirectoryService else { return }
        isChangingDirectory = true
        Task { @MainActor in
            defer { isChangingDirectory = false }
            guard await store.prepareDirectoryChange() else { return }
            do {
                let target = try await dirService.resetToDefault(migrateExisting: true)
                var next = store.settings
                next.dataDirectoryPath = target.path
                store.settings = next
                await promptRelaunchAfterDirectoryChange(newPath: target.path)
            } catch {
                await store.finishDirectoryChange()
                store.showNotice("恢复默认目录失败：\(error.localizedDescription)")
            }
        }
    }

    private func promptRelaunchAfterDirectoryChange(newPath: String) async {
        store.writes.pendingRelaunch = true
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "重启后使用新目录"
        alert.informativeText = "\(newPath)\n\n重启前的新增内容仍会保存在原目录。"
        alert.addButton(withTitle: "立即重启")
        alert.addButton(withTitle: "稍后")
        if alert.runModal() == .alertFirstButtonReturn {
            let bundleURL = Bundle.main.bundleURL
            if bundleURL.pathExtension == "app" {
                let config = NSWorkspace.OpenConfiguration()
                config.createsNewApplicationInstance = true
                NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { app, error in
                    let opened = app != nil && error == nil
                    Task { @MainActor in
                        await store.finishDirectoryChange(relaunching: opened)
                        if opened { NSApp.terminate(nil) }
                        else { store.showNotice("未能重启，请手动重新打开应用") }
                    }
                }
            } else {
                await store.finishDirectoryChange()
                store.showNotice("目录已更新，请重新启动应用")
            }
        } else {
            await store.finishDirectoryChange()
            store.showNotice("数据目录已更新，下次启动生效")
        }
    }

    private var statDivider: some View {
        Rectangle()
            .fill(NotchPalette.separatorColor(for: contrast))
            .frame(width: contrast == .increased ? 1 : 0.5, height: 30)
            .accessibilityHidden(true)
    }

    private func dataStatCell(title: String, value: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(NotchType.title)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(NotchPalette.textPrimary)
            Text(title)
                .font(NotchType.callout)
                .foregroundStyle(NotchPalette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}
