import NotchPanelCore
import SwiftUI

/// 单层刘海一体顶栏 + 墨岩工作台主视图。
/// 开口顶部 U 型描边从几何根源杜绝顶部白边；纯黑刘海平滑延展至 #0E0F11 墨岩主底。
public struct WorkspaceRootView: View {
    @Bindable public var store: AppStore
    public let geometry: NotchGeometrySnapshot
    public let panelFrame: CGRect
    let shadowHorizontalPadding: CGFloat
    let shadowBottomPadding: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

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
        max(geometry.notchHeight, 40)
    }

    private var leftWingWidth: CGFloat {
        max(0, geometry.collapsedBarFrame.minX - panelFrame.minX)
    }

    private var centerNotchReserveWidth: CGFloat {
        geometry.collapsedBarFrame.width
    }

    private var rightWingWidth: CGFloat {
        max(0, panelFrame.maxX - geometry.collapsedBarFrame.maxX)
    }

    private var hasSheet: Bool {
        if store.isAPIConfigSheetPresented { return true }
        guard let id = store.summarizingRecordingID else { return false }
        return store.recordings.contains { $0.id == id }
    }

    @ViewBuilder
    private var sizedContent: some View {
        let availableHeight = panelFrame.height - headerHeight
        if panelFrame.width < 680 || availableHeight < 350 {
            ScrollView([.horizontal, .vertical]) {
                tabContent
                    .frame(width: max(panelFrame.width, 680), height: max(availableHeight, 350))
            }
            .notchScroll([.horizontal, .vertical])
        } else {
            tabContent
        }
    }

    public var body: some View {
        let clipShape = UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: NotchRadius.panel,
            bottomTrailingRadius: NotchRadius.panel,
            topTrailingRadius: 0,
            style: .continuous
        )

        VStack(spacing: 0) {
            unifiedNotchHeader
                .frame(height: headerHeight)

            sizedContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .notchPageChange(id: store.selectedTab)
                .overlay(alignment: .bottom) {
                    // 提示与列表分开更新，撤销时不让整个编辑区跟随弹动。
                    ZStack { bottomToastOverlay }
                        .animation(reduceMotion ? nil : NotchMotion.fast, value: store.pendingDeletion != nil)
                        .animation(reduceMotion ? nil : NotchMotion.fast, value: store.transientNotice != nil)
                        .allowsHitTesting(store.pendingDeletion != nil)
                }
        }
        .frame(width: panelFrame.width, height: panelFrame.height)
        .background {
            ZStack(alignment: .top) {
                if !reduceTransparency {
                    VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                        .padding(.top, 12)
                }
                NotchTheme.graphitePanelTint(
                    notchHeight: headerHeight,
                    totalHeight: panelFrame.height,
                    reduceTransparency: reduceTransparency
                )
            }
        }
        .disabled(hasSheet)
        .accessibilityHidden(hasSheet)
        .overlay {
            ZStack { sheetOverlay }
                .animation(reduceMotion ? nil : NotchMotion.fast, value: hasSheet)
                .allowsHitTesting(hasSheet)
                .accessibilityHidden(!hasSheet)
                .accessibilityAddTraits(.isModal)
        }
        .onChange(of: store.selectedTab) { _, _ in dismissPopovers() }
        .onChange(of: hasSheet) { _, presented in
            if presented { dismissPopovers() }
        }
        .clipShape(clipShape)
        .overlay {
            OpenTopPanelBorderShape(bottomRadius: NotchRadius.panel)
                .stroke(NotchTheme.openTopPanelBorderStroke(contrast: contrast), lineWidth: contrast == .increased ? 1.0 : 0.75)
        }
        .padding(.horizontal, shadowHorizontalPadding)
        .padding(.bottom, shadowBottomPadding)
        .sheet(isPresented: $store.isPreviewDrawerOpen) {
            FrontendPreviewDrawer(store: store)
        }
        .preferredColorScheme(.dark)
    }

    private func dismissPopovers() {
        NotificationCenter.default.post(name: .notchClosePopovers, object: nil)
    }

    // Short, non-interactive notices fit in the right wing without covering the editing area.
    private var headerNotice: String? {
        guard let notice = store.transientNotice, !store.isRecording, store.pendingDeletion == nil,
              notice.count <= 10, rightWingWidth >= 256, !hasSheet else { return nil }
        return notice
    }

    // MARK: - 底部撤销条与轻提示
    @ViewBuilder
    private var bottomToastOverlay: some View {
        if let pending = store.pendingDeletion {
            HStack(spacing: NotchSpace.sm) {
                Text(pending.toastMessage)
                    .font(NotchType.callout)
                    .foregroundStyle(NotchPalette.textPrimary)
                    .lineLimit(1)

                Rectangle()
                    .fill(NotchPalette.borderStrong)
                    .frame(width: 0.5, height: 12)

                Button {
                    store.undoPendingDeletion()
                } label: {
                    HStack(spacing: NotchSpace.xxs) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("撤销")
                            .font(NotchType.calloutSemibold)
                    }
                    .foregroundStyle(NotchPalette.accent)
                    .padding(.horizontal, NotchSpace.xs)
                    .padding(.vertical, 3)
                    .background(NotchPalette.selectedTint, in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous))
                }
                .buttonStyle(.plain)
                .notchFocusRing()

                NotchIconButton(systemName: "xmark", size: 22, helpText: "关闭") {
                    store.commitPendingDeletion()
                }
            }
            .padding(.leading, NotchSpace.sm)
            .padding(.trailing, NotchSpace.xs)
            .padding(.vertical, 5)
            .notchFloatingSurface(cornerRadius: NotchRadius.m, useMaterial: false)
            .padding(.horizontal, NotchSpace.sm)
            .padding(.bottom, store.selectedTab == .todo ? 56 : NotchSpace.sm)
            .transition(.opacity)
        } else if headerNotice == nil, let notice = store.transientNotice {
            Text(notice)
                .font(NotchType.callout)
                .foregroundStyle(NotchPalette.textPrimary)
                .padding(.horizontal, NotchSpace.sm)
                .padding(.vertical, 6)
                .notchFloatingSurface(cornerRadius: NotchRadius.m, useMaterial: false)
                .padding(.horizontal, NotchSpace.lg)
                .padding(.bottom, store.selectedTab == .todo ? 56 : NotchSpace.sm)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private var sheetOverlay: some View {
        if store.isAPIConfigSheetPresented {
            ZStack {
                Color.black.opacity(0.64)
                    .contentShape(Rectangle())
                    .onTapGesture { if !store.isSavingAPIConfiguration { store.isAPIConfigSheetPresented = false } }

                APIConfigSheetView(store: store) {
                    store.isAPIConfigSheetPresented = false
                }
                .padding(.top, headerHeight + NotchSpace.xxs)
                .padding(.bottom, NotchSpace.sm)
            }
            .transition(.opacity)
        } else if let recID = store.summarizingRecordingID,
                  let recording = store.recordings.first(where: { $0.id == recID }) {
            ZStack {
                Color.black.opacity(0.64)
                    .contentShape(Rectangle())
                    .onTapGesture { if !store.isGeneratingSummary { store.closeRecordingSummarySheet() } }

                RecordingSummarySheetView(store: store, recording: recording) {
                    store.closeRecordingSummarySheet()
                }
                .padding(.top, headerHeight + NotchSpace.xxs)
                .padding(.bottom, NotchSpace.sm)
            }
            .transition(.opacity)
        }
    }

    // MARK: - 顶栏：左翼等宽分段 Tab + 中央刘海唇线 + 右翼统一控制区
    private var unifiedNotchHeader: some View {
        HStack(spacing: 0) {
            leftSegmentedTabs
                .padding(.horizontal, NotchSpace.sm)
                .frame(width: leftWingWidth)

            ZStack(alignment: .top) {
                Color.clear
                    .frame(width: centerNotchReserveWidth, height: headerHeight)

                OpenTopPanelBorderShape(bottomRadius: NotchRadius.m)
                    .stroke(
                        NotchTheme.notchLipStroke(contrast: contrast),
                        lineWidth: contrast == .increased ? 1.0 : 0.75
                    )
                    .frame(width: centerNotchReserveWidth, height: min(headerHeight, geometry.notchHeight + 2))
            }
            .frame(width: centerNotchReserveWidth, height: headerHeight)
            .allowsHitTesting(false)

            HStack(spacing: NotchSpace.xs) {
                Spacer(minLength: NotchSpace.xxs)

                if let notice = headerNotice {
                    Text(notice)
                        .font(NotchType.callout)
                        .foregroundStyle(NotchPalette.textSecondary)
                        .lineLimit(1)
                        .notchPageChange(id: notice)
                }
                if store.isRecording {
                    recordingStatusPill
                }

                if store.services.isMockMode {
                    mockDrawerButton
                }

                settingsTabButton
            }
            .padding(.trailing, NotchSpace.sm)
            .frame(width: rightWingWidth, alignment: .leading)
        }
    }

    private var leftSegmentedTabs: some View {
        let outerShape = Capsule(style: .circular)
        return HStack(spacing: 2) {
            ForEach(WorkspaceTab.defaultLandingCandidates) { tab in
                HeaderSegmentButton(
                    tab: tab,
                    layout: HeaderTabLayout(wing: leftWingWidth),
                    isSelected: store.selectedTab == tab,
                    reduceMotion: reduceMotion
                ) {
                    selectTab(tab)
                }
            }
        }
        .padding(2)
        .frame(height: NotchTheme.controlHeight)
        .background(NotchPalette.surface1, in: outerShape)
        .overlay(
            outerShape.strokeBorder(NotchPalette.borderColor(for: contrast), lineWidth: 0.75)
        )
    }

    private var recordingStatusPill: some View {
        let paused = store.isRecordingPaused
        let dotColor = paused ? NotchPalette.warning : NotchPalette.recording
        let shape = Capsule(style: .circular)
        return Button {
            selectTab(.recordings)
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                Text(
                    paused
                        ? "已暂停 \(NotchFormatters.clockDuration(store.recordingElapsed))"
                        : NotchFormatters.clockDuration(store.recordingElapsed)
                )
                .font(NotchType.captionMono)
                .monospacedDigit()
            }
            .foregroundStyle(paused ? NotchPalette.textSecondary : NotchPalette.textPrimary)
            .padding(.horizontal, 10)
            .frame(height: NotchTheme.controlHeight)
            .background(
                paused ? NotchPalette.surface1 : NotchPalette.recording.opacity(0.14),
                in: shape
            )
            .overlay(
                shape.strokeBorder(
                    paused ? NotchPalette.borderColor(for: contrast) : NotchPalette.recording.opacity(0.35),
                    lineWidth: 0.75
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .notchFocusRing(radius: NotchRadius.pill)
        .accessibilityLabel(paused ? "录音已暂停" : "正在录音")
        .accessibilityValue(NotchFormatters.clockDuration(store.recordingElapsed))
        .help("切换到录音页")
    }

    private var mockDrawerButton: some View {
        NotchIconButton(
            systemName: "slider.horizontal.3",
            isSelected: store.isPreviewDrawerOpen,
            helpText: "Mock 调试面板"
        ) {
            store.isPreviewDrawerOpen = true
        }
    }

    private var settingsTabButton: some View {
        SettingsHeaderButton(
            compact: rightWingWidth < 248 || (store.isRecording && rightWingWidth < 282),
            isSelected: store.selectedTab == .settings,
            reduceMotion: reduceMotion
        ) {
            selectTab(.settings)
        }
    }

    private func selectTab(_ tab: WorkspaceTab) {
        guard tab != store.selectedTab, !hasSheet else { return }
        store.selectedTab = tab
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
