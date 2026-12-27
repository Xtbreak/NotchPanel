import NotchPanelCore
import SwiftUI

/// 刘海常驻微交互条：
/// - 总宽度固定为 physicalNotchWidth + 28pt，右侧严格 0pt 贴合物理刘海
/// - 左侧 22pt 固定黑底内居中排布同心额度环（单来源粗单环，双来源外环 + 内环），录音指示灯置于环心
/// - 额度环用弧长和明度表示剩余量，耗尽后以虚线区分未知额度
/// - 开始录音时环心指示灯清晰闪 1 下后常亮，结束录音时快闪 2 下后熄灭
/// - 对应 AI 回复完成时，仅该来源所在环独立闪烁 2 秒
public struct NotchBarView: View {
    public let geometry: NotchGeometrySnapshot
    public let isRecording: Bool
    public let isRecordingPaused: Bool
    public let isAIMonitorEnabled: Bool
    public let barSlots: [AgentQuotaBarSlot]
    public let completionEvent: AgentCompletionEvent?
    public let onTap: () -> Void
    public let onHoverChange: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var recordingDotOpacity: Double = 0
    @ViewState private var recordingDotScale: CGFloat = 1.0
    @ViewState private var recordingDotGlow: Double = 0
    @ViewState private var recordingFlashTask: Task<Void, Never>?
    @ViewState private var notifyingSources: Set<AgentSource> = []
    @ViewState private var blinkBrightness: [AgentSource: Double] = [:]
    @ViewState private var blinkTasks: [AgentSource: Task<Void, Never>] = [:]

    public init(
        geometry: NotchGeometrySnapshot,
        isRecording: Bool,
        isRecordingPaused: Bool = false,
        isAIMonitorEnabled: Bool,
        barSlots: [AgentQuotaBarSlot],
        completionEvent: AgentCompletionEvent?,
        onTap: @escaping () -> Void,
        onHoverChange: @escaping (Bool) -> Void
    ) {
        self.geometry = geometry
        self.isRecording = isRecording
        self.isRecordingPaused = isRecordingPaused
        self.isAIMonitorEnabled = isAIMonitorEnabled
        self.barSlots = barSlots
        self.completionEvent = completionEvent
        self.onTap = onTap
        self.onHoverChange = onHoverChange
    }

    private var activeSlots: [AgentQuotaBarSlot] {
        isAIMonitorEnabled ? Array(barSlots.prefix(2)) : []
    }

    private var statusDescription: String {
        var labels = [isRecording ? (isRecordingPaused ? "录音已暂停" : "正在录音") : "未录音"]
        for slot in activeSlots {
            let remaining = slot.remainingPercent.map { "剩余 \(Int($0.rounded()))%" } ?? "额度未知"
            labels.append(slot.source.displayName + remaining)
        }
        return labels.joined(separator: "，")
    }

    public var body: some View {
        let bottomRadius = min(10, floor(geometry.notchHeight * 0.34))
        return ZStack(alignment: .leading) {
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: bottomRadius,
                bottomTrailingRadius: bottomRadius,
                topTrailingRadius: 0,
                style: .continuous
            )
            .fill(NotchTheme.notchBlack)

            // 左侧固定 28pt 指示区：左侧 6pt 纯黑留白 + 22pt 同心额度环与环心录音指示灯
            HStack(spacing: 0) {
                Color.clear
                    .frame(width: NotchGeometrySnapshot.ringLeadingPadding)

                ZStack {
                    concentricRingsLayer
                    centerRecordingDot
                }
                .frame(
                    width: NotchGeometrySnapshot.fixedLeftExtension - NotchGeometrySnapshot.ringLeadingPadding,
                    height: geometry.notchHeight
                )
            }
            .frame(width: NotchGeometrySnapshot.fixedLeftExtension, height: geometry.notchHeight)
        }
        .frame(
            width: geometry.collapsedBarFrame.width,
            height: geometry.collapsedBarFrame.height
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("NotchPanel 工作台")
        .accessibilityValue(statusDescription)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
        .onTapGesture {
            onTap()
        }
        .onAppear { settleRecordingDot() }
        .onDisappear {
            settleRecordingDot()
            cancelBlinks(except: [])
        }
        .onChange(of: reduceMotion) { _, reduced in
            guard reduced else { return }
            settleRecordingDot()
            cancelBlinks(except: [])
        }
        .onChange(of: activeSlots.map(\.source)) { _, sources in
            cancelBlinks(except: sources)
        }
        .onChange(of: isRecording) { oldValue, newValue in
            guard oldValue != newValue else { return }
            if newValue {
                triggerRecordingStartFlash()
            } else {
                triggerRecordingStopDoubleFlash()
            }
        }
        .onChange(of: isRecordingPaused) { _, paused in
            guard isRecording else { return }
            recordingFlashTask?.cancel()
            recordingFlashTask = nil
            recordingDotScale = 1
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                recordingDotOpacity = paused ? 0.45 : 0.92
                recordingDotGlow = paused ? 0.15 : 0.45
            }
        }
        .onChange(of: completionEvent?.id) { _, newID in
            guard newID != nil, let event = completionEvent, isAIMonitorEnabled else { return }
            triggerCorrespondingBlink(for: event.source)
        }
    }

    @ViewBuilder
    private var concentricRingsLayer: some View {
        if activeSlots.count == 1, let single = activeSlots.first {
            // 单环：外径 16.0pt（路径 13.2pt + 线宽 2.8pt），内孔 10.4pt 容纳环心指示灯
            quotaRing(slot: single, pathDiameter: 13.2, lineWidth: 2.8)
        } else if activeSlots.count == 2 {
            // 同心双环：外环外径 19.5pt（路径 17.2pt + 线宽 2.3pt），1.1pt 纯黑环隙，内环外径 12.7pt（路径 10.6pt + 线宽 2.1pt）
            ZStack {
                quotaRing(slot: activeSlots[0], pathDiameter: 17.2, lineWidth: 2.3)
                quotaRing(slot: activeSlots[1], pathDiameter: 10.6, lineWidth: 2.1)
            }
        }
    }

    @ViewBuilder
    private var centerRecordingDot: some View {
        let dotSize: CGFloat = activeSlots.count == 2 ? 4.8 : 5.4
        Circle()
            .fill(NotchTheme.recordingAmber)
            .frame(width: dotSize, height: dotSize)
            .scaleEffect(recordingDotScale)
            .opacity(recordingDotOpacity)
            .shadow(
                color: NotchTheme.recordingAmber.opacity(recordingDotGlow),
                radius: recordingDotGlow > 0.6 ? 4.0 : 2.0
            )
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private func quotaRing(slot: AgentQuotaBarSlot, pathDiameter: CGFloat, lineWidth: CGFloat) -> some View {
        let isNotifying = notifyingSources.contains(slot.source)
        let brightness = blinkBrightness[slot.source] ?? 1.0
        let remaining = slot.remainingPercent
        let isExhausted = (remaining ?? 1) <= 0.5 && remaining != nil

        let tierColor: Color = {
            if let remaining {
                return NotchTheme.quotaColor(remainingPercent: remaining)
            }
            return Color.white.opacity(0.36)
        }()

        // 亮色圆弧代表剩余用量（100% 满环，从右侧顺时针消耗，剩余保留在左侧）
        let normalProgress: CGFloat = {
            guard let remaining else { return 0.12 }
            if remaining <= 0.5 { return 0 }
            return max(0.06, min(1.0, CGFloat(remaining / 100.0)))
        }()

        let ringProgress: CGFloat = isNotifying && !reduceMotion ? 1.0 : normalProgress
        let strokeColor: Color = isNotifying ? NotchTheme.quotaFull : tierColor
        let ringOpacity: Double = isNotifying ? (0.16 + 0.84 * brightness) : 1.0
        let glowColor: Color = isNotifying ? NotchTheme.quotaFull : tierColor
        // 每圈六段，环径、通知与录音指示位置保持不变。
        let showEmpty = isExhausted && !isNotifying
        let dash = CGFloat.pi * pathDiameter / 12
        let trackColor: Color = showEmpty
            ? NotchTheme.quotaLow.opacity(0.72)
            : Color.white.opacity(remaining == nil ? 0.14 : 0.18)

        ZStack {
            Circle()
                .stroke(trackColor, style: StrokeStyle(lineWidth: lineWidth, dash: showEmpty ? [dash, dash] : []))

            // 保留同一条弧，耗尽时也能从原位置收回。消息拉满和回落沿用通知本身的时序。
            Circle()
                .trim(from: 1 - ringProgress, to: 1)
                .stroke(
                    strokeColor,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .opacity(ringProgress > 0 ? 1 : 0)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: normalProgress)
        }
        .frame(width: pathDiameter, height: pathDiameter)
        .opacity(ringOpacity)
        .overlay {
            if isNotifying {
                Circle()
                    .stroke(glowColor.opacity(0.85 * brightness), lineWidth: lineWidth + 1.0)
                    .frame(width: pathDiameter, height: pathDiameter)
                    .blur(radius: 2.0)
                    .allowsHitTesting(false)
            }
        }
    }

    private func settleRecordingDot() {
        recordingFlashTask?.cancel()
        recordingFlashTask = nil
        recordingDotScale = 1
        recordingDotOpacity = isRecording ? (isRecordingPaused ? 0.45 : 0.92) : 0
        recordingDotGlow = isRecording ? (isRecordingPaused ? 0.15 : 0.45) : 0
    }

    private func cancelBlinks(except sources: [AgentSource]) {
        for source in Array(blinkTasks.keys) where !sources.contains(source) {
            blinkTasks.removeValue(forKey: source)?.cancel()
            notifyingSources.remove(source)
            blinkBrightness.removeValue(forKey: source)
        }
    }

    /// 开始录音：环心指示灯清晰闪 1 下，随后稳定常亮
    private func triggerRecordingStartFlash() {
        guard !reduceMotion else { return settleRecordingDot() }
        recordingFlashTask?.cancel()
        recordingFlashTask = Task { @MainActor in
            guard !Task.isCancelled else { return }
            defer { if !Task.isCancelled { recordingFlashTask = nil } }

            withAnimation(.easeOut(duration: 0.08)) {
                recordingDotOpacity = 1.0
                recordingDotScale = 1.32
                recordingDotGlow = 0.95
            }
            try? await Task.sleep(for: .milliseconds(210))
            guard !Task.isCancelled else { return }

            withAnimation(.easeIn(duration: 0.09)) {
                recordingDotOpacity = 0.18
                recordingDotScale = 0.90
                recordingDotGlow = 0.10
            }
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }

            withAnimation(.easeOut(duration: 0.18)) {
                recordingDotOpacity = isRecordingPaused ? 0.45 : 0.92
                recordingDotScale = 1.0
                recordingDotGlow = isRecordingPaused ? 0.15 : 0.45
            }
        }
    }

    /// 结束录音：环心指示灯清晰快闪 2 下，随后熄灭
    private func triggerRecordingStopDoubleFlash() {
        guard !reduceMotion else { return settleRecordingDot() }
        recordingFlashTask?.cancel()
        recordingFlashTask = Task { @MainActor in
            guard !Task.isCancelled else { return }
            defer { if !Task.isCancelled { recordingFlashTask = nil } }

            // 先短促熄灭与常亮态拉开边界，再执行两次清晰明暗闪烁
            withAnimation(.easeIn(duration: 0.05)) {
                recordingDotOpacity = 0.0
                recordingDotScale = 0.85
                recordingDotGlow = 0
            }
            try? await Task.sleep(for: .milliseconds(75))

            for flashIndex in 0..<2 {
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.06)) {
                    recordingDotOpacity = 1.0
                    recordingDotScale = 1.30
                    recordingDotGlow = 0.95
                }
                try? await Task.sleep(for: .milliseconds(165))
                guard !Task.isCancelled else { return }

                withAnimation(.easeIn(duration: 0.07)) {
                    recordingDotOpacity = 0.0
                    recordingDotScale = 0.86
                    recordingDotGlow = 0
                }
                try? await Task.sleep(for: .milliseconds(flashIndex == 0 ? 135 : 120))
            }

            if !Task.isCancelled {
                recordingDotOpacity = 0
                recordingDotScale = 1.0
                recordingDotGlow = 0
            }
        }
    }

    /// 对应来源环消息通知：平滑拉满至 100% 满环 → 满环清晰闪烁约 2 秒 → 平滑收回原剩余弧度
    private func triggerCorrespondingBlink(for source: AgentSource) {
        guard activeSlots.contains(where: { $0.source == source }) else { return }
        let targetSource = source
        blinkTasks[targetSource]?.cancel()
        blinkTasks[targetSource] = Task { @MainActor in
            guard !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled { blinkTasks.removeValue(forKey: targetSource) }
            }

            // 1. 拉满至 100% 满环
            blinkBrightness[targetSource] = 1.0
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                _ = notifyingSources.insert(targetSource)
            }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }

            if reduceMotion {
                try? await Task.sleep(for: .milliseconds(1550))
            } else {
                // 2. 满环保持 100% 状态清晰闪烁 4 次
                for cycle in 0..<4 {
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeIn(duration: 0.08)) {
                        blinkBrightness[targetSource] = 0.14
                    }
                    try? await Task.sleep(for: .milliseconds(180))
                    guard !Task.isCancelled else { return }

                    withAnimation(.easeOut(duration: 0.08)) {
                        blinkBrightness[targetSource] = 1.0
                    }
                    try? await Task.sleep(for: .milliseconds(cycle < 3 ? 200 : 220))
                }
            }

            guard !Task.isCancelled else { return }
            // 3. 平滑收回至原本剩余额度弧度与颜色
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) {
                notifyingSources.remove(targetSource)
                blinkBrightness.removeValue(forKey: targetSource)
            }
        }
    }
}
