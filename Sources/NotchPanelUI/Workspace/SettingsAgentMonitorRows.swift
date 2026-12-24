import AppKit
import NotchPanelCore
import SwiftUI

struct SettingsAgentSourceRow: View {
    @Bindable var store: AppStore
    let source: AgentSource
    @Binding var isOn: Bool

    private static let claudeStatuslineCommand =
        #"/bin/sh -c 'payload="$(cat)"; printf "%s" "$payload" | curl -sS -m 1 -X POST -H "Content-Type: application/json" --data-binary @- http://127.0.0.1:43821/usage/claude >/dev/null 2>&1 &'"#

    private static let antigravityStatuslineCommand =
        #"/bin/sh -c 'payload="$(cat)"; printf "%s" "$payload" | curl -sS -m 1 -X POST -H "Content-Type: application/json" --data-binary @- http://127.0.0.1:43821/usage/antigravity >/dev/null 2>&1 &'"#

    var body: some View {
        let status = store.agentSnapshot.status(for: source)
            ?? AgentSourceConnectionStatus(
                source: source,
                state: isOn ? .waitingSession : .disabled,
                summary: isOn ? "检测中" : "未启用"
            )
        let color = NotchTheme.connectionColor(for: status.state)
        let isRefreshing = store.refreshingQuotaSources.contains(source)
        let displaySummary: String = {
            if status.state == .connected, let used = status.latestQuotaPercent {
                let remaining = Int(max(0, min(100, 100 - used)).rounded())
                return "已连接 · 剩 \(remaining)%"
            }
            return status.summary
        }()

        HStack(spacing: 8) {
            Text(source.displayName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(NotchTheme.textPrimary)

            HStack(spacing: 4) {
                Circle()
                    .fill(color)
                    .frame(width: 5.5, height: 5.5)
                Text(displaySummary)
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(color.opacity(0.11), in: Capsule())

            Spacer(minLength: 6)

            if let command = forwardCommandToOffer(status: status) {
                Button("复制上报命令") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                    store.showNotice("已复制 \(source.displayName) 状态栏上报命令")
                }
                .buttonStyle(NotchPillButtonStyle(prominent: false))
                .help("复制到 \(source.displayName) 的状态栏钩子以被动上报最新额度")
            }

            if isOn {
                let currentPace = store.settings.agentMonitor.pace(for: source)
                NotchDropdownPicker(
                    options: QuotaRefreshInterval.allCases.map {
                        NotchDropdownOption(value: $0, title: $0.displayName)
                    },
                    selection: Binding(
                        get: { currentPace.every },
                        set: { newInterval in
                            var next = store.settings
                            var updatedPace = next.agentMonitor.pace(for: source)
                            let wasManual = updatedPace.every == .manual
                            updatedPace.every = newInterval
                            next.agentMonitor.setPace(updatedPace, for: source)
                            store.saveSettings(next)
                            if source == .antigravity && wasManual && newInterval != .manual {
                                store.showNotice("Antigravity 已开启定时刷新（注意：可能干扰终端中正在运行的 agy 会话）")
                            }
                        }
                    ),
                    width: 86
                )
                .help(paceTooltip)

                Button {
                    Task { await store.refreshQuota(for: source) }
                } label: {
                    Group {
                        if isRefreshing {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.65)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                    }
                    .frame(width: 12, height: 12)
                }
                .buttonStyle(NotchPillButtonStyle(prominent: false))
                .disabled(isRefreshing)
                .help(refreshTooltip)
            }

            Toggle("", isOn: $isOn)
                .notchSwitchStyle()
        }
        .frame(minHeight: NotchTheme.controlHeight)
    }

    private func forwardCommandToOffer(status: AgentSourceConnectionStatus) -> String? {
        guard isOn, status.state == .waitingQuota, !status.statuslineConfigured else { return nil }
        switch source {
        case .claude: return Self.claudeStatuslineCommand
        case .antigravity: return Self.antigravityStatuslineCommand
        case .codex: return nil
        }
    }

    private var paceTooltip: String {
        switch source {
        case .codex:
            return "自动刷新节拍：默认 3 分钟（对话运行中缩至 2/3，并叠加随机延后抖动）"
        case .claude:
            return "自动刷新节拍：默认 3 分钟（60 秒内直接复用 ~/.claude.json 缓存）"
        case .antigravity:
            return "默认仅手动刷新（官方不建议后台定时跑 /usage，且新起 agy 可能影响终端活跃会话）"
        }
    }

    private var refreshTooltip: String {
        switch source {
        case .codex:
            return "立即调用官方 codex app-server 刷新额度"
        case .claude:
            return "优先读取 ~/.claude.json 缓存，过期时调用官方 claude 引擎刷新额度"
        case .antigravity:
            return "立即调用官方 agy /usage 刷新额度并缓存"
        }
    }
}

struct SettingsPaceSpreadRow: View {
    @Binding var isOn: Bool
    @ViewState private var isHovering = false

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Text("随机延后抖动")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(NotchTheme.textPrimary)

                Image(systemName: "info.circle")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isHovering ? NotchTheme.textSecondary : NotchTheme.textTertiary.opacity(0.75))
            }
            .fixedSize(horizontal: true, vertical: false)

            if isHovering {
                Text("只向后随机推迟（3 分钟档延后 0–60 秒），对话运行中自动缩至 2/3 间隔")
                    .font(.system(size: 10.5))
                    .foregroundStyle(NotchTheme.textPrimary.opacity(0.92))
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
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

            Toggle("", isOn: $isOn)
                .notchSwitchStyle()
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

struct SettingsQuotaTierLegendRow: View {
    var body: some View {
        HStack(spacing: 12) {
            tierChip(label: "≥75%", color: NotchTheme.quotaFull)
            tierChip(label: "50–74%", color: NotchTheme.quotaSufficient)
            tierChip(label: "20–49%", color: NotchTheme.quotaModerate)
            tierChip(label: "<20%", color: NotchTheme.quotaLow)
            Spacer()
        }
    }

    private func tierChip(label: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle()
                .stroke(color, lineWidth: 1.9)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(NotchTheme.textTertiary)
        }
    }
}

struct SettingsRingVisualLegend: View {
    @Bindable var store: AppStore
    let slots: [AgentQuotaBarSlot]

    var body: some View {
        HStack(spacing: 8) {
            Button {
                if let first = slots.first {
                    store.triggerTestBarBlink(for: first.source)
                }
            } label: {
                ZStack {
                    if slots.count == 1, let single = slots.first {
                        miniRing(remainingPercent: single.remainingPercent, diameter: 12, lineWidth: 2.4)
                    } else if slots.count >= 2 {
                        miniRing(remainingPercent: slots[0].remainingPercent, diameter: 15, lineWidth: 2.0)
                        miniRing(remainingPercent: slots[1].remainingPercent, diameter: 9.2, lineWidth: 1.9)
                    }
                    Circle()
                        .fill(NotchTheme.recordingAmber.opacity(0.75))
                        .frame(width: 3.6, height: 3.6)
                }
                .frame(width: 20, height: 20)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("点击预览 2 秒闪烁")

            if slots.count > 1 {
                ForEach(slots) { slot in
                    let label = "\(slot.position.shortLabel)：\(slot.source.displayName)"
                    let dotColor = slot.remainingPercent.map { NotchTheme.quotaColor(remainingPercent: $0) } ?? NotchTheme.textTertiary
                    Button {
                        store.triggerTestBarBlink(for: slot.source)
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(dotColor)
                                .frame(width: 5.5, height: 5.5)
                            Text(label)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(NotchTheme.textPrimary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.05), in: Capsule())
                        .overlay(Capsule().strokeBorder(NotchTheme.subtleBorder, lineWidth: 0.6))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("点击预览\(label) 2 秒闪烁")
                }
            }
        }
    }

    @ViewBuilder
    private func miniRing(remainingPercent: Double?, diameter: CGFloat, lineWidth: CGFloat) -> some View {
        let color = remainingPercent.map { NotchTheme.quotaColor(remainingPercent: $0) } ?? Color.white.opacity(0.36)
        Circle()
            .stroke(color, lineWidth: lineWidth)
            .frame(width: diameter, height: diameter)
    }
}

struct SettingsDualRingAssignmentRow: View {
    @Bindable var store: AppStore
    let monitor: AgentMonitorSettings
    let enabledSources: [AgentSource]

    var body: some View {
        let resolvedOuter = enabledSources.contains(monitor.leftBarSource) ? monitor.leftBarSource : enabledSources[0]
        let resolvedInner: AgentSource = {
            if enabledSources.contains(monitor.rightBarSource) && monitor.rightBarSource != resolvedOuter {
                return monitor.rightBarSource
            }
            return enabledSources.first(where: { $0 != resolvedOuter }) ?? enabledSources[1]
        }()
        let options = enabledSources.map {
            NotchDropdownOption(value: $0, title: $0.displayName)
        }

        HStack(spacing: 8) {
            Text("外环")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(NotchTheme.textSecondary)

            NotchDropdownPicker(
                options: options,
                selection: Binding(
                    get: { resolvedOuter },
                    set: { newOuter in
                        var next = store.settings
                        if newOuter == resolvedInner {
                            next.agentMonitor.rightBarSource = resolvedOuter
                        } else {
                            next.agentMonitor.rightBarSource = resolvedInner
                        }
                        next.agentMonitor.leftBarSource = newOuter
                        store.saveSettings(next)
                    }
                ),
                width: NotchTheme.settingsCompactDropdownWidth
            )

            Button {
                var next = store.settings
                next.agentMonitor.leftBarSource = resolvedInner
                next.agentMonitor.rightBarSource = resolvedOuter
                store.saveSettings(next)
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 10.5, weight: .semibold))
            }
            .buttonStyle(NotchPillButtonStyle(prominent: false))
            .help("互换外环与内环")

            Spacer()

            Text("内环")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(NotchTheme.textSecondary)

            NotchDropdownPicker(
                options: options,
                selection: Binding(
                    get: { resolvedInner },
                    set: { newInner in
                        var next = store.settings
                        if newInner == resolvedOuter {
                            next.agentMonitor.leftBarSource = resolvedInner
                        } else {
                            next.agentMonitor.leftBarSource = resolvedOuter
                        }
                        next.agentMonitor.rightBarSource = newInner
                        store.saveSettings(next)
                    }
                ),
                width: NotchTheme.settingsCompactDropdownWidth
            )
        }
        .frame(minHeight: NotchTheme.controlHeight)
    }
}

struct SettingsSingleRingPickerRow: View {
    @Bindable var store: AppStore
    let monitor: AgentMonitorSettings
    let enabledSources: [AgentSource]

    var body: some View {
        let singleOptions: [NotchDropdownOption<AgentBarDisplayPreference>] = {
            var list: [NotchDropdownOption<AgentBarDisplayPreference>] = [
                NotchDropdownOption(value: .autoLatest, title: "跟随最近活跃")
            ]
            if enabledSources.contains(.codex) {
                list.append(NotchDropdownOption(value: .codex, title: "仅显示 Codex"))
            }
            if enabledSources.contains(.claude) {
                list.append(NotchDropdownOption(value: .claude, title: "仅显示 Claude Code"))
            }
            if enabledSources.contains(.antigravity) {
                list.append(NotchDropdownOption(value: .antigravity, title: "仅显示 Antigravity"))
            }
            return list
        }()

        let currentSelection: AgentBarDisplayPreference = {
            if singleOptions.contains(where: { $0.value == monitor.barDisplayPreference }) {
                return monitor.barDisplayPreference
            }
            return .autoLatest
        }()

        HStack {
            Text("显示来源")
                .font(.system(size: 12.5, weight: .semibold))
            Spacer()
            NotchDropdownPicker(
                options: singleOptions,
                selection: Binding(
                    get: { currentSelection },
                    set: { pref in
                        var next = store.settings
                        next.agentMonitor.barDisplayPreference = pref
                        store.saveSettings(next)
                    }
                ),
                width: NotchTheme.settingsDropdownWidth
            )
        }
        .frame(minHeight: NotchTheme.controlHeight)
    }
}
