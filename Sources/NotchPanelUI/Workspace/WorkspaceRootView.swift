import NotchPanelCore
import SwiftUI

/// 单层刘海一体顶栏 + 近黑石墨玻璃工作台主视图。
/// 采用开口顶部 U 型描边（绝不在 y=0 处画线），从根源彻底消除顶部白边；纯黑刘海自然过渡到 #111214 主底。
public struct WorkspaceRootView: View {
    @Bindable public var store: AppStore
    public let geometry: NotchGeometrySnapshot
    public let panelFrame: CGRect
    let shadowHorizontalPadding: CGFloat
    let shadowBottomPadding: CGFloat

    @Namespace private var tabNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        store: AppStore,
        geometry: NotchGeometrySnapshot,
        panelFrame: CGRect,
        shadowHorizontalPadding: CGFloat = 0,
        shadowBottomPadding: CGFloat = 0
    ) {
        self.store = store
        self.geometry = geometry
        self.panelFrame = panelFrame
        self.shadowHorizontalPadding = shadowHorizontalPadding
        self.shadowBottomPadding = shadowBottomPadding
    }

    private var headerHeight: CGFloat {
        max(geometry.notchHeight, 38)
    }

    private var leftWingWidth: CGFloat {
        max(220, geometry.collapsedBarFrame.minX - panelFrame.minX)
    }

    private var centerNotchReserveWidth: CGFloat {
        geometry.collapsedBarFrame.width
    }

    private var rightWingWidth: CGFloat {
        max(220, panelFrame.maxX - geometry.collapsedBarFrame.maxX)
    }

    public var body: some View {
        let clipShape = UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: NotchTheme.outerCornerRadius,
            bottomTrailingRadius: NotchTheme.outerCornerRadius,
            topTrailingRadius: 0,
            style: .continuous
        )

        VStack(spacing: 0) {
            unifiedNotchHeader
                .frame(height: headerHeight)

            ZStack(alignment: .bottom) {
                tabContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let pending = store.pendingDeletion {
                    HStack(spacing: 10) {
                        Text(pending.toastMessage)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(NotchTheme.textPrimary)
                            .lineLimit(1)

                        Rectangle()
                            .fill(Color.white.opacity(0.12))
                            .frame(width: 0.5, height: 12)

                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.85)) {
                                store.undoPendingDeletion()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.uturn.backward")
                                    .font(.system(size: 10, weight: .semibold))
                                Text("撤销")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(NotchTheme.controlAccent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(NotchTheme.controlAccent.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                store.commitPendingDeletion()
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(NotchTheme.textTertiary)
                                .frame(width: 18, height: 18)
                        }
                        .buttonStyle(.plain)
                        .help("关闭")
                    }
                    .padding(.leading, 13)
                    .padding(.trailing, 8)
                    .padding(.vertical, 5.5)
                    .background(NotchTheme.popoverGraphite.opacity(0.97), in: Capsule())
                    .overlay(Capsule().strokeBorder(NotchTheme.hairlineBorder, lineWidth: 0.75))
                    .shadow(color: Color.black.opacity(0.46), radius: 12, x: 0, y: 5)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let notice = store.transientNotice {
                    Text(notice)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(NotchTheme.textPrimary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6)
                        .background(NotchTheme.popoverGraphite.opacity(0.96), in: Capsule())
                        .overlay(Capsule().strokeBorder(NotchTheme.hairlineBorder, lineWidth: 0.75))
                        .shadow(color: Color.black.opacity(0.42), radius: 10, x: 0, y: 4)
                        .padding(.bottom, 12)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.86), value: store.pendingDeletion != nil)
        }
        .frame(width: panelFrame.width, height: panelFrame.height)
        .background {
            ZStack(alignment: .top) {
                // VisualEffectView 避开顶缘 12pt，确保不触发系统顶边内高光；顶缘由纯黑刘海自然衔接
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                    .padding(.top, 12)
                NotchTheme.graphitePanelTint(notchHeight: headerHeight, totalHeight: panelFrame.height)
            }
        }
        .overlay {
            if store.isAPIConfigSheetPresented {
                ZStack {
                    Color.black.opacity(0.64)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            store.isAPIConfigSheetPresented = false
                        }

                    APIConfigSheetView(store: store) {
                        store.isAPIConfigSheetPresented = false
                    }
                    .padding(.top, headerHeight + 4)
                    .padding(.bottom, 10)
                }
                .transition(.opacity)
            } else if let recID = store.summarizingRecordingID,
                      let recording = store.recordings.first(where: { $0.id == recID }) {
                ZStack {
                    Color.black.opacity(0.64)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            store.closeRecordingSummarySheet()
                        }

                    RecordingSummarySheetView(store: store, recording: recording) {
                        store.closeRecordingSummarySheet()
                    }
                    .padding(.top, headerHeight + 4)
                    .padding(.bottom, 10)
                }
                .transition(.opacity)
            }
        }
        .clipShape(clipShape)
        .overlay {
            // 仅描左、底、右三边，顶部 y=0 处零描边，从几何根源杜绝顶部白边
            OpenTopPanelBorderShape(bottomRadius: NotchTheme.outerCornerRadius)
                .stroke(NotchTheme.openTopPanelBorderStroke, lineWidth: 0.8)
        }
        .shadow(color: Color.black.opacity(0.44), radius: 14, x: 0, y: 9)
        .padding(.horizontal, shadowHorizontalPadding)
        .padding(.bottom, shadowBottomPadding)
        .sheet(isPresented: $store.isPreviewDrawerOpen) {
            FrontendPreviewDrawer(store: store)
        }
        .preferredColorScheme(.dark)
    }

    private var unifiedNotchHeader: some View {
        HStack(spacing: 0) {
            // 刘海左侧：主业务 Tab 胶囊均匀分布（仿 TO-DO Panel 独立微底胶囊）
            HStack(spacing: 0) {
                ForEach(Array(WorkspaceTab.defaultLandingCandidates.enumerated()), id: \.element.id) { index, tab in
                    if index > 0 {
                        Spacer(minLength: 4)
                    }
                    tabButton(tab)
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 12)
            .frame(width: leftWingWidth)

            // 物理刘海 + 22pt 常驻指示区精确留白 + 展开态开口 U 型刘海细描边（避开顶部 y=0，底缘留 2pt 清晰可见）
            ZStack(alignment: .top) {
                Color.clear
                    .frame(width: centerNotchReserveWidth, height: headerHeight)

                OpenTopPanelBorderShape(bottomRadius: 11)
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(0.0), location: 0.0),
                                .init(color: Color.white.opacity(0.11), location: 0.22),
                                .init(color: Color.white.opacity(0.18), location: 1.0),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.85
                    )
                    .frame(width: centerNotchReserveWidth, height: min(headerHeight, geometry.notchHeight + 2))
            }
            .frame(width: centerNotchReserveWidth, height: headerHeight)
            .allowsHitTesting(false)

            // 刘海右侧：紧贴刘海的 AI 额度胶囊 + 右侧录音态 / 设置 / 调试 / 收起
            HStack(spacing: 7) {
                if store.settings.agentMonitor.enabled && !store.quotaBarSlots.isEmpty {
                    aiMicroCapsule
                        .padding(.leading, 8)
                }

                Spacer(minLength: 4)

                if store.isRecording {
                    Button {
                        store.selectedTab = .recordings
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(store.isRecordingPaused ? NotchTheme.warningAmber : NotchTheme.recordingAmber)
                                .frame(width: 5.5, height: 5.5)
                            Text(
                                store.isRecordingPaused
                                    ? "已暂停 \(NotchFormatters.clockDuration(store.recordingElapsed))"
                                    : NotchFormatters.clockDuration(store.recordingElapsed)
                            )
                            .font(.system(size: 10.5, weight: .semibold))
                            .monospacedDigit()
                        }
                        .foregroundStyle(store.isRecordingPaused ? NotchTheme.textSecondary : NotchTheme.recordingAmber)
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 4)
                        .background(NotchTheme.surfaceGraphite, in: Capsule())
                        .overlay(Capsule().strokeBorder(NotchTheme.recordingAmber.opacity(0.28), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .help("切换到录音页")
                }

                if store.services.isMockMode {
                    Button {
                        store.isPreviewDrawerOpen = true
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(NotchTheme.textSecondary)
                                .frame(width: 24, height: 24)
                                .background(NotchTheme.surfaceGraphite.opacity(0.85), in: Circle())
                                .overlay(Circle().strokeBorder(NotchTheme.subtleBorder, lineWidth: 0.6))

                            Circle()
                                .fill(NotchTheme.quotaNormal)
                                .frame(width: 4, height: 4)
                                .offset(x: -1, y: 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Mock 调试面板")
                }

                tabButton(.settings)
            }
            .padding(.trailing, 14)
            .frame(width: rightWingWidth, alignment: .leading)
        }
    }

    @ViewBuilder
    private func tabButton(_ tab: WorkspaceTab) -> some View {
        TopbarTabPillButton(
            tab: tab,
            isSelected: store.selectedTab == tab,
            namespace: tabNamespace,
            reduceMotion: reduceMotion
        ) {
            if reduceMotion {
                store.selectedTab = tab
            } else {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                    store.selectedTab = tab
                }
            }
        }
    }

    private var aiMicroCapsule: some View {
        let slots = store.quotaBarSlots
        return HStack(spacing: 7) {
            ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                if index > 0 {
                    Rectangle()
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 0.5, height: 9)
                }

                let remaining = slot.remainingPercent
                let dotColor: Color = {
                    if let remaining {
                        return NotchTheme.quotaColor(remainingPercent: remaining)
                    }
                    return NotchTheme.textTertiary.opacity(0.6)
                }()

                HStack(spacing: 4.5) {
                    Circle()
                        .stroke(dotColor, lineWidth: 1.7)
                        .frame(width: 7, height: 7)

                    if slots.count > 1 {
                        Text(slot.position.compactTag)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(NotchTheme.textTertiary)
                    }

                    Text(slot.source.displayName)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(NotchTheme.textSecondary)
                        .lineLimit(1)

                    Text(remaining.map { "\(Int($0.rounded()))%" } ?? "—")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(remaining == nil ? NotchTheme.textTertiary : NotchTheme.textPrimary)
                }
                .fixedSize(horizontal: true, vertical: false)
                .help(quotaSlotTooltip(slot, isDual: slots.count > 1))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(NotchTheme.surfaceGraphite.opacity(0.85), in: Capsule())
        .overlay(Capsule().strokeBorder(NotchTheme.subtleBorder, lineWidth: 0.6))
    }

    private func quotaSlotTooltip(_ slot: AgentQuotaBarSlot, isDual: Bool) -> String {
        let prefix = isDual ? "\(slot.position.shortLabel) · " : ""
        if let remaining = slot.remainingPercent {
            let label = slot.quotaLabel ?? "额度"
            let tier = AgentQuotaTier.from(remainingPercent: remaining).displayLabel
            return "\(prefix)\(slot.source.displayName) \(label)剩余 \(Int(remaining.rounded()))%（\(tier)）"
        }
        return "\(prefix)\(slot.source.displayName) \(slot.connectionState.displayLabel)"
    }

    @ViewBuilder
    private var tabContent: some View {
        switch store.selectedTab {
        case .todo:
            TodoWorkspaceView(store: store)
        case .recordings:
            RecordingsWorkspaceView(store: store)
        case .notes:
            NotesWorkspaceView(store: store)
        case .clipboard:
            ClipboardWorkspaceView(store: store)
        case .settings:
            SettingsWorkspaceView(store: store, onOpenAPIConfig: { store.isAPIConfigSheetPresented = true })
        }
    }
}

/// 仿 TO-DO Panel 顶栏胶囊按钮：未选中即带柔和暗色胶囊背景与微描边，选中态以镜面玻璃胶囊平滑滑动高亮
private struct TopbarTabPillButton: View {
    let tab: WorkspaceTab
    let isSelected: Bool
    let namespace: Namespace.ID
    let reduceMotion: Bool
    let action: () -> Void

    @ViewState private var isHovered = false

    var body: some View {
        let fgColor = isSelected ? NotchTheme.textPrimary : (isHovered ? NotchTheme.textPrimary.opacity(0.90) : NotchTheme.textSecondary)
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: tab.symbolName)
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                Text(tab.title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(fgColor)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 9.5)
            .frame(height: 26)
            .background {
                ZStack {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(isHovered ? 0.08 : 0.042))
                        .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(isHovered ? 0.125 : 0.072), lineWidth: 0.65))

                    if isSelected {
                        Capsule(style: .continuous)
                            .fill(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.085)], startPoint: .top, endPoint: .bottom))
                            .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.15), lineWidth: 0.75))
                            .shadow(color: Color.black.opacity(0.28), radius: 6, x: 0, y: 2)
                            .matchedGeometryEffect(id: "activeTabPill", in: namespace)
                    }
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { isHovered = hovering }
        }
    }
}
