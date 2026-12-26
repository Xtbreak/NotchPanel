import NotchPanelCore
import SwiftUI

/// 仅在 Mock 预览模式下可用，方便前端视觉验收所有刘海与工作台微交互状态
public struct FrontendPreviewDrawer: View {
    @Bindable public var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @ViewState private var quotaSlider: Double = 42
    @ViewState private var contextSlider: Double = 64

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("工作台交互预览")
                    .font(NotchType.headline)
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(NotchButtonStyle(role: .primary))
                    .keyboardShortcut(.cancelAction)
            }

            ViewThatFits(in: .vertical) {
                controls.fixedSize(horizontal: false, vertical: true)
                ScrollView { controls }
                    .notchScroll(trailingGutter: NotchSpace.sm)
            }
        }
        .padding(NotchSpace.md)
        .frame(width: 446)
        .background(NotchPalette.canvas)
        .preferredColorScheme(.dark)
        .onAppear {
            quotaSlider = store.agentSnapshot.displayedQuotaPercent ?? 42
            contextSlider = store.agentSnapshot.displayedContextPercent ?? 64
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("1. 刘海同心额度环与环心录音灯")
                    .font(NotchType.calloutSemibold)
                    .foregroundStyle(NotchPalette.textSecondary)

                Button(store.isRecording ? "停止模拟录音" : "开始模拟录音") {
                    Task { await store.toggleRecording() }
                }
                .buttonStyle(NotchButtonStyle(role: store.isRecording ? .primary : .secondary))

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Codex 额度：\(Int(quotaSlider))%")
                            .font(NotchType.callout)
                            .monospacedDigit()
                        Spacer()
                        Slider(value: $quotaSlider, in: 0...100, step: 1)
                            .frame(width: 220)
                            .accessibilityLabel("Codex 额度")
                            .onChange(of: quotaSlider) { _, _ in syncMetrics() }
                    }
                    HStack {
                        Text("Claude 额度：\(Int(contextSlider))%")
                            .font(NotchType.callout)
                            .monospacedDigit()
                        Spacer()
                        Slider(value: $contextSlider, in: 0...100, step: 1)
                            .accessibilityLabel("Claude 额度")
                            .frame(width: 220)
                            .onChange(of: contextSlider) { _, _ in syncMetrics() }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(NotchSpace.sm)
            .obsidianCard(cornerRadius: NotchRadius.m)

            VStack(alignment: .leading, spacing: 10) {
                Text("2. 预览额度环完成提示")
                    .font(NotchType.calloutSemibold)
                    .foregroundStyle(NotchPalette.textSecondary)

                HStack(spacing: NotchSpace.xs) {
                    ForEach(AgentSource.quotaSupportedSources) { source in
                        Button("\(source.displayName) 完成") {
                            Task { await store.services.simulationDriver?.triggerSimulatedCompletion(source: source) }
                        }
                        .buttonStyle(NotchButtonStyle(role: .secondary))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(NotchSpace.sm)
            .obsidianCard(cornerRadius: NotchRadius.m)

            VStack(alignment: .leading, spacing: 10) {
                Text("3. 其他浮窗与数据模拟")
                    .font(NotchType.calloutSemibold)
                    .foregroundStyle(NotchPalette.textSecondary)

                HStack(spacing: NotchSpace.xs) {
                    Button("弹出待办到期浮窗") {
                        dismiss()
                        store.collapseWorkspace()
                        store.triggerPreviewReminder()
                    }
                    .buttonStyle(NotchButtonStyle(role: .secondary))

                    Button("注入模拟剪贴板文本") {
                        Task {
                            await store.services.simulationDriver?.simulateNewClipboardText(
                                "模拟剪贴板条目 · \(Int(Date().timeIntervalSince1970) % 10000)"
                            )
                        }
                    }
                    .buttonStyle(NotchButtonStyle(role: .secondary))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(NotchSpace.sm)
            .obsidianCard(cornerRadius: NotchRadius.m)
        }
    }

    private func syncMetrics() {
        let q = quotaSlider
        let c = contextSlider
        Task {
            await store.services.simulationDriver?.setSimulatedQuota(q, contextPercent: c)
        }
    }
}
