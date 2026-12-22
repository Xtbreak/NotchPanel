import SwiftUI

/// 显式指向原生 SwiftUI.State 属性包装器，兼容仅安装 Command Line Tools（无完整 Xcode）的本机 Swift 6.4 构建环境
public typealias ViewState<Value> = SwiftUI.State<Value>

public enum NotchTheme {
    // 顶部刘海与融合区：纯黑无缝贴合物理刘海
    public static let notchBlack = Color.black

    // 仿浮引暗色毛玻璃表面与边框层次
    public static let cardSurface = Color.white.opacity(0.055)
    public static let cardSurfaceHover = Color.white.opacity(0.095)
    public static let cardSurfaceSelected = Color.white.opacity(0.13)
    public static let hairlineBorder = Color.white.opacity(0.11)
    public static let subtleBorder = Color.white.opacity(0.07)

    // 文字层次
    public static let textPrimary = Color.white.opacity(0.93)
    public static let textSecondary = Color.white.opacity(0.62)
    public static let textTertiary = Color.white.opacity(0.38)

    // 语义色：严格区分录音琥珀黄、额度青蓝、上下文薄荷绿、完成冰蓝脉冲
    public static let recordingAmber = Color(red: 1.0, green: 0.77, blue: 0.24)
    public static let quotaNormal = Color(red: 0.30, green: 0.79, blue: 0.94)
    public static let contextNormal = Color(red: 0.22, green: 0.85, blue: 0.66)
    public static let warningAmber = Color(red: 1.0, green: 0.72, blue: 0.14)
    public static let criticalCoral = Color(red: 1.0, green: 0.36, blue: 0.45)
    public static let completionPulse = Color(red: 0.72, green: 0.95, blue: 1.0)
    public static let accentBlue = Color(red: 0.29, green: 0.62, blue: 1.0)

    // 象限标记色
    public static func priorityColor(_ priority: String) -> Color {
        switch priority {
        case "P0": return criticalCoral
        case "P1": return warningAmber
        case "P2": return quotaNormal
        default: return contextNormal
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

    public static let panelWidth: CGFloat = 780
    public static let panelHeight: CGFloat = 496
    public static let cornerRadius: CGFloat = 18
}
