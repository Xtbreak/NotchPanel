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

        VStack(alignment: .leading, spacing: 10) {
            Text("AI 监控")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(NotchTheme.textPrimary)
                .padding(.bottom, 2)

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
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }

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
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                }
            }

            card {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("额度监控来源与连接检测")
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

            card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("刘海额度指示")
                            .font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                        if !slots.isEmpty {
                            barVisualLegend(slots: slots)
                        }
                    }

                    if enabledQuota.count >= 2 {
                        Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                        HStack {
                            Text("同时显示双竖条")
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { monitor.showDualBars },
                                set: { dual in
                                    var next = store.settings
                                    next.agentMonitor.showDualBars = dual
                                    store.saveSettings(next)
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                        }

                        Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)

                        if monitor.showDualBars {
                            dualBarAssignmentRow(monitor: monitor)
                        } else {
                            singleBarPickerRow(monitor: monitor)
                        }
                    } else if let only = enabledQuota.first {
                        Rectangle().fill(NotchTheme.subtleBorder).frame(height: 0.5)
                        HStack {
                            Text("当前环形")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(NotchTheme.textSecondary)
                            Spacer()
                            Text(only.displayName)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(NotchTheme.agentAccentColor(for: only))
                        }
                    } else {
                        Text("至少开启一个来源后将在刘海左侧显示额度指示")
                            .font(.system(size: 11.5))
                            .foregroundStyle(NotchTheme.textTertiary)
                    }
                }
                .disabled(!monitor.enabled)
                .opacity(monitor.enabled ? 1 : 0.45)
            }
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

        HStack(spacing: 8) {
            Capsule(style: .continuous)
                .fill(NotchTheme.agentAccentColor(for: source))
                .frame(width: 3, height: 14)
                .opacity(isOn.wrappedValue ? 1 : 0.35)

            Text(source.displayName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(NotchTheme.textPrimary)

            HStack(spacing: 4) {
                Circle()
                    .fill(color)
                    .frame(width: 5.5, height: 5.5)
                Text(status.summary)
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
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }

    @ViewBuilder
    private func barVisualLegend(slots: [AgentQuotaBarSlot]) -> some View {
        HStack(spacing: 8) {
            Group {
                if slots.count == 1, let single = slots.first {
                    let ringColor = single.usedPercent.map {
                        NotchTheme.agentQuotaBarColor(source: single.source, percent: $0)
                    } ?? NotchTheme.agentAccentColor(for: single.source)
                    let progress = CGFloat(max(0.18, min(1.0, (single.usedPercent ?? 45) / 100.0)))
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.22), lineWidth: 1.8)
                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(ringColor, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 9, height: 9)
                } else {
                    HStack(spacing: 2.5) {
                        ForEach(slots) { slot in
                            let fillColor = slot.usedPercent.map {
                                NotchTheme.agentQuotaBarColor(source: slot.source, percent: $0)
                            } ?? NotchTheme.agentAccentColor(for: slot.source)
                            Capsule(style: .continuous)
                                .fill(fillColor)
                                .frame(width: 2.5, height: 12)
                        }
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
            )

            ForEach(slots) { slot in
                let label = slots.count > 1
                    ? "\(slot.position.shortLabel)：\(slot.source.displayName)"
                    : "环形：\(slot.source.displayName)"
                Button {
                    store.triggerTestBarBlink(for: slot.source)
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(NotchTheme.agentAccentColor(for: slot.source))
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

    private func dualBarAssignmentRow(monitor: AgentMonitorSettings) -> some View {
        let options = AgentSource.quotaSupportedSources.map {
            NotchDropdownOption(value: $0, title: $0.displayName)
        }

        return HStack(spacing: 8) {
            Text("左竖条")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(NotchTheme.textSecondary)

            NotchDropdownPicker(
                options: options,
                selection: Binding(
                    get: { monitor.leftBarSource },
                    set: { newLeft in
                        var next = store.settings
                        if newLeft == next.agentMonitor.rightBarSource {
                            next.agentMonitor.rightBarSource = next.agentMonitor.leftBarSource
                        }
                        next.agentMonitor.leftBarSource = newLeft
                        store.saveSettings(next)
                    }
                ),
                width: 122
            )

            Button {
                var next = store.settings
                let prevLeft = next.agentMonitor.leftBarSource
                next.agentMonitor.leftBarSource = next.agentMonitor.rightBarSource
                next.agentMonitor.rightBarSource = prevLeft
                store.saveSettings(next)
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 10.5, weight: .semibold))
            }
            .buttonStyle(NotchPillButtonStyle(prominent: false))
            .help("互换左右竖条")

            Spacer()

            Text("右竖条")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(NotchTheme.textSecondary)

            NotchDropdownPicker(
                options: options,
                selection: Binding(
                    get: { monitor.rightBarSource },
                    set: { newRight in
                        var next = store.settings
                        if newRight == next.agentMonitor.leftBarSource {
                            next.agentMonitor.leftBarSource = next.agentMonitor.rightBarSource
                        }
                        next.agentMonitor.rightBarSource = newRight
                        store.saveSettings(next)
                    }
                ),
                width: 122
            )
        }
    }

    private func singleBarPickerRow(monitor: AgentMonitorSettings) -> some View {
        let singleOptions: [NotchDropdownOption<AgentBarDisplayPreference>] = [
            NotchDropdownOption(value: .autoLatest, title: "跟随最近活跃"),
            NotchDropdownOption(value: .codex, title: "仅显示 Codex"),
            NotchDropdownOption(value: .claude, title: "仅显示 Claude Code"),
        ]

        return HStack {
            Text("单环来源")
                .font(.system(size: 12, weight: .medium))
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
                width: 164
            )
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
    }
}
