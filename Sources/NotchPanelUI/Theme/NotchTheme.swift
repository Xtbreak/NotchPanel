import Foundation
import SwiftUI

/// 显式指向原生 SwiftUI.State 属性包装器，兼容仅安装 Command Line Tools（无完整 Xcode）的本机 Swift 6.4 构建环境
public typealias ViewState<Value> = SwiftUI.State<Value>

/// 苹果原生精密硬件 / 暗黑黑曜石毛玻璃设计令牌与同心圆角体系
public enum NotchTheme {
    // MARK: - 尺寸与严格同心圆角体系（内圆角 = 外圆角 - 内边距）
    public static let panelWidth: CGFloat = 840
    public static let panelHeight: CGFloat = 468
    public static let outerCornerRadius: CGFloat = 22
    public static let outerPadding: CGFloat = 10
    public static let cardCornerRadius: CGFloat = outerCornerRadius - outerPadding // 12pt
    public static let cardPadding: CGFloat = 10
    public static let controlCornerRadius: CGFloat = 8

    // MARK: - 黑曜石深炭黑压暗层与卡片景深
    public static let notchBlack = Color.black
    public static let obsidianTopTint = Color(red: 0.015, green: 0.016, blue: 0.020).opacity(0.96)
    public static let obsidianBodyTint = Color(red: 0.048, green: 0.050, blue: 0.060).opacity(0.84)
    public static let obsidianBottomTint = Color(red: 0.038, green: 0.040, blue: 0.048).opacity(0.88)

    public static let cardSurface = Color.white.opacity(0.036)
    public static let cardSurfaceHover = Color.white.opacity(0.058)
    public static let cardSurfaceSelected = Color.white.opacity(0.090)
    public static let controlSurface = Color.white.opacity(0.055)
    public static let hairlineBorder = Color.white.opacity(0.11)
    public static let subtleBorder = Color.white.opacity(0.055)

    // MARK: - 精密文字透明度层级
    public static let textPrimary = Color.white.opacity(0.92)
    public static let textSecondary = Color.white.opacity(0.56)
    public static let textTertiary = Color.white.opacity(0.34)
    public static let textCompleted = Color.white.opacity(0.28)

    // MARK: - 温润克制的苹果暗色系统语义色
    public static let recordingAmber = Color(red: 1.0, green: 0.77, blue: 0.24)
    public static let quotaNormal = Color(red: 0.34, green: 0.75, blue: 0.94)
    public static let contextNormal = Color(red: 0.30, green: 0.80, blue: 0.64)
    public static let warningAmber = Color(red: 0.94, green: 0.68, blue: 0.26)
    public static let criticalCoral = Color(red: 0.94, green: 0.39, blue: 0.44)
    public static let completionPulse = Color(red: 0.72, green: 0.95, blue: 1.0)
    public static let completedCheckMuted = Color.white.opacity(0.32)

    public static func priorityColor(_ priority: String) -> Color {
        switch priority {
        case "P0": return Color(red: 0.94, green: 0.39, blue: 0.44)
        case "P1": return Color(red: 0.94, green: 0.68, blue: 0.28)
        case "P2": return Color(red: 0.36, green: 0.68, blue: 0.96)
        default: return Color(red: 0.36, green: 0.78, blue: 0.64)
        }
    }

    public static func quotaColor(for percent: Double) -> Color {
        if percent >= 85 { return criticalCoral }
        if percent >= 65 { return warningAmber }
        return quotaNormal
    }

    public static func contextColor(for percent: Double) -> Color {
        if percent >= 82 { return criticalCoral }
        if percent >= 60 { return warningAmber }
        return contextNormal
    }

    // MARK: - 物理顶部受光微高光渐变描边
    public static var panelSpecularStroke: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: Color.white.opacity(0.18), location: 0.0),
                .init(color: Color.white.opacity(0.08), location: 0.35),
                .init(color: Color.white.opacity(0.045), location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    public static func cardSpecularStroke(highlighted: Bool = false) -> LinearGradient {
        LinearGradient(
            stops: [
                .init(color: Color.white.opacity(highlighted ? 0.24 : 0.14), location: 0.0),
                .init(color: Color.white.opacity(highlighted ? 0.09 : 0.045), location: 0.45),
                .init(color: Color.white.opacity(highlighted ? 0.05 : 0.025), location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// 顶部纯黑刘海无缝渐变融进深炭黑毛玻璃主体
    public static func obsidianPanelTint(notchHeight: CGFloat, totalHeight: CGFloat) -> LinearGradient {
        let notchStop = min(0.20, max(0.06, notchHeight / max(totalHeight, 1)))
        let blendStop = min(0.32, notchStop + 0.09)
        return LinearGradient(
            stops: [
                .init(color: Color.black.opacity(0.98), location: 0.0),
                .init(color: Color.black.opacity(0.94), location: notchStop),
                .init(color: obsidianBodyTint, location: blendStop),
                .init(color: obsidianBottomTint, location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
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

/// 统一黑曜石玻璃卡片修饰器（支持顶部受光描边与可选极淡左上角径向氛围光）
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
                            colors: [glow.opacity(isHovered ? 0.065 : 0.042), Color.clear],
                            center: .topLeading,
                            startRadius: 2,
                            endRadius: 150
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
            .animation(.easeOut(duration: 0.16), value: isHovered)
            .animation(.easeOut(duration: 0.16), value: isSelected)
    }
}

extension View {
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
