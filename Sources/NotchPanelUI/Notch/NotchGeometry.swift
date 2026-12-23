import AppKit
import Foundation

/// 纯原生刘海几何计算。
/// 不可违背红线：右侧严格 0pt 贴合物理刘海，左侧永久固定 28pt 纯黑区域（含左侧 6pt 黑底留白 + 22pt 额度环区），总宽度永不随状态伸缩。
public struct NotchGeometrySnapshot: Equatable, Sendable {
    public static let fixedLeftExtension: CGFloat = 28
    public static let ringLeadingPadding: CGFloat = 6
    public static let fixedRightExtension: CGFloat = 0
    public static let fallbackNotchWidth: CGFloat = 185
    public static let fallbackNotchHeight: CGFloat = 32
    public static let belowNotchGap: CGFloat = 6

    public let screenFrame: CGRect
    public let hasPhysicalNotch: Bool
    public let physicalNotchWidth: CGFloat
    public let notchHeight: CGFloat
    public let collapsedBarFrame: CGRect

    public var leftStripWidth: CGFloat { Self.fixedLeftExtension }
    public var rightExtensionWidth: CGFloat { Self.fixedRightExtension }

    /// 物理刘海右边缘横坐标（验证右侧 0pt 贴合）
    public var physicalNotchRightX: CGFloat {
        collapsedBarFrame.maxX
    }

    /// 物理刘海左边缘横坐标
    public var physicalNotchLeftX: CGFloat {
        collapsedBarFrame.minX + Self.fixedLeftExtension
    }

    /// 根据 NSScreen 原始几何矩形计算（支持纯单元测试注入）
    public static func calculate(
        screenFrame: CGRect,
        auxiliaryTopLeft: CGRect?,
        auxiliaryTopRight: CGRect?
    ) -> NotchGeometrySnapshot {
        let leftW = auxiliaryTopLeft?.width ?? 0
        let rightW = auxiliaryTopRight?.width ?? 0
        let rawNotchWidth = (leftW > 0 && rightW > 0) ? round(screenFrame.width - leftW - rightW) : 0
        let hasNotch = rawNotchWidth > 0 && rawNotchWidth < screenFrame.width / 2

        let physicalWidth = hasNotch ? rawNotchWidth : fallbackNotchWidth
        let rawHeight = hasNotch ? max(auxiliaryTopLeft?.height ?? 0, auxiliaryTopRight?.height ?? 0) : fallbackNotchHeight
        let height = max(28, round(rawHeight > 0 ? rawHeight : fallbackNotchHeight))
        let totalWidth = physicalWidth + fixedLeftExtension + fixedRightExtension

        let rightEdgeX: CGFloat
        if hasNotch {
            // 右缘严格 0px 贴合物理刘海右缘（保留 Retina 0.5pt 精确坐标）
            rightEdgeX = screenFrame.maxX - rightW
        } else {
            // 外接无刘海屏：物理区域居中，左侧仍延伸 22pt
            rightEdgeX = round(screenFrame.midX + physicalWidth / 2)
        }

        let barFrame = CGRect(
            x: rightEdgeX - totalWidth,
            y: screenFrame.maxY - height,
            width: totalWidth,
            height: height
        )

        return NotchGeometrySnapshot(
            screenFrame: screenFrame,
            hasPhysicalNotch: hasNotch,
            physicalNotchWidth: physicalWidth,
            notchHeight: height,
            collapsedBarFrame: barFrame
        )
    }

    @MainActor
    public static func forScreen(_ screen: NSScreen? = NSScreen.main ?? NSScreen.screens.first) -> NotchGeometrySnapshot {
        guard let screen else {
            return calculate(
                screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                auxiliaryTopLeft: CGRect(x: 0, y: 945, width: 663, height: 37),
                auxiliaryTopRight: CGRect(x: 848, y: 945, width: 664, height: 37)
            )
        }
        return calculate(
            screenFrame: screen.frame,
            auxiliaryTopLeft: screen.auxiliaryTopLeftArea,
            auxiliaryTopRight: screen.auxiliaryTopRightArea
        )
    }

    /// 展开态工作台窗口位置：顶缘对齐屏幕顶端，围绕物理刘海居中展开，但绝不移动常驻刘海窗口
    public func workspacePanelFrame(width: CGFloat, height: CGFloat) -> CGRect {
        let physicalCenterX = physicalNotchLeftX + physicalNotchWidth / 2
        let clampedWidth = min(width, screenFrame.width - 24)
        var originX = round(physicalCenterX - clampedWidth / 2)
        originX = max(screenFrame.minX + 12, min(originX, screenFrame.maxX - clampedWidth - 12))
        return CGRect(
            x: originX,
            y: screenFrame.maxY - height,
            width: clampedWidth,
            height: height
        )
    }

    /// 刘海下方浮窗位置（悬停气泡或待办提醒）：留出 6pt 缝隙，绝不遮挡刘海点击热区
    public func belowNotchFloatingFrame(width: CGFloat, height: CGFloat) -> CGRect {
        let anchorCenterX = collapsedBarFrame.midX
        var originX = round(anchorCenterX - width / 2)
        originX = max(screenFrame.minX + 12, min(originX, screenFrame.maxX - width - 12))
        let topY = collapsedBarFrame.minY - Self.belowNotchGap
        return CGRect(
            x: originX,
            y: topY - height,
            width: width,
            height: height
        )
    }
}
