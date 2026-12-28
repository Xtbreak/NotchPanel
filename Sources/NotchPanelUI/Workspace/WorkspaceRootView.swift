import NotchPanelCore
import SwiftUI

/// 刘海一体顶栏与深灰工作台。
/// 开口顶部 U 型描边从几何根源杜绝顶部白边；纯黑刘海平滑延展至深色主底。
public struct WorkspaceRootView: View {
    @Bindable public var store: AppStore
    public let geometry: NotchGeometrySnapshot
    public let panelFrame: CGRect
    let shadowHorizontalPadding: CGFloat
    let shadowBottomPadding: CGFloat

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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

    private var inlineReminder: TodoReminderEvent? {
        guard let id = store.inlineReminderID, let reminder = store.activeReminder, reminder.id == id else { return nil }
        return reminder
    }

    private var reminderInset: CGFloat {
        inlineReminder == nil ? 0 : TodoReminderToastView.inlineHeight
    }

    private var compactHeight: Bool {
        panelFrame.height - headerHeight - reminderInset < 348
    }

    // 跨屏调整时仅改变滚动方向和布局尺寸。换掉容器会连带销毁待办草稿和原生编辑焦点。
    private var sizedContent: some View {
        let width = panelFrame.width
        let height = panelFrame.height - headerHeight - reminderInset
        let horizontal: Axis.Set = width < 610 ? .horizontal : []
        let vertical: Axis.Set = height < 258 ? .vertical : []
        let axes = horizontal.union(vertical)
        return ScrollView(axes) {
            tabContent
                .frame(width: max(width, 610), height: max(height, 258))
        }
        .notchScroll(axes)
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
                .notchPageChange(id: store.selectedTab, index: WorkspaceTab.allCases.firstIndex(of: store.selectedTab))
                .clipped()
                .overlay(alignment: .bottom) {
                    // 提示与列表分开更新，撤销时不让整个编辑区跟随弹动。
                    ZStack { bottomToastOverlay }
                        .animation(reduceMotion ? nil : NotchMotion.fast, value: store.pendingDeletion != nil)
                        .animation(reduceMotion ? nil : NotchMotion.fast, value: store.transientNotice != nil)
                        .allowsHitTesting(store.pendingDeletion != nil)
                }
                .padding(.bottom, reminderInset)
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
        .tint(NotchPalette.accent)
        .disabled(hasSheet)
        .accessibilityHidden(hasSheet)
        .overlay {
            ZStack { sheetOverlay }
                // 关闭时马上移除输入控件，避免正在消失的原生编辑器继续吞键。仅背景淡出。
                .animation(hasSheet && !reduceMotion ? NotchMotion.layerChange : nil, value: hasSheet)
                .allowsHitTesting(hasSheet)
                .accessibilityHidden(!hasSheet)
                .accessibilityAddTraits(.isModal)
        }
        .onChange(of: store.selectedTab) { _, _ in dismissPopovers() }
        .onChange(of: hasSheet) { _, presented in
            if presented { dismissPopovers() }
        }
        .overlay(alignment: .bottom) {
            ZStack {
                if let event = inlineReminder {
                    ReminderToastHostView(store: store, event: event, inline: true)
                        .transition(NotchMotion.arrival(reduceMotion: reduceMotion))
                }
            }
            .animation(inlineReminder != nil && !reduceMotion ? NotchMotion.layerChange : nil, value: inlineReminder?.id)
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
            .transition(NotchMotion.arrival(reduceMotion: reduceMotion))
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
        Color.black.opacity(hasSheet ? 0.60 : 0)
            .animation(reduceMotion ? nil : NotchMotion.fast, value: hasSheet)
            .contentShape(Rectangle())
            .onTapGesture {
                if store.isAPIConfigSheetPresented {
                    if !store.isSavingAPIConfiguration { store.isAPIConfigSheetPresented = false }
                } else if !store.isGeneratingSummary {
                    store.closeRecordingSummarySheet()
                }
            }

        if hasSheet {
            Group {
                if store.isAPIConfigSheetPresented {
                    APIConfigSheetView(store: store, compact: compactHeight, stacked: panelFrame.width < 592) {
                        store.isAPIConfigSheetPresented = false
                    }
                } else if let recID = store.summarizingRecordingID,
                          let recording = store.recordings.first(where: { $0.id == recID }) {
                    RecordingSummarySheetView(
                        store: store,
                        recording: recording,
                        compact: compactHeight
                    ) {
                        store.closeRecordingSummarySheet()
                    }
                }
            }
            .padding(.top, headerHeight + NotchSpace.xxs)
            .padding(.bottom, NotchSpace.sm + reminderInset)
            .transition(NotchMotion.arrival(reduceMotion: reduceMotion))
        }
    }

    // MARK: - 顶栏：左翼等宽分段 Tab + 中央刘海唇线 + 右翼统一控制区
    private var unifiedNotchHeader: some View {
        HStack(spacing: 0) {
            leftSegmentedTabs
                .padding(.horizontal, leftWingWidth < 140 ? NotchSpace.xxs : NotchSpace.sm)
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

            HStack(spacing: rightWingWidth < 150 ? NotchSpace.xxs : NotchSpace.xs) {
                Spacer(minLength: NotchSpace.xxs)

                if let notice = headerNotice {
                    Text(notice)
                        .font(NotchType.callout)
                        .foregroundStyle(NotchPalette.textSecondary)
                        .lineLimit(1)
                        .contentTransition(.identity)
                }
                if store.isRecording {
                    WorkspaceRecordingPill(store: store) { selectTab(.recordings) }
                }

                if store.services.isMockMode && (rightWingWidth >= 116 || !store.isRecording) {
                    mockDrawerButton
                }

                settingsTabButton
            }
            .padding(.trailing, rightWingWidth < 150 ? NotchSpace.xxs : NotchSpace.sm)
            .frame(width: rightWingWidth, alignment: .leading)
        }
    }

    private var leftSegmentedTabs: some View {
        HeaderTabs(
            selection: store.selectedTab,
            layout: HeaderTabLayout(wing: leftWingWidth),
            action: selectTab
        )
    }

    private var mockDrawerButton: some View {
        NotchIconButton(
            systemName: "hammer",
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
                .environment(\.recordingLayout, RecordingLayout(
                    width: max(panelFrame.width, 610),
                    contentHeight: max(panelFrame.height - headerHeight - reminderInset, 258)
                ))
        case .notes:
            NotesWorkspaceView(store: store)
        case .clipboard:
            ClipboardWorkspaceView(store: store)
        case .settings:
            SettingsWorkspaceView(store: store, compact: compactHeight) { store.isAPIConfigSheetPresented = true }
        }
    }
}

/// 时间变化只更新右侧状态，避免重新构造导航和整页内容。
private struct WorkspaceRecordingPill: View {
    let store: AppStore
    let action: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let paused = store.isRecordingPaused
        let time = NotchFormatters.clockDuration(store.recordingElapsed)
        let shape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        Button(action: action) {
            HStack(spacing: 5) {
                if paused {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(NotchPalette.warning)
                } else {
                    Circle().fill(NotchPalette.recording).frame(width: 6, height: 6)
                }
                ViewThatFits(in: .horizontal) {
                    if paused { Text("已暂停 \(time)").fixedSize() }
                    Text(time).fixedSize()
                    // 极窄屏幕仍保留独立的录音入口，完整时间可从辅助功能和悬停提示获取。
                    Color.clear.frame(width: 0, height: 1)
                }
                .font(NotchType.captionMono)
                .monospacedDigit()
                .lineLimit(1)
            }
            .foregroundStyle(NotchPalette.textPrimary)
            .padding(.horizontal, 9)
            .frame(minWidth: NotchTheme.controlHeight, minHeight: NotchTheme.controlHeight)
            .background(paused ? NotchPalette.surface1 : NotchPalette.recording.opacity(0.14), in: shape)
            .overlay {
                shape.strokeBorder(
                    paused ? NotchPalette.borderColor(for: contrast) : NotchPalette.recording.opacity(0.35),
                    lineWidth: 0.75
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(NotchPressStyle(scale: NotchMotion.tabPressScale))
        .notchFocusRing(radius: NotchRadius.pill)
        .accessibilityLabel(paused ? "录音已暂停" : "正在录音")
        .accessibilityValue(time)
        .help("\(paused ? "已暂停" : "录音中") \(time) · 切换到录音页")
    }
}
