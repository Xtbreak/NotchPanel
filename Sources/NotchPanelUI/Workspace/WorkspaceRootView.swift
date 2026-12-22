import NotchPanelCore
import SwiftUI

/// 单层刘海一体顶栏 + 暗黑黑曜石毛玻璃工作台主视图。
/// 顶部按物理刘海与左侧 22pt 常驻条精确留白：左侧放滑动胶囊 Tab，右侧放 AI 微胶囊、调试入口与收起按钮。
public struct WorkspaceRootView: View {
    @Bindable public var store: AppStore
    public let geometry: NotchGeometrySnapshot
    public let panelFrame: CGRect
    let revealState: WorkspaceRevealState

    @Namespace private var tabNamespace
    @ViewState private var showingAPISheet = false

    init(
        store: AppStore,
        geometry: NotchGeometrySnapshot,
        panelFrame: CGRect,
        revealState: WorkspaceRevealState
    ) {
        self.store = store
        self.geometry = geometry
        self.panelFrame = panelFrame
        self.revealState = revealState
    }

    private var headerHeight: CGFloat {
        max(geometry.notchHeight, 38)
    }

    /// 左侧可放置 Tab 的精确宽度（严格避开刘海左侧 22pt 常驻指示条）
    private var leftWingWidth: CGFloat {
        max(220, geometry.collapsedBarFrame.minX - panelFrame.minX)
    }

    /// 中间留给物理刘海 + 22pt 常驻条的精确宽度
    private var centerNotchReserveWidth: CGFloat {
        geometry.collapsedBarFrame.width
    }

    /// 右侧状态与操作区精确宽度
    private var rightWingWidth: CGFloat {
        max(220, panelFrame.maxX - geometry.collapsedBarFrame.maxX)
    }

    public var body: some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: NotchTheme.outerCornerRadius,
            bottomTrailingRadius: NotchTheme.outerCornerRadius,
            topTrailingRadius: 0,
            style: .continuous
        )

        VStack(spacing: 0) {
            unifiedNotchHeader
                .frame(height: headerHeight)

            // 极淡光丝过渡，彻底消除黑白硬切线
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [Color.clear, Color.white.opacity(0.065), Color.clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 0.5)

            ZStack(alignment: .bottom) {
                tabContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let notice = store.transientNotice {
                    Text(notice)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(NotchTheme.textPrimary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.84), in: Capsule())
                        .overlay(Capsule().strokeBorder(NotchTheme.cardSpecularStroke(highlighted: true), lineWidth: 0.75))
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .frame(width: panelFrame.width, height: panelFrame.height)
        .background {
            ZStack {
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                NotchTheme.obsidianPanelTint(notchHeight: headerHeight, totalHeight: panelFrame.height)
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(NotchTheme.panelSpecularStroke, lineWidth: 0.85)
        }
        // 从物理刘海向下自然延展的物理弹簧动效
        .scaleEffect(
            x: revealState.isPresented ? 1.0 : 0.965,
            y: revealState.isPresented ? 1.0 : 0.88,
            anchor: .top
        )
        .offset(y: revealState.isPresented ? 0 : -10)
        .opacity(revealState.isPresented ? 1.0 : 0.0)
        .sheet(isPresented: $showingAPISheet) {
            APIConfigSheetView(store: store)
        }
        .sheet(isPresented: $store.isPreviewDrawerOpen) {
            FrontendPreviewDrawer(store: store)
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - 单层一体化刘海顶栏
    private var unifiedNotchHeader: some View {
        HStack(spacing: 0) {
            // 刘海左侧：紧凑 Tab 导航 + 平滑滑动胶囊
            HStack(spacing: 2) {
                ForEach(WorkspaceTab.allCases) { tab in
                    let isSelected = store.selectedTab == tab
                    Button {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                            store.selectedTab = tab
                        }
                    } label: {
                        Text(tab.title)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? NotchTheme.textPrimary : NotchTheme.textSecondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background {
                                if isSelected {
                                    Capsule(style: .continuous)
                                        .fill(Color.white.opacity(0.115))
                                        .overlay(
                                            Capsule(style: .continuous)
                                                .strokeBorder(NotchTheme.cardSpecularStroke(highlighted: true), lineWidth: 0.6)
                                        )
                                        .matchedGeometryEffect(id: "activeTabPill", in: tabNamespace)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, 12)
            .frame(width: leftWingWidth, alignment: .leading)

            // 物理刘海 + 22pt 常驻指示区精确留白（位于 statusBar + 3 的常驻条之下，绝不重叠）
            Color.clear
                .frame(width: centerNotchReserveWidth, height: headerHeight)
                .allowsHitTesting(false)

            // 刘海右侧：精简录音态 / AI 额度与上下文微胶囊 / 调试入口 / 收起按钮
            HStack(spacing: 7) {
                Spacer(minLength: 4)

                if store.isRecording {
                    Button {
                        Task { await store.stopRecording() }
                    } label: {
                        HStack(spacing: 4.5) {
                            Circle()
                                .fill(NotchTheme.recordingAmber)
                                .frame(width: 5.5, height: 5.5)
                            Text(NotchFormatters.clockDuration(store.recordingElapsed))
                                .font(.system(size: 10.5, weight: .semibold))
                                .monospacedDigit()
                            Image(systemName: "stop.fill")
                                .font(.system(size: 8))
                        }
                        .foregroundStyle(NotchTheme.recordingAmber)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(NotchTheme.recordingAmber.opacity(0.14), in: Capsule())
                        .overlay(Capsule().strokeBorder(NotchTheme.recordingAmber.opacity(0.28), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .help("点击停止录音")
                }

                if store.settings.agentMonitor.enabled,
                   (store.agentSnapshot.displayedQuotaPercent != nil || store.agentSnapshot.displayedContextPercent != nil) {
                    aiMicroCapsule
                }

                if store.services.isMockMode {
                    Button {
                        store.isPreviewDrawerOpen = true
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(NotchTheme.textSecondary)
                                .frame(width: 24, height: 24)
                                .background(Color.white.opacity(0.06), in: Circle())
                                .overlay(Circle().strokeBorder(NotchTheme.subtleBorder, lineWidth: 0.6))

                            Circle()
                                .fill(NotchTheme.quotaNormal)
                                .frame(width: 4.5, height: 4.5)
                                .offset(x: -1, y: 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Mock 调试面板")
                }

                Button {
                    store.collapseWorkspace()
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(NotchTheme.textTertiary)
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.045), in: Circle())
                }
                .buttonStyle(.plain)
                .help("收起面板 (Esc)")
            }
            .padding(.trailing, 12)
            .frame(width: rightWingWidth, alignment: .trailing)
        }
    }

    private var aiMicroCapsule: some View {
        HStack(spacing: 8) {
            if let q = store.agentSnapshot.displayedQuotaPercent {
                HStack(spacing: 3.5) {
                    Circle().fill(NotchTheme.quotaColor(for: q)).frame(width: 4.5, height: 4.5)
                    Text("\(Int(q.rounded()))%")
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(NotchTheme.textSecondary)
                }
                .help(store.agentSnapshot.displayedQuotaLabel ?? "AI 额度")
            }

            if store.agentSnapshot.displayedQuotaPercent != nil && store.agentSnapshot.displayedContextPercent != nil {
                Rectangle()
                    .fill(Color.white.opacity(0.12))
                    .frame(width: 0.5, height: 10)
            }

            if let c = store.agentSnapshot.displayedContextPercent {
                HStack(spacing: 3.5) {
                    Circle().fill(NotchTheme.contextColor(for: c)).frame(width: 4.5, height: 4.5)
                    Text("\(Int(c.rounded()))%")
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(NotchTheme.textSecondary)
                }
                .help("AI 上下文使用率")
            }
        }
        .padding(.horizontal, 8.5)
        .padding(.vertical, 4)
        .background(Color.white.opacity(0.055), in: Capsule())
        .overlay(Capsule().strokeBorder(NotchTheme.cardSpecularStroke(), lineWidth: 0.6))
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
}
