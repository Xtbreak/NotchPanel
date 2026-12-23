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
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("剪贴板")

            groupBlock("历史与交互") {
                card {
                    VStack(spacing: 10) {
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
                                width: NotchTheme.settingsDropdownWidth
                            )
                        }
                        .frame(minHeight: NotchTheme.controlHeight)

                        Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                        SettingsHintToggleRow(
                            title: "快捷粘贴",
                            hint: "开启后点击卡片直接粘贴到原应用；关闭则仅复制到剪贴板",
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
            }
        }
    }

    private var permissionsSection: some View {
        let axGranted = store.hotkeyStatus == .listening || SystemPermissionHelper.isAccessibilityGranted
        let micState = SystemPermissionHelper.microphoneState

        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader("权限")

            groupBlock("系统授权") {
                card {
                    VStack(spacing: 10) {
                        SettingsPermissionRow(
                            title: "辅助功能",
                            hint: "全局快捷键与剪贴板快捷粘贴需要此权限"
                        ) {
                            if axGranted {
                                permissionStatusBadge(granted: true, label: "已开启")
                            } else {
                                Button("打开系统设置") {
                                    Task { _ = await store.services.hotkeyService.requestAccessibilityPermission() }
                                    SystemPermissionHelper.openAccessibilitySettings()
                                    store.collapseWorkspace()
                                }
                                .buttonStyle(NotchPillButtonStyle(prominent: false))
                            }
                        }

                        Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                        SettingsPermissionRow(
                            title: "麦克风",
                            hint: "本地麦克风与双音源录音需要此权限"
                        ) {
                            if micState == .granted {
                                permissionStatusBadge(granted: true, label: "已开启")
                            } else {
                                Button(micState == .notDetermined ? "请求授权" : "打开系统设置") {
                                    Task {
                                        let granted = await SystemPermissionHelper.requestOrOpenMicrophonePermission()
                                        if !granted {
                                            store.collapseWorkspace()
                                        }
                                    }
                                }
                                .buttonStyle(NotchPillButtonStyle(prominent: false))
                            }
                        }

                        Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                        SettingsPermissionRow(
                            title: "系统音频录制",
                            hint: "采集电脑播放声音且不压低外放音量需要此权限"
                        ) {
                            Button("打开系统设置") {
                                SystemPermissionHelper.openSystemAudioSettings()
                                store.collapseWorkspace()
                            }
                            .buttonStyle(NotchPillButtonStyle(prominent: false))
                        }
                    }
                }
            }
        }
    }

    private var filesSection: some View {
        let isCustomDir = store.services.dataDirectoryService?.isCustomDirectory ?? false
        let inboxPath = store.services.todoInboxService?.inboxDirectoryURL.path
            ?? URL(fileURLWithPath: store.settings.dataDirectoryPath, isDirectory: true)
                .appendingPathComponent("todo-inbox", isDirectory: true).path

        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader("文件与数据")

            groupBlock("存储位置") {
                card {
                    VStack(spacing: 10) {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text("本地数据目录")
                                        .font(.system(size: 12.5, weight: .semibold))
                                    if isCustomDir {
                                        Text("自定义")
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(NotchTheme.controlAccent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(NotchTheme.controlAccent.opacity(0.14), in: Capsule())
                                    }
                                }
                                Text(store.settings.dataDirectoryPath)
                                    .font(.system(size: 10.5))
                                    .monospacedDigit()
                                    .foregroundStyle(NotchTheme.textTertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 8)
                            HStack(spacing: 6) {
                                Button("打开文件夹") {
                                    let url = URL(fileURLWithPath: store.settings.dataDirectoryPath, isDirectory: true)
                                    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                                    NSWorkspace.shared.open(url)
                                }
                                .buttonStyle(NotchPillButtonStyle(prominent: false))

                                Button("更换…") {
                                    chooseCustomDataDirectory()
                                }
                                .buttonStyle(NotchPillButtonStyle(prominent: false))

                                if isCustomDir {
                                    Button("恢复默认") {
                                        resetCustomDataDirectory()
                                    }
                                    .buttonStyle(NotchPillButtonStyle(prominent: false))
                                }
                            }
                        }

                        Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                        SettingsPermissionRow(
                            title: "待办收件箱",
                            hint: "将 JSON 待办放入 todo-inbox 目录，应用每 2 秒自动导入并去重"
                        ) {
                            Button("打开收件箱") {
                                let url = URL(fileURLWithPath: inboxPath, isDirectory: true)
                                try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                                NSWorkspace.shared.open(url)
                            }
                            .buttonStyle(NotchPillButtonStyle(prominent: false))
                        }
                    }
                }
            }

            groupBlock("本地数据概览") {
                card {
                    HStack(spacing: 0) {
                        dataStatCell(title: "待办", value: "\(store.todoBoard.items.count)")
                        statDivider
                        dataStatCell(title: "录音", value: "\(store.recordings.count)")
                        statDivider
                        dataStatCell(title: "笔记", value: "\(store.notes.count)")
                        statDivider
                        dataStatCell(title: "剪贴板", value: "\(store.clipboardItems.count)")
                    }
                }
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
            .fill(NotchTheme.subtleBorder)
            .frame(width: 0.5, height: 26)
    }

    private func dataStatCell(title: String, value: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 14, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(NotchTheme.textPrimary)
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(NotchTheme.textTertiary)
        }
        .frame(maxWidth: .infinity)
    }

    private func permissionStatusBadge(granted: Bool, label: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(granted ? NotchTheme.contextNormal : NotchTheme.warningAmber)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(granted ? NotchTheme.contextNormal : NotchTheme.textSecondary)
        }
        .padding(.horizontal, 11)
        .frame(height: NotchTheme.controlHeight)
        .background(
            granted ? NotchTheme.contextNormal.opacity(0.12) : Color.white.opacity(0.05),
            in: RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
        )
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(NotchTheme.textPrimary)
            .padding(.bottom, 2)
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

/// 非激活悬浮面板可用的自绘悬停气泡开关行（固定行高零位移）
private struct SettingsHintToggleRow: View {
    let title: String
    let hint: String
    @Binding var isOn: Bool

    var body: some View {
        SettingsPermissionRow(title: title, hint: hint) {
            Toggle("", isOn: $isOn)
                .notchSwitchStyle()
        }
    }
}

/// 带悬停说明气泡的权限行（同样适用于非激活面板，固定行高零位移）
private struct SettingsPermissionRow<Trailing: View>: View {
    let title: String
    let hint: String
    @ViewBuilder let trailing: () -> Trailing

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
                hoverHintBubble(hint)
            }

            Spacer(minLength: 8)

            trailing()
        }
        .frame(height: NotchTheme.controlHeight)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
    }
}

private func hoverHintBubble(_ text: String) -> some View {
    Text(text)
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
