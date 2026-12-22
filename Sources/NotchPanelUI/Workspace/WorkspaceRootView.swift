import NotchPanelCore
import SwiftUI

/// 暗色毛玻璃工作台主视图：
/// 顶部与物理刘海同高的纯黑衔接带 + 下方原生毛玻璃工作台内容区，紧凑仿浮引质感。
public struct WorkspaceRootView: View {
    @Bindable public var store: AppStore
    public let notchHeight: CGFloat

    @ViewState private var showingAPISheet = false

    public init(store: AppStore, notchHeight: CGFloat) {
        self.store = store
        self.notchHeight = notchHeight
    }

    public var body: some View {
        VStack(spacing: 0) {
            // 顶部纯黑刘海融合区（中心留空避让物理刘海，左右两侧放轻状态与快捷操作）
            notchHeaderBand

            // 紧凑标签栏
            tabBar

            Divider()
                .overlay(NotchTheme.subtleBorder)

            // 主内容区
            ZStack(alignment: .bottom) {
                tabContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let notice = store.transientNotice {
                    Text(notice)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(NotchTheme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.78), in: Capsule())
                        .overlay(Capsule().strokeBorder(NotchTheme.hairlineBorder, lineWidth: 1))
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .frame(width: NotchTheme.panelWidth, height: NotchTheme.panelHeight)
        .background {
            ZStack {
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                Color.black.opacity(0.46)
            }
        }
        .clipShape(
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: NotchTheme.cornerRadius,
                bottomTrailingRadius: NotchTheme.cornerRadius,
                topTrailingRadius: 0,
                style: .continuous
            )
        )
        .overlay {
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: NotchTheme.cornerRadius,
                bottomTrailingRadius: NotchTheme.cornerRadius,
                topTrailingRadius: 0,
                style: .continuous
            )
            .strokeBorder(NotchTheme.hairlineBorder, lineWidth: 1)
        }
        .sheet(isPresented: $showingAPISheet) {
            APIConfigSheetView(store: store)
        }
        .sheet(isPresented: $store.isPreviewDrawerOpen) {
            FrontendPreviewDrawer(store: store)
        }
        .preferredColorScheme(.dark)
    }

    private var notchHeaderBand: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(store.isRecording ? NotchTheme.recordingAmber : NotchTheme.contextNormal.opacity(0.85))
                    .frame(width: 6, height: 6)
                Text("NotchPanel")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NotchTheme.textSecondary)
                if store.services.isMockMode {
                    Text("MOCK")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(NotchTheme.quotaNormal)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(NotchTheme.quotaNormal.opacity(0.15), in: Capsule())
                }
            }

            Spacer()

            HStack(spacing: 8) {
                if store.isRecording {
                    Button {
                        Task { await store.stopRecording() }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(NotchTheme.recordingAmber)
                                .frame(width: 6, height: 6)
                            Text("\(store.recordingSourceMode.shortBadge) \(formatClock(store.recordingElapsed))")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            Image(systemName: "stop.fill")
                                .font(.system(size: 8.5))
                        }
                        .foregroundStyle(NotchTheme.recordingAmber)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(NotchTheme.recordingAmber.opacity(0.16), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if store.services.isMockMode {
                    Button {
                        store.isPreviewDrawerOpen = true
                    } label: {
                        Label("调试", systemImage: "slider.horizontal.3")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(NotchTheme.textSecondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    store.collapseWorkspace()
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(NotchTheme.textSecondary)
                        .frame(width: 22, height: 20)
                }
                .buttonStyle(.plain)
                .help("收起面板 (Esc)")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: notchHeight)
        .background(NotchTheme.notchBlack)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(WorkspaceTab.allCases) { tab in
                let isSelected = store.selectedTab == tab
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        store.selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.symbolName)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                        Text(tab.title)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? NotchTheme.textPrimary : NotchTheme.textSecondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        isSelected ? NotchTheme.cardSurfaceSelected : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
            }

            Spacer()

            // 右侧紧凑 AI 监控状态摘要
            if store.settings.agentMonitor.enabled,
               let quota = store.agentSnapshot.displayedQuotaPercent ?? store.agentSnapshot.displayedContextPercent {
                let _ = quota
                HStack(spacing: 8) {
                    if let q = store.agentSnapshot.displayedQuotaPercent {
                        miniMetric(label: store.agentSnapshot.displayedQuotaLabel ?? "额度", value: q, color: NotchTheme.quotaColor(for: q))
                    }
                    if let c = store.agentSnapshot.displayedContextPercent {
                        miniMetric(label: "上下文", value: c, color: NotchTheme.contextColor(for: c))
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(NotchTheme.cardSurface, in: Capsule())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch store.selectedTab {
        case .todo:
            TodoWorkspaceView(store: store)
        case .recordings:
            RecordingsWorkspaceView(store: store, onOpenAPIConfig: { showingAPISheet = true })
        case .notes:
            NotesWorkspaceView(store: store)
        case .clipboard:
            ClipboardWorkspaceView(store: store)
        case .settings:
            SettingsWorkspaceView(store: store, onOpenAPIConfig: { showingAPISheet = true })
        }
    }

    private func miniMetric(label: String, value: Double, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(NotchTheme.textTertiary)
            Text("\(Int(value.rounded()))%")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(NotchTheme.textPrimary)
        }
    }

    private func formatClock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
