import AppKit
import NotchPanelCore
import SwiftUI

struct SettingsAgentSourceRow: View {
    @Bindable var store: AppStore
    let source: AgentSource
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var isEnabled

    private static let claudeStatuslineCommand =
        #"/bin/sh -c 'payload="$(cat)"; printf "%s" "$payload" | curl -sS -m 1 -X POST -H "Content-Type: application/json" --data-binary @- http://127.0.0.1:43821/usage/claude >/dev/null 2>&1 &'"#

    private static let antigravityStatuslineCommand =
        #"/bin/sh -c 'payload="$(cat)"; printf "%s" "$payload" | curl -sS -m 1 -X POST -H "Content-Type: application/json" --data-binary @- http://127.0.0.1:43821/usage/antigravity >/dev/null 2>&1 &'"#

    var body: some View {
        let rawStatus = store.agentSnapshot.status(for: source)
            ?? AgentSourceConnectionStatus(
                source: source,
                state: isOn ? .waitingSession : .disabled,
                summary: isOn ? "检测中" : "已关闭"
            )
        // 明确区分开关状态与底层连接状态，避免开关已开启却仍显示“未启用”的矛盾
        let effectiveState: AgentConnectionState = {
            if !isEnabled || !isOn { return .disabled }
            if rawStatus.state == .disabled { return .waitingQuota }
            return rawStatus.state
        }()
        let color = NotchTheme.connectionColor(for: effectiveState)
        let isRefreshing = store.refreshingQuotaSources.contains(source)
        let displaySummary: String = {
            if !isEnabled { return "监控已关闭" }
            if !isOn { return "已关闭" }
            if rawStatus.state == .disabled {
                return store.settings.agentMonitor.pace(for: source).every == .manual ? "已开启 · 手动刷新" : "待刷新"
            }
            if rawStatus.state == .connected, let used = rawStatus.latestQuotaPercent, used.isFinite {
                let remaining = Int(max(0, min(100, 100 - used)).rounded())
                return "已连接 · 剩余 \(remaining)%"
            }
            return rawStatus.summary
        }()
        HStack(spacing: NotchSpace.xs) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: NotchSpace.xs) {
                    Text(source.displayName).font(NotchType.bodyMedium)
                    NotchStatusBadge(label: displaySummary, color: color, textColor: color)
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 3) {
                    Text(source.displayName)
                        .font(NotchType.bodyMedium)
                        .foregroundStyle(isEnabled ? NotchPalette.textPrimary : NotchPalette.textSecondary)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Circle()
                            .fill(color)
                            .frame(width: 6, height: 6)
                            .alignmentGuide(.firstTextBaseline) { $0.height + 1 }
                            .accessibilityHidden(true)
                        Text(displaySummary)
                            .font(NotchType.captionMedium)
                            .monospacedDigit()
                            .foregroundStyle(NotchPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 6)

            if isEnabled, let command = forwardCommandToOffer(status: rawStatus) {
                Button("复制上报命令") {
                    NSPasteboard.general.clearContents()
                    let copied = NSPasteboard.general.setString(command, forType: .string)
                    store.showNotice(copied ? "已复制 \(source.displayName) 状态栏上报命令" : "复制失败，请重试")
                }
                .buttonStyle(NotchButtonStyle(role: .secondary, compact: true))
                .fixedSize()
                .accessibilityLabel("复制 \(source.displayName) 上报命令")
                .notchHelp("复制到 \(source.displayName) 的状态栏钩子以被动上报最新额度")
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
                    width: 104
                )
                .accessibilityLabel("\(source.displayName) 刷新间隔")
                .accessibilityValue(currentPace.every.displayName)
                .notchHelp(paceTooltip)

                NotchIconButton(
                    systemName: "arrow.clockwise",
                    isLoading: isRefreshing,
                    size: NotchTheme.controlHeight,
                    helpText: refreshTooltip
                ) {
                    Task { await store.refreshQuota(for: source) }
                }
                .accessibilityLabel("刷新 \(source.displayName) 额度")
            }

            SettingsSwitch(title: "监控 \(source.displayName)", isOn: $isOn)
        }
        .padding(.vertical, NotchSpace.xs)
        .frame(minHeight: 44)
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

struct SettingsQuotaTierLegendRow: View {
    var body: some View {
        HStack(spacing: NotchSpace.sm) {
            tierChip(label: "≥75%", color: NotchPalette.quotaFull)
            tierChip(label: "50–74%", color: NotchPalette.quotaSufficient)
            tierChip(label: "20–49%", color: NotchPalette.quotaModerate)
            tierChip(label: "<20%", color: NotchPalette.quotaLow)
        }
    }

    private func tierChip(label: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle()
                .stroke(color, lineWidth: 1.9)
                .frame(width: 8, height: 8)
            Text(label)
                .font(NotchType.caption)
                .monospacedDigit()
                .foregroundStyle(NotchPalette.textSecondary)
        }
    }
}

struct SettingsRingVisualLegend: View {
    @Bindable var store: AppStore
    let slots: [AgentQuotaBarSlot]

    @ViewState private var isPreviewHovered = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: NotchSpace.xs) {
            Button {
                if let first = slots.first {
                    store.triggerTestBarBlink(for: first.source)
                }
            } label: {
                ZStack {
                    if slots.count == 1, let single = slots.first {
                        miniRing(remainingPercent: single.remainingPercent, diameter: 13, lineWidth: 2.3)
                    } else if slots.count >= 2 {
                        miniRing(remainingPercent: slots[0].remainingPercent, diameter: 16, lineWidth: 2.0)
                        miniRing(remainingPercent: slots[1].remainingPercent, diameter: 9.5, lineWidth: 1.9)
                    }
                    Circle()
                        .fill(NotchPalette.recordingAmber.opacity(0.80))
                        .frame(width: 3.6, height: 3.6)
                }
                .frame(width: NotchTheme.controlHeight, height: NotchTheme.controlHeight)
                .background(Color.black, in: Circle())
                .overlay {
                    Circle().strokeBorder(
                        isPreviewHovered ? NotchPalette.accent : NotchPalette.borderColor(for: contrast, strong: true),
                        lineWidth: contrast == .increased ? 1.5 : 1
                    )
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .notchFocusRing(radius: NotchRadius.pill)
            .onHover { isPreviewHovered = $0 }
            .accessibilityLabel("预览额度环闪烁")
            .notchHelp("点击预览 2 秒闪烁")

            ForEach(slots) { slot in
                let label = slots.count == 1 ? slot.source.displayName : "\(slot.position.shortLabel) · \(slot.source.displayName)"
                let dotColor = slot.remainingPercent.map { NotchTheme.quotaColor(remainingPercent: $0) } ?? NotchPalette.textTertiary
                Button {
                    store.triggerTestBarBlink(for: slot.source)
                } label: {
                    NotchStatusBadge(label: label, color: dotColor, textColor: NotchPalette.textPrimary)
                }
                .buttonStyle(NotchButtonStyle(role: .secondary, compact: true))
                .accessibilityLabel("预览\(label)闪烁")
                .notchHelp("点击预览\(label) 2 秒闪烁")
            }
        }
    }

    @ViewBuilder
    private func miniRing(remainingPercent: Double?, diameter: CGFloat, lineWidth: CGFloat) -> some View {
        let color = remainingPercent.map { NotchTheme.quotaColor(remainingPercent: $0) } ?? NotchPalette.textTertiary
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

        HStack(spacing: 6) {
            Text("外环")
                .fixedSize()
                .font(NotchType.callout)
                .foregroundStyle(NotchPalette.textSecondary)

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
                width: nil
            )
            .frame(maxWidth: 136)
            .accessibilityLabel("外环来源")
            .accessibilityValue(resolvedOuter.displayName)

            Spacer(minLength: 0)

            NotchIconButton(
                systemName: "arrow.left.arrow.right",
                size: NotchTheme.controlHeight,
                helpText: "互换外环与内环"
            ) {
                var next = store.settings
                next.agentMonitor.leftBarSource = resolvedInner
                next.agentMonitor.rightBarSource = resolvedOuter
                store.saveSettings(next)
            }

            Spacer(minLength: 0)

            Text("内环")
                .fixedSize()
                .font(NotchType.callout)
                .foregroundStyle(NotchPalette.textSecondary)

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
                width: nil
            )
            .frame(maxWidth: 136)
            .accessibilityLabel("内环来源")
            .accessibilityValue(resolvedInner.displayName)
        }
        .frame(minHeight: 44)
    }
}

struct SettingsSingleRingPickerRow: View {
    @Bindable var store: AppStore
    let monitor: AgentMonitorSettings
    let enabledSources: [AgentSource]

    var body: some View {
        let singleOptions: [NotchDropdownOption<AgentBarDisplayPreference>] = {
            var list: [NotchDropdownOption<AgentBarDisplayPreference>] = [
                NotchDropdownOption(value: .autoLatest, title: "跟随最近活跃"),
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

        SettingsFormRow("显示来源") {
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
                width: 196
            )
            .accessibilityLabel("显示来源")
            .accessibilityValue(currentSelection.displayName)
        }
    }
}
