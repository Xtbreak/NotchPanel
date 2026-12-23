import CoreGraphics
import Foundation
import NotchPanelUI
import Testing

@Suite("NotchGeometryTests")
struct NotchGeometryTests {
    @Test("物理刘海右侧严格 0pt 贴合、左侧固定 28pt")
    func macBookNotchStrictRightFlushAndFixed28ptLeft() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let leftAux = CGRect(x: 0, y: 945, width: 663, height: 37)
        let rightAux = CGRect(x: 848, y: 945, width: 664, height: 37)

        let geom = NotchGeometrySnapshot.calculate(
            screenFrame: screen,
            auxiliaryTopLeft: leftAux,
            auxiliaryTopRight: rightAux
        )

        #expect(geom.hasPhysicalNotch)
        #expect(geom.physicalNotchWidth == 185)
        #expect(geom.notchHeight == 37)
        #expect(geom.leftStripWidth == 28)
        #expect(geom.rightExtensionWidth == 0)
        // 右缘严格 0pt 贴合物理刘海右边缘 (1512 - 664 = 848)
        #expect(geom.collapsedBarFrame.maxX == 848)
        // 总宽固定 185 + 28 = 213
        #expect(geom.collapsedBarFrame.width == 213)
        #expect(geom.collapsedBarFrame.minX == 635)
        #expect(geom.collapsedBarFrame.maxY == 982)
    }

    @Test("外接无刘海屏使用固定回退宽并保留 28pt 左侧条")
    func externalDisplayWithoutNotchUsesFallbackWidth() {
        let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let geom = NotchGeometrySnapshot.calculate(
            screenFrame: screen,
            auxiliaryTopLeft: nil,
            auxiliaryTopRight: nil
        )

        #expect(!geom.hasPhysicalNotch)
        #expect(geom.physicalNotchWidth == NotchGeometrySnapshot.fallbackNotchWidth)
        #expect(geom.collapsedBarFrame.width == NotchGeometrySnapshot.fallbackNotchWidth + 28)
        #expect(geom.collapsedBarFrame.maxY == 1440)

        // 验证负坐标偏移的副屏（如左侧外接 1080p 显示器）严格贴合其 30pt 系统菜单栏，零向下溢出遮挡最大化窗口
        let secondaryScreen = CGRect(x: -1920, y: 468, width: 1920, height: 1080)
        let secondaryGeom = NotchGeometrySnapshot.calculate(
            screenFrame: secondaryScreen,
            auxiliaryTopLeft: nil,
            auxiliaryTopRight: nil,
            menuBarHeight: 30
        )
        #expect(secondaryGeom.notchHeight == 30)
        #expect(secondaryGeom.collapsedBarFrame.height == 30)
        #expect(secondaryGeom.collapsedBarFrame.minY == secondaryScreen.maxY - 30)
        #expect(secondaryGeom.collapsedBarFrame.maxY == secondaryScreen.maxY)
        #expect(secondaryGeom.collapsedBarFrame.minX >= secondaryScreen.minX)
        #expect(secondaryGeom.collapsedBarFrame.maxX <= secondaryScreen.maxX)

        // 兼容旧版 macOS 24pt 外接屏菜单栏高度
        let compactMenuGeom = NotchGeometrySnapshot.calculate(
            screenFrame: secondaryScreen,
            auxiliaryTopLeft: nil,
            auxiliaryTopRight: nil,
            menuBarHeight: 24
        )
        #expect(compactMenuGeom.notchHeight == 24)
        #expect(compactMenuGeom.collapsedBarFrame.height == 24)

        let secondaryPanel = secondaryGeom.workspacePanelFrame(
            width: NotchTheme.panelWidth,
            height: NotchTheme.panelHeight
        )
        #expect(secondaryPanel.maxY == secondaryScreen.maxY)
        #expect(secondaryPanel.minX >= secondaryScreen.minX + 12)
        #expect(secondaryPanel.maxX <= secondaryScreen.maxX - 12)
    }

    @Test("刘海下方提醒浮窗永不遮挡刘海点击热区")
    func belowNotchFloatingFrameNeverOverlapsNotchBar() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let leftAux = CGRect(x: 0, y: 945, width: 663, height: 37)
        let rightAux = CGRect(x: 848, y: 945, width: 664, height: 37)
        let geom = NotchGeometrySnapshot.calculate(
            screenFrame: screen,
            auxiliaryTopLeft: leftAux,
            auxiliaryTopRight: rightAux
        )

        let toast = geom.belowNotchFloatingFrame(width: 360, height: 74)
        #expect(!toast.intersects(geom.collapsedBarFrame))
        #expect(geom.collapsedBarFrame.minY - toast.maxY == NotchGeometrySnapshot.belowNotchGap)
    }

    @Test("展开工作台不超出屏幕边界")
    func workspacePanelClampedWithinScreenBounds() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let leftAux = CGRect(x: 0, y: 945, width: 663, height: 37)
        let rightAux = CGRect(x: 848, y: 945, width: 664, height: 37)
        let geom = NotchGeometrySnapshot.calculate(
            screenFrame: screen,
            auxiliaryTopLeft: leftAux,
            auxiliaryTopRight: rightAux
        )

        let panel = geom.workspacePanelFrame(width: NotchTheme.panelWidth, height: NotchTheme.panelHeight)
        #expect(panel.maxY == 982)
        #expect(panel.minX >= 12)
        #expect(panel.maxX <= 1500)
        // 验证左侧 Tab 翼区宽度充足且不触碰 22pt 常驻指示条
        let leftWingWidth = geom.collapsedBarFrame.minX - panel.minX
        #expect(leftWingWidth >= 260)
        // 验证同心圆角严格相等：内圆角 = 外圆角 - 外边距
        #expect(NotchTheme.cardCornerRadius == NotchTheme.outerCornerRadius - NotchTheme.outerPadding)
    }

    @Test("短时间格式化输出今天与明天短标签")
    func shortRelativeDateFormatting() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 15, minute: 0))!
        let today = cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 20, minute: 56))!
        let tomorrow = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 9, minute: 0))!

        #expect(NotchFormatters.shortRelativeDate(today, relativeTo: now, calendar: cal) == "今天 20:56")
        #expect(NotchFormatters.shortRelativeDate(tomorrow, relativeTo: now, calendar: cal) == "明天 09:00")
    }
}
