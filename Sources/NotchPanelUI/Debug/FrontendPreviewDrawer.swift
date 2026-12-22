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
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Phase 1 前端交互验收面板")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("1. 刘海左侧呼吸灯与竖条联动")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NotchTheme.textSecondary)

                HStack(spacing: 8) {
                    Button(store.isRecording ? "停止模拟录音" : "开始模拟录音（观察黄灯平滑呼吸）") {
                        Task { await store.toggleRecording() }
                    }
                    .buttonStyle(NotchPillButtonStyle(prominent: store.isRecording))
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("额度竖条：\(Int(quotaSlider))%")
                            .font(.system(size: 11.5, design: .monospaced))
                        Spacer()
                        Slider(value: $quotaSlider, in: 0...100, step: 1)
                            .frame(width: 220)
                            .onChange(of: quotaSlider) { _, _ in syncMetrics() }
                    }
                    HStack {
                        Text("上下文竖条：\(Int(contextSlider))%")
                            .font(.system(size: 11.5, design: .monospaced))
                        Spacer()
                        Slider(value: $contextSlider, in: 0...100, step: 1)
                            .frame(width: 220)
                            .onChange(of: contextSlider) { _, _ in syncMetrics() }
                    }
                }
            }
            .padding(12)
            .background(NotchTheme.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                Text("2. 触发 AI 回复完成脉冲快闪（与录音呼吸对比）")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NotchTheme.textSecondary)

                HStack(spacing: 8) {
                    ForEach(AgentSource.allCases) { source in
                        Button("\(source.displayName) 完成") {
                            Task { await store.services.simulationDriver?.triggerSimulatedCompletion(source: source) }
                        }
                        .buttonStyle(NotchPillButtonStyle(prominent: false))
                    }
                }
            }
            .padding(12)
            .background(NotchTheme.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                Text("3. 其他浮窗与数据模拟")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NotchTheme.textSecondary)

                HStack(spacing: 8) {
                    Button("弹出待办到期浮窗") {
                        store.collapseWorkspace()
                        store.triggerPreviewReminder()
                    }
                    .buttonStyle(NotchPillButtonStyle(prominent: false))

                    Button("注入模拟剪贴板文本") {
                        Task {
                            await store.services.simulationDriver?.simulateNewClipboardText(
                                "模拟剪贴板条目 · \(Int(Date().timeIntervalSince1970) % 10000)"
                            )
                        }
                    }
                    .buttonStyle(NotchPillButtonStyle(prominent: false))
                }
            }
            .padding(12)
            .background(NotchTheme.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(16)
        .frame(width: 440)
        .preferredColorScheme(.dark)
        .onAppear {
            quotaSlider = store.agentSnapshot.displayedQuotaPercent ?? 42
            contextSlider = store.agentSnapshot.displayedContextPercent ?? 64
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
