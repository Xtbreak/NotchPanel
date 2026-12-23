import AppKit
import Foundation
import NotchPanelCore
import SwiftUI

/// 显式指向原生 SwiftUI.State 属性包装器，兼容仅安装 Command Line Tools（无完整 Xcode）的本机 Swift 6.4 构建环境
public typealias ViewState<Value> = SwiftUI.State<Value>

/// 苹果原生近黑石墨玻璃设计体系（主底 #111214，卡片 #1B1D20，细微透明描边与克制景深）
public enum NotchTheme {
    // MARK: - 尺寸与严格同心圆角体系（内圆角 = 外圆角 - 内边距）
    public static let panelWidth: CGFloat = 840
    public static let panelHeight: CGFloat = 468
    public static let outerCornerRadius: CGFloat = 20
    public static let outerPadding: CGFloat = 10
    public static let cardCornerRadius: CGFloat = outerCornerRadius - outerPadding // 10pt
    public static let cardPadding: CGFloat = 10
    public static let controlCornerRadius: CGFloat = 7
    /// 统一交互控件标准尺寸（按钮、下拉框、徽章高度完全对齐）
    public static let controlHeight: CGFloat = 26
    public static let settingsDropdownWidth: CGFloat = 180
    public static let settingsCompactDropdownWidth: CGFloat = 128
    /// 全应用统一交互强调色（开关、选中态芯片统一使用）
    public static let controlAccent = Color(red: 0.28, green: 0.66, blue: 1.0)

    // MARK: - 近黑石墨主底与柔和浮层层级
    public static let notchBlack = Color.black
    /// 近黑石墨主底 (#111214)
    public static let canvasGraphite = Color(red: 0.067, green: 0.071, blue: 0.078)
    /// 卡片与浮层表面 (#1B1D20)
    public static let surfaceGraphite = Color(red: 0.106, green: 0.114, blue: 0.125)
    /// 悬停态微提亮 (#212428)
    public static let surfaceHover = Color(red: 0.129, green: 0.141, blue: 0.157)
    /// 选中态微提亮 (#272B30)
    public static let surfaceSelected = Color(red: 0.153, green: 0.169, blue: 0.188)
    /// 浮层弹出菜单底色 (#17191C)
    public static let popoverGraphite = Color(red: 0.090, green: 0.098, blue: 0.110)

    public static let cardSurface = surfaceGraphite.opacity(0.84)
    public static let cardSurfaceHover = surfaceHover.opacity(0.90)
    public static let cardSurfaceSelected = surfaceSelected.opacity(0.92)
    public static let hairlineBorder = Color.white.opacity(0.085)
    public static let subtleBorder = Color.white.opacity(0.055)

    // MARK: - 文字对比层级（主文字近白、次要柔和灰、元信息低对比灰）
    public static let textPrimary = Color(red: 0.94, green: 0.95, blue: 0.97)
    public static let textSecondary = Color(red: 0.62, green: 0.64, blue: 0.68)
    public static let textTertiary = Color(red: 0.42, green: 0.44, blue: 0.49)
    public static let textCompleted = Color(red: 0.34, green: 0.36, blue: 0.40)

    // MARK: - 温润克制的苹果暗色系统语义色
    public static let recordingAmber = Color(red: 1.0, green: 0.77, blue: 0.24)
    public static let recordingCrimson = Color(red: 0.93, green: 0.32, blue: 0.36)
    public static let quotaNormal = Color(red: 0.36, green: 0.74, blue: 0.92)
    public static let contextNormal = Color(red: 0.32, green: 0.78, blue: 0.63)
    public static let warningAmber = Color(red: 0.92, green: 0.67, blue: 0.28)
    public static let criticalCoral = Color(red: 0.92, green: 0.39, blue: 0.43)
    public static let completionPulse = Color(red: 0.74, green: 0.94, blue: 1.0)
    public static let quotaFull = Color(red: 0.28, green: 0.66, blue: 1.0)
    public static let quotaSufficient = Color(red: 0.24, green: 0.82, blue: 0.54)
    public static let quotaModerate = Color(red: 0.96, green: 0.72, blue: 0.24)
    public static let quotaLow = Color(red: 0.95, green: 0.36, blue: 0.40)
    public static let claudeLavender = Color(red: 0.72, green: 0.56, blue: 0.96)
    public static let completedCheckMuted = Color.white.opacity(0.28)

    public static func agentAccentColor(for source: AgentSource) -> Color {
        switch source {
        case .codex: return quotaNormal
        case .claude: return claudeLavender
        case .antigravity: return contextNormal
        }
    }

    public static func quotaTierColor(for tier: AgentQuotaTier) -> Color {
        switch tier {
        case .full: return quotaFull
        case .sufficient: return quotaSufficient
        case .moderate: return quotaModerate
        case .low: return quotaLow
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
        case .connected: return contextNormal
        case .waitingQuota: return warningAmber
        case .waitingSession: return textSecondary
        case .missingData: return criticalCoral.opacity(0.85)
        case .disabled: return textTertiary.opacity(0.6)
        }
    }

    public static func priorityColor(_ priority: String) -> Color {
        switch priority {
        case "P0": return Color(red: 0.92, green: 0.39, blue: 0.43)
        case "P1": return Color(red: 0.92, green: 0.67, blue: 0.28)
        case "P2": return Color(red: 0.36, green: 0.67, blue: 0.94)
        default: return Color(red: 0.34, green: 0.76, blue: 0.62)
        }
    }

    public static func quotaColor(for percent: Double) -> Color {
        quotaTierColor(for: AgentQuotaTier.from(usedPercent: percent))
    }

    public static func contextColor(for percent: Double) -> Color {
        if percent >= 82 { return criticalCoral }
        if percent >= 60 { return warningAmber }
        return contextNormal
    }

    // MARK: - 细微克制描边（避免强白边与过度发光）
    /// 开口顶部的面板三边描边：顶部渐隐至 0，底边柔和收光，彻底杜绝顶部白边
    public static var openTopPanelBorderStroke: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: Color.white.opacity(0.0), location: 0.0),
                .init(color: Color.white.opacity(0.045), location: 0.14),
                .init(color: Color.white.opacity(0.075), location: 0.65),
                .init(color: Color.white.opacity(0.085), location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    public static func cardSpecularStroke(highlighted: Bool = false) -> LinearGradient {
        LinearGradient(
            stops: [
                .init(color: Color.white.opacity(highlighted ? 0.13 : 0.058), location: 0.0),
                .init(color: Color.white.opacity(highlighted ? 0.07 : 0.032), location: 0.55),
                .init(color: Color.white.opacity(highlighted ? 0.045 : 0.020), location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// 顶部纯黑刘海自然过渡到深近黑石墨主底 (#111214，94% 高密度压暗防止浅壁纸泛灰)
    public static func graphitePanelTint(notchHeight: CGFloat, totalHeight: CGFloat) -> LinearGradient {
        let notchStop = min(0.18, max(0.06, notchHeight / max(totalHeight, 1)))
        let blendStop = min(0.30, notchStop + 0.08)
        return LinearGradient(
            stops: [
                .init(color: Color.black, location: 0.0),
                .init(color: Color.black.opacity(0.98), location: notchStop),
                .init(color: canvasGraphite.opacity(0.94), location: blendStop),
                .init(color: canvasGraphite.opacity(0.95), location: 1.0),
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
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// 统一近黑石墨卡片修饰器（#1B1D20 略亮于 #111214 主底 + 细微透明描边 + 轻柔阴影）
public struct ObsidianCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let isHovered: Bool
    let isSelected: Bool
    let accentGlow: Color?

    public func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            isSelected
                                ? NotchTheme.cardSurfaceSelected
                                : (isHovered ? NotchTheme.cardSurfaceHover : NotchTheme.cardSurface)
                        )

                    if let glow = accentGlow {
                        RadialGradient(
                            colors: [glow.opacity(isHovered ? 0.05 : 0.032), Color.clear],
                            center: .topLeading,
                            startRadius: 2,
                            endRadius: 140
                        )
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                        .allowsHitTesting(false)
                    }
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        NotchTheme.cardSpecularStroke(highlighted: isHovered || isSelected),
                        lineWidth: 0.75
                    )
            }
            .shadow(color: Color.black.opacity(0.22), radius: 5, x: 0, y: 2)
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .animation(.easeOut(duration: 0.14), value: isSelected)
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
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(NotchTheme.controlAccent)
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
