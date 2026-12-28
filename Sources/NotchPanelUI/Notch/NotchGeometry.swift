import AppKit
import Foundation

/// 纯原生刘海几何计算。
/// 不可违背红线：右侧严格 0pt 贴合物理刘海，左侧永久固定 28pt 纯黑区域（含左侧 6pt 黑底留白 + 22pt 额度环区），总宽度永不随状态伸缩。
public struct NotchGeometrySnapshot: Equatable, Sendable {
    public static let fixedLeftExtension: CGFloat = 28
    public static let ringLeadingPadding: CGFloat = 6
    static let ringCenterX = (fixedLeftExtension + ringLeadingPadding) / 2
    static let singleRingDiameter: CGFloat = 13.2
    static let singleRingStroke: CGFloat = 2.8
    public static let fixedRightExtension: CGFloat = 0
    public static let fallbackNotchWidth: CGFloat = 185
    public static let fallbackNotchHeight: CGFloat = 28
    public static let belowNotchGap: CGFloat = 6
    static let hoverHeightLimit: CGFloat = 460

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
        auxiliaryTopRight: CGRect?,
        menuBarHeight: CGFloat? = nil
    ) -> NotchGeometrySnapshot {
        let leftW = auxiliaryTopLeft?.width ?? 0
        let rightW = auxiliaryTopRight?.width ?? 0
        let rawNotchWidth = (leftW > 0 && rightW > 0) ? round(screenFrame.width - leftW - rightW) : 0
        let hasNotch = rawNotchWidth > 0 && rawNotchWidth < screenFrame.width / 2

        let physicalWidth = hasNotch ? rawNotchWidth : fallbackNotchWidth
        let height: CGFloat
        if hasNotch {
            let rawHeight = max(auxiliaryTopLeft?.height ?? 0, auxiliaryTopRight?.height ?? 0)
            height = max(28, round(rawHeight > 0 ? rawHeight : 32))
        } else {
            let detected = menuBarHeight.flatMap { ($0 >= 20 && $0 <= 44) ? $0 : nil }
            height = max(22, round(detected ?? fallbackNotchHeight))
        }
        let totalWidth = physicalWidth + fixedLeftExtension + fixedRightExtension

        let rightEdgeX: CGFloat
        if hasNotch {
            // 右缘严格 0px 贴合物理刘海右缘（保留 Retina 0.5pt 精确坐标）
            rightEdgeX = screenFrame.maxX - rightW
        } else {
            // 外接无刘海屏：物理区域居中，左侧仍延伸 28pt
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
            auxiliaryTopRight: screen.auxiliaryTopRightArea,
            menuBarHeight: detectedMenuBarHeight(for: screen)
        )
    }

    /// 精确获取无物理刘海屏（如外接显示器）上的系统菜单栏高度，避免虚拟刘海向下遮挡最大化窗口顶部
    @MainActor
    private static func detectedMenuBarHeight(for screen: NSScreen) -> CGFloat? {
        let visibleTopGap = round(screen.frame.maxY - screen.visibleFrame.maxY)
        if visibleTopGap >= 20 && visibleTopGap <= 44 {
            return visibleTopGap
        }

        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let expectedCGTopY = primaryMaxY - screen.frame.maxY

        for entry in windowList {
            let layer = entry[kCGWindowLayer as String] as? Int ?? -1
            guard layer == Int(CGWindowLevelForKey(.mainMenuWindow)) else { continue }
            guard let bounds = entry[kCGWindowBounds as String] as? [String: Any],
                  let x = bounds["X"] as? Double,
                  let y = bounds["Y"] as? Double,
                  let w = bounds["Width"] as? Double,
                  let h = bounds["Height"] as? Double else { continue }

            if abs(CGFloat(x) - screen.frame.minX) <= 2,
               abs(CGFloat(y) - expectedCGTopY) <= 2,
               abs(CGFloat(w) - screen.frame.width) <= 2,
               h >= 20 && h <= 44 {
                return round(CGFloat(h))
            }
        }
        return nil
    }

    /// 展开态工作台窗口位置：顶缘对齐屏幕顶端，围绕物理刘海居中展开，但绝不移动常驻刘海窗口
    public func workspacePanelFrame(width: CGFloat, height: CGFloat) -> CGRect {
        let physicalCenterX = physicalNotchLeftX + physicalNotchWidth / 2
        let clampedWidth = max(1, min(width, screenFrame.width - 24))
        let clampedHeight = max(1, min(height, screenFrame.height - 12))
        var originX = round(physicalCenterX - clampedWidth / 2)
        originX = max(screenFrame.minX + 12, min(originX, screenFrame.maxX - clampedWidth - 12))
        return CGRect(
            x: originX,
            y: screenFrame.maxY - clampedHeight,
            width: clampedWidth,
            height: clampedHeight
        )
    }

    /// 蓝环也计入宽度。优先沿用 AppKit 实际落点，避免单独取整让两个窗口错开一个像素。
    func hoverPopoverFrame(height: CGFloat = hoverHeightLimit, alignedTo bar: CGRect? = nil) -> CGRect {
        let anchor = bar ?? collapsedBarFrame
        var frame = belowNotchFloatingFrame(width: anchor.width, height: min(height, Self.hoverHeightLimit))
        frame.origin.x = max(screenFrame.minX + 12, min(anchor.minX, screenFrame.maxX - frame.width - 12))
        return frame
    }

    /// 刘海下方浮窗位置（悬停气泡或待办提醒）：留出 6pt 缝隙，绝不遮挡刘海点击热区
    public func belowNotchFloatingFrame(width: CGFloat, height: CGFloat) -> CGRect {
        let width = max(1, min(width, screenFrame.width - 24))
        let height = max(1, min(height, screenFrame.height - notchHeight - Self.belowNotchGap - 12))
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
