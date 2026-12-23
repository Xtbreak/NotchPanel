import AppKit
import NotchPanelCore
import SwiftUI

struct SettingsAgentMonitorSection: View {
    @Bindable var store: AppStore

    private static let claudeStatuslineForwardCommand =
        #"/bin/sh -c 'payload="$(cat)"; printf "%s" "$payload" | curl -sS -m 1 -X POST -H "Content-Type: application/json" --data-binary @- http://127.0.0.1:43821/usage/claude >/dev/null 2>&1 &'"#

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

                        sourceConnectionRow(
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

                        sourceConnectionRow(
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
                                ringVisualLegend(slots: slots)
                            }
                        }
                        .frame(minHeight: NotchTheme.controlHeight)

                        tierLegendRow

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
                                dualRingAssignmentRow(monitor: monitor)
                            } else {
                                singleRingPickerRow(monitor: monitor)
                            }
                        }
                    }
                    .disabled(!monitor.enabled)
                    .opacity(monitor.enabled ? 1 : 0.45)
                }
            }
        }
    }

    private var tierLegendRow: some View {
        HStack(spacing: 12) {
            tierChip(label: "充裕 ≥75%", color: NotchTheme.quotaFull)
            tierChip(label: "充足 50–74%", color: NotchTheme.quotaSufficient)
            tierChip(label: "一般 20–49%", color: NotchTheme.quotaModerate)
            tierChip(label: "不足 <20%", color: NotchTheme.quotaLow)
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

    @ViewBuilder
    private func sourceConnectionRow(source: AgentSource, isOn: Binding<Bool>) -> some View {
        let status = store.agentSnapshot.status(for: source)
            ?? AgentSourceConnectionStatus(
                source: source,
                state: isOn.wrappedValue ? .waitingSession : .disabled,
                summary: isOn.wrappedValue ? "检测中" : "未启用"
            )
        let color = NotchTheme.connectionColor(for: status.state)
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
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(color.opacity(0.11), in: Capsule())

            Spacer()

            if source == .claude && isOn.wrappedValue && status.state == .waitingQuota && !status.statuslineConfigured {
                Button("复制上报命令") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Self.claudeStatuslineForwardCommand, forType: .string)
                    store.showNotice("已复制 Claude statusLine 上报命令")
                }
                .buttonStyle(NotchPillButtonStyle(prominent: false))
                .help("复制到 Claude Code 的 statusLine.command 以实时上报 5h/周额度")
            }

            Toggle("", isOn: isOn)
                .notchSwitchStyle()
        }
        .frame(minHeight: NotchTheme.controlHeight)
    }

    @ViewBuilder
    private func ringVisualLegend(slots: [AgentQuotaBarSlot]) -> some View {
        HStack(spacing: 8) {
            // 同心额度环微缩预览（单环点击可直接预览 2 秒闪烁）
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

    private func dualRingAssignmentRow(monitor: AgentMonitorSettings) -> some View {
        let options = AgentSource.quotaSupportedSources.map {
            NotchDropdownOption(value: $0, title: $0.displayName)
        }

        return HStack(spacing: 8) {
            Text("外环")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(NotchTheme.textSecondary)

            NotchDropdownPicker(
                options: options,
                selection: Binding(
                    get: { monitor.leftBarSource },
                    set: { newOuter in
                        var next = store.settings
                        if newOuter == next.agentMonitor.rightBarSource {
                            next.agentMonitor.rightBarSource = next.agentMonitor.leftBarSource
                        }
                        next.agentMonitor.leftBarSource = newOuter
                        store.saveSettings(next)
                    }
                ),
                width: NotchTheme.settingsCompactDropdownWidth
            )

            Button {
                var next = store.settings
                let prevOuter = next.agentMonitor.leftBarSource
                next.agentMonitor.leftBarSource = next.agentMonitor.rightBarSource
                next.agentMonitor.rightBarSource = prevOuter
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
                    get: { monitor.rightBarSource },
                    set: { newInner in
                        var next = store.settings
                        if newInner == next.agentMonitor.leftBarSource {
                            next.agentMonitor.leftBarSource = next.agentMonitor.rightBarSource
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

    private func singleRingPickerRow(monitor: AgentMonitorSettings) -> some View {
        let singleOptions: [NotchDropdownOption<AgentBarDisplayPreference>] = [
            NotchDropdownOption(value: .autoLatest, title: "跟随最近活跃"),
            NotchDropdownOption(value: .codex, title: "仅显示 Codex"),
            NotchDropdownOption(value: .claude, title: "仅显示 Claude Code"),
        ]

        return HStack {
            Text("显示来源")
                .font(.system(size: 12.5, weight: .semibold))
            Spacer()
            NotchDropdownPicker(
                options: singleOptions,
                selection: Binding(
                    get: { monitor.barDisplayPreference == .antigravity ? .autoLatest : monitor.barDisplayPreference },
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
