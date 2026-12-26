import AppKit
import Foundation
import NotchPanelCore
import SwiftUI

/// 显式指向原生 SwiftUI.State 属性包装器，兼容仅安装 Command Line Tools（无完整 Xcode）的本机 Swift 6.4 构建环境
public typealias ViewState<Value> = SwiftUI.State<Value>

/// 墨岩设计体系外观入口：对外保留存量静态属性名，内部全部收口至 NotchPalette / NotchRadius / NotchSpace / NotchMotion。
public enum NotchTheme {
    // MARK: - 尺寸与严格同心圆角体系
    public static let panelWidth: CGFloat = 840
    public static let panelHeight: CGFloat = 468
    public static let outerCornerRadius: CGFloat = NotchRadius.panel // 22pt
    public static let outerPadding: CGFloat = NotchSpace.xs          // 8pt（满足同心圆角 22 - 8 = 14pt）
    public static let cardCornerRadius: CGFloat = outerCornerRadius - outerPadding // 14pt
    public static let cardPadding: CGFloat = NotchSpace.sm           // 12pt
    public static let controlCornerRadius: CGFloat = NotchRadius.s   // 8pt
    /// 统一交互控件标准高度（按钮、下拉框、分段控件、输入框完全对齐）
    public static let controlHeight: CGFloat = 28
    /// 笔记和录音历史列表共用双行节奏。
    static let sidebarRowHeight: CGFloat = 48
    static let sidebarLineSpacing: CGFloat = 3
    public static let settingsDropdownWidth: CGFloat = 180
    public static let settingsCompactDropdownWidth: CGFloat = 128
    /// 全应用唯一交互信号色（Signal Blue）
    public static let controlAccent = NotchPalette.accent

    // MARK: - 墨岩主底与表面阶梯
    public static let notchBlack = Color.black
    public static let canvasGraphite = NotchPalette.canvas
    public static let surfaceGraphite = NotchPalette.surface1
    public static let surfaceHover = NotchPalette.surface2
    public static let surfaceSelected = NotchPalette.surface2
    public static let popoverGraphite = NotchPalette.surface3

    public static let cardSurface = NotchPalette.surface1
    public static let cardSurfaceHover = NotchPalette.surface1
    public static let cardSurfaceSelected = NotchPalette.surface2
    public static let hairlineBorder = NotchPalette.borderHairline
    public static let subtleBorder = NotchPalette.separator

    // MARK: - 文字对比层级
    public static let textPrimary = NotchPalette.textPrimary
    public static let textSecondary = NotchPalette.textSecondary
    public static let textTertiary = NotchPalette.textTertiary
    public static let textCompleted = NotchPalette.textDisabled

    // MARK: - 语义色映射
    public static let recordingAmber = NotchPalette.recordingAmber
    public static let recordingCrimson = NotchPalette.recording
    public static let quotaNormal = NotchPalette.accent
    public static let contextNormal = NotchPalette.success
    public static let warningAmber = NotchPalette.warning
    public static let criticalCoral = NotchPalette.danger
    public static let completionPulse = NotchPalette.completionPulse
    public static let quotaFull = NotchPalette.quotaFull
    public static let quotaSufficient = NotchPalette.quotaSufficient
    public static let quotaModerate = NotchPalette.quotaModerate
    public static let quotaLow = NotchPalette.quotaLow
    public static let claudeLavender = NotchPalette.claudeLavender
    public static let completedCheckMuted = Color.white.opacity(0.28)

    public static func agentAccentColor(for source: AgentSource) -> Color {
        switch source {
        case .codex: return NotchPalette.accent
        case .claude: return NotchPalette.claudeLavender
        case .antigravity: return NotchPalette.success
        }
    }

    public static func quotaTierColor(for tier: AgentQuotaTier) -> Color {
        switch tier {
        case .full: return NotchPalette.quotaFull
        case .sufficient: return NotchPalette.quotaSufficient
        case .moderate: return NotchPalette.quotaModerate
        case .low: return NotchPalette.quotaLow
        }
    }

    public static func quotaColor(remainingPercent: Double) -> Color {
        quotaTierColor(for: AgentQuotaTier.from(remainingPercent: remainingPercent))
    }

    public static func agentQuotaBarColor(source: AgentSource, percent: Double) -> Color {
        quotaTierColor(for: AgentQuotaTier.from(usedPercent: percent))
    }

    public static func connectionColor(for state: AgentConnectionState) -> Color {
        switch state {
        case .connected: return NotchPalette.success
        case .waitingQuota: return NotchPalette.warning
        case .waitingSession: return NotchPalette.textSecondary
        case .missingData: return NotchPalette.danger
        case .disabled: return NotchPalette.textDisabled
        }
    }

    public static func priorityColor(_ priority: String) -> Color {
        switch priority {
        case "P0": return NotchPalette.danger
        case "P1": return NotchPalette.warning
        case "P2": return NotchPalette.accent
        default: return NotchPalette.success
        }
    }

    public static func quotaColor(for percent: Double) -> Color {
        quotaTierColor(for: AgentQuotaTier.from(usedPercent: percent))
    }

    public static func contextColor(for percent: Double) -> Color {
        if percent >= 82 { return NotchPalette.danger }
        if percent >= 60 { return NotchPalette.warning }
        return NotchPalette.success
    }

    // MARK: - 面板开口 U 型外描边与刘海品牌唇线
    public static func openTopPanelBorderStroke(contrast: ColorSchemeContrast = .standard) -> LinearGradient {
        let boost: Double = contrast == .increased ? 2.2 : 1.0
        return LinearGradient(
            stops: [
                .init(color: Color.white.opacity(0.0), location: 0.0),
                .init(color: Color.white.opacity(min(0.28, 0.05 * boost)), location: 0.14),
                .init(color: Color.white.opacity(min(0.32, 0.08 * boost)), location: 0.65),
                .init(color: Color.white.opacity(min(0.36, 0.10 * boost)), location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    public static var openTopPanelBorderStroke: LinearGradient {
        openTopPanelBorderStroke(contrast: .standard)
    }

    public static func notchLipStroke(contrast: ColorSchemeContrast = .standard) -> LinearGradient {
        let boost: Double = contrast == .increased ? 1.8 : 1.0
        return LinearGradient(
            stops: [
                .init(color: Color.white.opacity(0.0), location: 0.0),
                .init(color: Color.white.opacity(min(0.32, 0.09 * boost)), location: 0.25),
                .init(color: Color.white.opacity(min(0.40, 0.16 * boost)), location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    public static func cardSpecularStroke(
        highlighted: Bool = false,
        contrast: ColorSchemeContrast = .standard
    ) -> LinearGradient {
        let topAlpha: Double = contrast == .increased
            ? (highlighted ? 0.50 : 0.35)
            : (highlighted ? 0.28 : 0.16)
        let midAlpha: Double = contrast == .increased
            ? (highlighted ? 0.36 : 0.28)
            : (highlighted ? 0.16 : 0.065)
        return LinearGradient(
            stops: [
                .init(color: Color.white.opacity(topAlpha), location: 0.0),
                .init(color: Color.white.opacity(midAlpha), location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// 顶部纯黑刘海自然延展至 #0E0F11 墨岩主底（降低透明度偏好开启时切换为全不透明底）
    public static func graphitePanelTint(
        notchHeight: CGFloat,
        totalHeight: CGFloat,
        reduceTransparency: Bool = false
    ) -> LinearGradient {
        let notchStop = min(0.13, max(0.02, (notchHeight - 8) / max(totalHeight, 1)))
        let blendStop = min(0.20, notchStop + 0.043)
        let bodyAlpha: Double = reduceTransparency ? 1.0 : 0.96
        return LinearGradient(
            stops: [
                .init(color: Color.black, location: 0.0),
                .init(color: Color.black.opacity(reduceTransparency ? 1.0 : 0.99), location: notchStop),
                .init(color: NotchPalette.canvas.opacity(bodyAlpha), location: blendStop),
                .init(color: NotchPalette.canvas.opacity(bodyAlpha), location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// 开口顶部 U 型描边路径：仅绘制左、底、右三边与底部圆角，绝不在顶部 y=0 处画白线
public struct OpenTopPanelBorderShape: Shape {
    public let bottomRadius: CGFloat

    public init(bottomRadius: CGFloat) {
        self.bottomRadius = bottomRadius
    }

    public func path(in rect: CGRect) -> Path {
        let inset: CGFloat = 0.5
        let r = min(bottomRadius, rect.width / 2, rect.height / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + inset, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + inset, y: rect.maxY - r))
        path.addArc(
            center: CGPoint(x: rect.minX + r, y: rect.maxY - r),
            radius: r - inset,
            startAngle: .degrees(180),
            endAngle: .degrees(90),
            clockwise: true
        )
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.maxY - inset))
        path.addArc(
            center: CGPoint(x: rect.maxX - r, y: rect.maxY - r),
            radius: r - inset,
            startAngle: .degrees(90),
            endAngle: .degrees(0),
            clockwise: true
        )
        path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.minY))
        return path
    }
}

/// 统一精密短时间与数字格式化工具
public enum NotchFormatters {
    public static func shortRelativeDate(_ date: Date, relativeTo now: Date = Date(), calendar: Calendar = .current) -> String {
        let timeStr = timeOnly(date)
        if calendar.isDate(date, inSameDayAs: now) {
            return "今天 \(timeStr)"
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow) {
            return "明天 \(timeStr)"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天 \(timeStr)"
        }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "M/d HH:mm"
        return fmt.string(from: date)
    }

    public static func timeOnly(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "HH:mm"
        return fmt.string(from: date)
    }

    public static func clockDuration(_ seconds: TimeInterval) -> String {
        let total = seconds.isFinite && seconds > 0 && seconds < Double(Int.max) ? Int(seconds) : 0
        if total >= 3600 {
            return String(format: "%lld:%02lld:%02lld", total / 3600, total / 60 % 60, total % 60)
        }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// 墨岩卡片修饰器：以 surface1 与精确 0.75pt 描边分层，零卡片阴影，支持增强对比度与减少动态效果。
public struct ObsidianCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let isHovered: Bool
    let isSelected: Bool
    let accentGlow: Color?

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    if isSelected {
                        shape.fill(NotchPalette.rowSelection)
                    } else {
                        shape.fill(NotchPalette.cardFill)
                    }

                    if isHovered && !isSelected {
                        shape.fill(NotchPalette.hoverOverlay)
                    }

                    if let glow = accentGlow {
                        RadialGradient(
                            colors: [glow.opacity(isHovered ? 0.045 : 0.024), Color.clear],
                            center: .topLeading,
                            startRadius: 2,
                            endRadius: 120
                        )
                        .clipShape(shape)
                        .allowsHitTesting(false)
                    }
                }
                .animation(reduceMotion ? nil : NotchMotion.fast, value: isHovered)
                .animation(reduceMotion ? nil : NotchMotion.fast, value: isSelected)
            }
            .overlay {
                shape.strokeBorder(
                    NotchTheme.cardSpecularStroke(highlighted: isHovered || isSelected, contrast: contrast),
                    lineWidth: contrast == .increased ? 1.0 : 0.75
                )
                .animation(reduceMotion ? nil : NotchMotion.fast, value: isHovered)
                .animation(reduceMotion ? nil : NotchMotion.fast, value: isSelected)
                .allowsHitTesting(false)
            }
    }
}

/// 在非激活悬浮面板（`.nonactivatingPanel`）下同步原生文本光标，避免系统跳过未激活应用的 cursorRect。
@MainActor
public final class InputCursorCoordinator {
    public static let shared = InputCursorCoordinator()
    private var iBeamCount = 0

    public var hasActiveIBeam: Bool { iBeamCount > 0 }

    public func enterIBeam() {
        iBeamCount += 1
        NSCursor.iBeam.set()
    }

    public func leaveIBeam() {
        iBeamCount = max(0, iBeamCount - 1)
        if iBeamCount == 0 {
            NSCursor.arrow.set()
        }
    }

    public func reset() {
        iBeamCount = 0
        NSCursor.arrow.set()
    }
}

private struct IBeamCursorModifier: ViewModifier {
    let enabled: Bool
    @ViewState private var isHolding = false

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                updateHold(hovering && enabled)
            }
            .onChange(of: enabled) { _, newValue in
                if !newValue { updateHold(false) }
            }
            .onDisappear {
                updateHold(false)
            }
    }

    private func updateHold(_ shouldHold: Bool) {
        guard shouldHold != isHolding else { return }
        isHolding = shouldHold
        if shouldHold {
            InputCursorCoordinator.shared.enterIBeam()
        } else {
            InputCursorCoordinator.shared.leaveIBeam()
        }
    }
}

extension View {
    public func notchSwitchStyle() -> some View {
        self
            .labelsHidden()
            .toggleStyle(NotchSwitchToggleStyle())
    }

    public func iBeamCursor(enabled: Bool = true) -> some View {
        modifier(IBeamCursorModifier(enabled: enabled))
    }

    public func obsidianCard(
        cornerRadius: CGFloat = NotchTheme.cardCornerRadius,
        isHovered: Bool = false,
        isSelected: Bool = false,
        accentGlow: Color? = nil
    ) -> some View {
        modifier(
            ObsidianCardModifier(
                cornerRadius: cornerRadius,
                isHovered: isHovered,
                isSelected: isSelected,
                accentGlow: accentGlow
            )
        )
    }
}
