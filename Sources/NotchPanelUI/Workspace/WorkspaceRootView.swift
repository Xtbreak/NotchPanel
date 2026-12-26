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

    @Namespace private var tabNamespace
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
            bottomLeadingRadius: NotchRadius.panel,
            bottomTrailingRadius: NotchRadius.panel,
            topTrailingRadius: 0,
            style: .continuous
        )

        VStack(spacing: 0) {
            unifiedNotchHeader
                .frame(height: headerHeight)

            ZStack(alignment: .bottom) {
                ZStack {
                    tabContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(store.selectedTab)
                        .transition(tabTransition)
                }
                .animation(reduceMotion ? NotchMotion.fast : NotchMotion.expoOut(duration: 0.18), value: store.selectedTab)

                bottomToastOverlay
            }
            .animation(
                NotchMotion.resolve(NotchMotion.base, reduceMotion: reduceMotion),
                value: store.pendingDeletion != nil
            )
            .animation(
                NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion),
                value: store.transientNotice
            )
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
        .overlay { sheetOverlay }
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
                    withAnimation(NotchMotion.resolve(NotchMotion.base, reduceMotion: reduceMotion)) {
                        store.undoPendingDeletion()
                    }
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

                NotchIconButton(systemName: "xmark", size: 22, helpText: "关闭") {
                    withAnimation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion)) {
                        store.commitPendingDeletion()
                    }
                }
            }
            .padding(.leading, NotchSpace.sm)
            .padding(.trailing, NotchSpace.xs)
            .padding(.vertical, 5)
            .notchFloatingSurface(cornerRadius: NotchRadius.m, useMaterial: false)
            .padding(.bottom, NotchSpace.sm)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        } else if let notice = store.transientNotice {
            Text(notice)
                .font(NotchType.callout)
                .foregroundStyle(NotchPalette.textPrimary)
                .padding(.horizontal, NotchSpace.sm)
                .padding(.vertical, 6)
                .notchFloatingSurface(cornerRadius: NotchRadius.m, useMaterial: false)
                .padding(.bottom, NotchSpace.sm)
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private var sheetOverlay: some View {
        if store.isAPIConfigSheetPresented {
            ZStack {
                Color.black.opacity(0.64)
                    .contentShape(Rectangle())
                    .onTapGesture { store.isAPIConfigSheetPresented = false }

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
                    .onTapGesture { store.closeRecordingSummarySheet() }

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
        let outerShape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        return HStack(spacing: 2) {
            ForEach(WorkspaceTab.defaultLandingCandidates) { tab in
                HeaderSegmentButton(
                    tab: tab,
                    isSelected: store.selectedTab == tab,
                    namespace: tabNamespace,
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
        let shape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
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
            isSelected: store.selectedTab == .settings,
            reduceMotion: reduceMotion
        ) {
            selectTab(.settings)
        }
    }

    private func selectTab(_ tab: WorkspaceTab) {
        withAnimation(NotchMotion.resolve(NotchMotion.base, reduceMotion: reduceMotion)) {
            store.selectedTab = tab
        }
    }

    private var tabTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 4)).animation(NotchMotion.expoOut(duration: 0.18)),
            removal: .opacity.animation(NotchMotion.fast)
        )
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

private struct HeaderSegmentButton: View {
    let tab: WorkspaceTab
    let isSelected: Bool
    let namespace: Namespace.ID
    let reduceMotion: Bool
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var isHovered = false

    var body: some View {
        let innerShape = RoundedRectangle(cornerRadius: NotchRadius.s - 2, style: .continuous)
        let fgColor = isSelected
            ? NotchPalette.textPrimary
            : (isHovered ? NotchPalette.textPrimary.opacity(0.88) : NotchPalette.textSecondary)

        Button(action: action) {
            HStack(spacing: NotchSpace.xxs) {
                Image(systemName: tab.symbolName)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                Text(tab.title)
                    .font(isSelected ? NotchType.calloutSemibold : NotchType.callout)
                    .lineLimit(1)
            }
            .foregroundStyle(fgColor)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if isSelected {
                    innerShape
                        .fill(NotchPalette.surface2)
                        .overlay(innerShape.strokeBorder(NotchPalette.borderColor(for: contrast), lineWidth: 0.75))
                        .matchedGeometryEffect(id: "activeHeaderSegment", in: namespace)
                        .transaction { if reduceMotion { $0.animation = nil } }
                } else if isHovered {
                    innerShape.fill(NotchPalette.hoverOverlay)
                }
            }
            .contentShape(innerShape)
        }
        .buttonStyle(NotchPressStyle(scale: NotchMotion.tabPressScale))
        .onHover { hovering in
            withAnimation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}

private struct SettingsHeaderButton: View {
    let isSelected: Bool
    let reduceMotion: Bool
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        let fgColor = isSelected
            ? NotchPalette.accent
            : (isHovered ? NotchPalette.textPrimary : NotchPalette.textSecondary)

        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: WorkspaceTab.settings.symbolName)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                Text(WorkspaceTab.settings.title)
                    .font(isSelected ? NotchType.calloutSemibold : NotchType.callout)
                    .lineLimit(1)
            }
            .foregroundStyle(fgColor)
            .padding(.horizontal, 10)
            .frame(height: NotchTheme.controlHeight)
            .background(
                isSelected
                    ? NotchPalette.selectedTint
                    : (isHovered ? NotchPalette.surface2 : NotchPalette.surface1),
                in: shape
            )
            .overlay(
                shape.strokeBorder(
                    isSelected
                        ? NotchPalette.accent.opacity(0.35)
                        : NotchPalette.borderColor(for: contrast, strong: isHovered),
                    lineWidth: 0.75
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}
