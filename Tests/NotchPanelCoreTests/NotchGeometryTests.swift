import CoreGraphics
import Foundation
@testable import NotchPanelUI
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

    @Test("展开时提醒避开同屏工作台与指针，异屏工作台不影响刘海下方锚点")
    func reminderPlacementOnMultipleScreens() throws {
        let screen = CGRect(x: -1512, y: -320, width: 1512, height: 982)
        let visible = CGRect(x: -1512, y: -246, width: 1512, height: 880)
        let geometry = NotchGeometrySnapshot.calculate(
            screenFrame: screen, auxiliaryTopLeft: nil, auxiliaryTopRight: nil
        )
        let workspace = geometry.workspacePanelFrame(width: 840, height: 468)
        let size = CGSize(width: 376, height: 68)
        let gap = NotchGeometrySnapshot.belowNotchGap
        let layout = NotchReminderPlacement(
            geometry: geometry, visibleFrame: visible, workspace: workspace, size: size
        )
        let first = try #require(layout.floatingFrame(avoiding: .zero))
        #expect(first.maxY + gap == workspace.minY)
        #expect(first.size == size)
        let pointer = CGPoint(x: first.midX, y: first.midY)
        let second = try #require(layout.floatingFrame(avoiding: pointer))
        #expect(!second.contains(pointer))
        #expect(!second.intersects(workspace))
        #expect(visible.contains(second))

        let otherScreen = workspace.offsetBy(dx: screen.width, dy: 0)
        let anchored = NotchReminderPlacement(
            geometry: geometry, visibleFrame: visible, workspace: otherScreen, size: size
        ).floatingFrame(avoiding: .zero)
        #expect(anchored == geometry.belowNotchFloatingFrame(width: size.width, height: size.height))
    }

    @Test("短屏优先借用两侧，极窄屏无合法浮窗位置才交给内嵌条", arguments: [1820, 360])
    func reminderPlacementOnShortScreens(width: Int) throws {
        let screen = CGRect(x: 0, y: 0, width: width, height: 540)
        let visible = CGRect(x: 0, y: 72, width: width, height: 440)
        let geometry = NotchGeometrySnapshot.calculate(
            screenFrame: screen, auxiliaryTopLeft: nil, auxiliaryTopRight: nil
        )
        let workspace = geometry.workspacePanelFrame(width: 840, height: 468)
        let size = CGSize(width: 376, height: 68)
        let layout = NotchReminderPlacement(
            geometry: geometry, visibleFrame: visible, workspace: workspace, size: size
        )
        let first = layout.frame(avoiding: .zero)
        let pointer = CGPoint(x: first.midX, y: first.midY)
        if width == 360 {
            // 此处工作台占满可用宽度，底边抵达 Dock，连 1pt 间距也没有。
            #expect(first.intersects(workspace))
            #expect(layout.floatingFrame(avoiding: .zero) == nil)
            #expect(layout.floatingFrame(avoiding: pointer) == nil)
        } else {
            #expect(layout.floatingFrame(avoiding: .zero) == first)
            let second = try #require(layout.floatingFrame(avoiding: pointer))
            #expect(!second.contains(pointer))
            for frame in [first, second] {
                #expect(visible.contains(frame))
                #expect(frame.size == size)
                #expect(!frame.intersects(workspace))
                #expect(frame.maxY + NotchGeometrySnapshot.belowNotchGap <= geometry.collapsedBarFrame.minY)
            }
        }

        // 同一块屏幕收起工作台后，仍须显示浮窗并避开指针。
        let collapsed = NotchReminderPlacement(
            geometry: geometry, visibleFrame: visible, workspace: nil, size: size
        )
        let anchored = try #require(collapsed.floatingFrame(avoiding: .zero))
        let center = CGPoint(x: anchored.midX, y: anchored.midY)
        let displaced = try #require(collapsed.floatingFrame(avoiding: center))
        #expect(!displaced.contains(center))
        #expect(visible.contains(displaced))
        #expect(!displaced.intersects(geometry.collapsedBarFrame))
        #expect(displaced.height == size.height)
    }

    @Test("下方仅剩 1pt 间距时能让到侧方则让，指针无处可避不误触内嵌", arguments: [610, 1820])
    func reminderPlacementNearBoundary(width: Int) throws {
        let screen = CGRect(x: 0, y: 0, width: width, height: 543)
        let geometry = NotchGeometrySnapshot.calculate(
            screenFrame: screen, auxiliaryTopLeft: nil, auxiliaryTopRight: nil
        )
        let workspace = geometry.workspacePanelFrame(width: 840, height: 468)
        let size = CGSize(width: 376, height: 68)
        let layout = NotchReminderPlacement(
            geometry: geometry, visibleFrame: screen, workspace: workspace, size: size
        )
        let pointer = CGPoint(x: screen.midX, y: 40)
        let frame = try #require(layout.floatingFrame(avoiding: pointer))
        #expect(!frame.intersects(workspace))
        #expect(frame.size == size)
        #expect(screen.contains(frame))
        if width == 610 {
            // 两侧放不下，底部左右两极也都包含这个指针。
            #expect(frame.contains(pointer))
            #expect(workspace.minY - frame.maxY == 1)
        } else {
            let gap = NotchGeometrySnapshot.belowNotchGap
            #expect(!frame.insetBy(dx: -gap, dy: -gap).intersects(workspace))
            #expect(!frame.contains(pointer))
        }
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
