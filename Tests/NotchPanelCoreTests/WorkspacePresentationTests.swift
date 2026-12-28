import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import SwiftUI
import Testing

@Suite("WorkspacePresentationTests")
@MainActor
struct WorkspacePresentationTests {
    @Test("标准与紧凑宽度分别使用带图标标题和完整文字，极窄翼区改用原生菜单")
    func headerAdaptsToActualWing() {
        let geometry = NotchGeometrySnapshot.calculate(
            screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            auxiliaryTopLeft: CGRect(x: 0, y: 945, width: 663, height: 37),
            auxiliaryTopRight: CGRect(x: 848, y: 945, width: 664, height: 37)
        )
        for (width, style) in [(840.0, HeaderTabLayout.full), (720.0, .titles), (640.0, .titles), (600.0, .icons), (420.0, .menu)] {
            let panel = geometry.workspacePanelFrame(width: width, height: 468)
            let wing = geometry.collapsedBarFrame.minX - panel.minX
            #expect(HeaderTabLayout(wing: wing) == style)
            if style == .titles || style == .full {
                let widthForTitle = (wing - 34) / 4 - (style == .full ? 20 : 0)
                let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
                for tab in WorkspaceTab.defaultLandingCandidates {
                    #expect((tab.title as NSString).size(withAttributes: [.font: font]).width <= widthForTitle)
                }
            }
        }
    }

    @Test("负坐标小尺寸副屏保留左右边距和浮层顶部间隔")
    func boundedFrames() {
        let screen = CGRect(x: -680, y: -60, width: 680, height: 398)
        let geometry = NotchGeometrySnapshot.calculate(screenFrame: screen, auxiliaryTopLeft: nil, auxiliaryTopRight: nil)
        let panel = geometry.workspacePanelFrame(width: 840, height: 468)
        let floating = geometry.belowNotchFloatingFrame(width: 720, height: 460)
        for rect in [panel, floating] {
            #expect(screen.contains(rect))
            #expect(rect.minY >= screen.minY + 12)
            #expect(rect.minX >= screen.minX + 12)
            #expect(rect.maxX <= screen.maxX - 12)
        }
        #expect(panel.maxY == screen.maxY)
        #expect(floating.maxY == geometry.collapsedBarFrame.minY - 6)
    }

    @Test("下拉菜单在左、右、上、下边缘均可见，长列表拥有滚动空间")
    func safePopupPlacement() {
        let visible = CGRect(x: -1200, y: -180, width: 820, height: 408)
        for x in [-1198, -800, -515] {
            for y in [-165, 0, 198] {
                let anchor = CGRect(x: x, y: y, width: 132, height: 28)
                let rect = DropdownPlacement.frame(for: CGSize(width: 300, height: 1120), at: anchor, visible: visible)
                #expect(visible.insetBy(dx: 8, dy: 8).contains(rect))
                #expect(!rect.intersects(anchor))
                #expect(rect.height >= 120 && rect.height <= 260)
            }
        }
        #expect(NotchDropdownOption(value: 0, title: "a").rowHeight == 30)
        #expect(NotchDropdownOption(value: 1, title: "b", subtitle: "说明").rowHeight == 46)
    }

    @Test("工作台切页快捷键避开 Markdown 标题快捷键")
    func tabCommands() {
        for (index, tab) in WorkspaceTab.defaultLandingCandidates.enumerated() {
            let key = String(index + 1)
            #expect(WorkspacePanelController.tabForShortcut(key) == tab)
            if index < 3 {
                #expect(WorkspacePanelController.tabForShortcut(key, editingMarkdown: true) == nil)
            }
        }
        #expect(WorkspacePanelController.tabForShortcut(",") == .settings)
        #expect(WorkspacePanelController.tabForShortcut("0") == nil)
        #expect(WorkspacePanelController.tabForShortcut("9") == nil)
        #expect(WorkspacePanelController.tabForShortcut(nil) == nil)
    }

    @Test("工作台沿用原生剪贴板列数，按内容宽度自适应")
    func clipboardColumns() {
        for (width, columns) in [(896, 5), (840, 5), (720, 4), (680, 4), (610, 3)] {
            let available = CGFloat(width) - 2 * NotchTheme.outerPadding
            #expect(ClipboardWorkspaceView.columnCount(availableWidth: available) == columns)
        }
    }

    @Test("录音各阶段共用卡片和按钮尺寸，长时计时不撑宽侧栏")
    func compactRecorder() {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        enum Phase: CaseIterable { case idle, starting, recording, paused, saving }
        for (width, height, left, right, wave, diameter) in [
            (896, 500, 58, 44, 26, 32), (840, 468, 58, 44, 26, 32),
            (720, 400, 48, 40, 22, 28), (680, 390, 48, 40, 22, 28), (610, 350, 48, 40, 22, 28)
        ] {
            let layout = RecordingLayout(width: CGFloat(width), contentHeight: CGFloat(height - 40))
            #expect(layout.cardHeight == CGFloat(left))
            #expect(layout.playerHeight == CGFloat(right))
            #expect(layout.waveHeight == CGFloat(wave))
            #expect(layout.discSize == CGFloat(diameter))
            let hit = RecorderControlDeckView.hitSize(for: layout.discSize)
            #expect(hit >= 36 && hit > layout.discSize)
            for mode in AudioSourceMode.allCases {
                store.recordingSourceMode = mode
                for phase in Phase.allCases {
                    store.isStartingRecording = phase == .starting
                    store.isRecording = phase == .recording || phase == .paused
                    store.isRecordingPaused = phase == .paused
                    store.isSavingRecording = phase == .saving
                    store.recordingElapsed = 360_000
                    let host = NSHostingView(rootView: RecorderControlDeckView(store: store)
                        .environment(\.recordingLayout, layout).fixedSize())
                    let size = host.fittingSize
                    #expect(size.width <= layout.sidebarWidth - 2 * layout.padding)
                    #expect(size.height == layout.cardHeight)
                }
            }
        }
    }

    @Test("时间格式覆盖跨小时、空值、已过与将到的重置时间")
    func timeLabels() {
        #expect(NotchFormatters.clockDuration(3599.9) == "59:59")
        #expect(NotchFormatters.clockDuration(3982) == "1:06:22")
        #expect(NotchFormatters.clockDuration(.nan) == "00:00")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(NotchHoverPopoverView.formatResetTime(now, now: now).contains("待更新"))
        #expect(NotchHoverPopoverView.formatResetTime(now.addingTimeInterval(55), now: now) == "即将重置")
    }

    @Test("主要文字与深色表面、主按钮和危险按钮三态对比度都达到 4.5")
    func contrast() throws {
        let palette = NotchPalette.self
        let text = [palette.textPrimary, palette.textSecondary,
                    palette.accent, palette.danger, palette.warning, palette.success]
        let surfaces = [palette.canvas, palette.inset, palette.surface1, palette.surface2, palette.surface3]
        let selectedDate = try ratio(palette.ink, over: components(palette.buttonBlue))
        #expect(selectedDate >= 4.5)
        for base in surfaces {
            let surface = try components(base)
            // 周六版的三级文字用于日期等元信息，禁用状态独立验证。
            let label = base == palette.surface3 ? palette.popoverMetadata : palette.textTertiary
            let metadata = try ratio(label, over: surface)
            let disabled = try ratio(palette.textDisabled, over: surface)
            #expect(metadata >= 4.5 && disabled >= 3)
            for foreground in text {
                let value = try ratio(foreground, over: surface)
                #expect(value >= 4.5)
            }
            for tint in [palette.selectedTint, palette.selectedTintHover, palette.selectedTintPressed] {
                let foreground = tint == palette.selectedTint ? palette.accent : palette.actionText
                let value = try ratio(foreground, over: components(tint, background: surface))
                #expect(value >= 4.5)
            }
            for alpha in [0.12, 0.18, 0.24] {
                let value = try ratio(palette.destructiveText, over: components(palette.danger.opacity(alpha), background: surface))
                #expect(value >= 4.5)
            }
        }
    }

    @Test("周六版底色、文字、焦点、优先级与额度环四档原色")
    func saturdayPalette() throws {
        let palette = NotchPalette.self
        let tones: [(Color, Int)] = [
            (palette.canvas, 0x0E0F11), (palette.surface1, 0x16171A), (palette.surface2, 0x1D1F23),
            (palette.surface3, 0x232529), (palette.inset, 0x0B0C0E), (palette.textPrimary, 0xEDEEF0),
            (palette.textSecondary, 0xA0A3A9), (palette.textTertiary, 0x858992), (palette.textDisabled, 0x737882),
            (palette.accent, 0x4DA3FF), (palette.focusColor(for: .standard), 0x4DA3FF),
            (palette.recording, 0xFF453A), (palette.recordingAmber, 0xFFC43D),
            (NotchTheme.priorityColor("P0"), 0xF0606A), (NotchTheme.priorityColor("P1"), 0xF5B53D),
            (NotchTheme.priorityColor("P2"), 0x4DA3FF), (NotchTheme.priorityColor("P3"), 0x34C77B),
            (NotchTheme.quotaColor(remainingPercent: 75), 0x4DA3FF),
            (NotchTheme.quotaColor(remainingPercent: 50), 0x34C77B),
            (NotchTheme.quotaColor(remainingPercent: 20), 0xF5B53D),
            (NotchTheme.quotaColor(remainingPercent: 19), 0xF0606A)
        ]
        for (color, expected) in tones {
            let channels = try components(color).map { Int(($0 * 255).rounded()) }
            #expect(channels == [expected >> 16, expected >> 8 & 255, expected & 255])
        }
        let selectedLabel = try ratio(palette.textPrimary, over: components(palette.selectionFill))
        #expect(selectedLabel >= 4.5)
        for base in [palette.canvas, palette.surface1, palette.surface3] {
            let bg = try components(base)
            let normal = try ratio(palette.focusColor(for: .standard), over: bg)
            let enhanced = try ratio(palette.focusColor(for: .increased), over: bg)
            #expect(normal >= 3 && enhanced > normal)
        }
    }

    @Test("减少动态效果时禁用几何动画，内容在外壳展开结束前出现")
    func motionPolicy() {
        #expect(NotchMotion.resolve(NotchMotion.base, reduceMotion: true, allowFade: false) == nil)
        #expect(NotchMotion.contentInDelay + NotchMotion.contentInDuration <= NotchMotion.shellExpandDuration)
        #expect(NotchMotion.popoverContentInDelay + NotchMotion.contentInDuration <= NotchMotion.popoverExpandDuration)
        #expect(NotchMotion.contentOutDuration < NotchMotion.shellCollapseDuration)
    }

    @Test("悬浮层快速反向、减弱动态与取消后，遮罩和内容层复位")
    func reverseAndReduceMotion() throws {
        let shell = NSView(frame: CGRect(x: 0, y: 0, width: 324, height: 260))
        let content = NSView(frame: shell.bounds)
        shell.wantsLayer = true
        content.wantsLayer = true
        shell.addSubview(content)
        let host = try #require(shell.layer)
        let body = try #require(content.layer)
        let animator = NotchShellMorphAnimator()
        animator.run(opening: true, surface: .popover, shell: shell, content: content, reduceMotion: false)
        #expect(host.mask != nil)
        animator.run(opening: false, surface: .popover, shell: shell, content: content, reduceMotion: false)
        animator.run(opening: true, surface: .popover, shell: shell, content: content, reduceMotion: true)
        #expect(host.mask == nil)
        #expect(body.animation(forKey: "shell.transform") == nil)
        #expect(CATransform3DIsIdentity(body.transform))
        animator.cancel(shell: shell, content: content)
        #expect(!animator.running)
        #expect(host.opacity == 1 && body.opacity == 1)
        #expect(host.animation(forKey: "shell.opacity") == nil)
    }

    private func components(_ color: Color, background: [Double] = [0, 0, 0]) throws -> [Double] {
        let sRGB = try #require(NSColor(color).usingColorSpace(.sRGB))
        let alpha = Double(sRGB.alphaComponent)
        let rgb = [sRGB.redComponent, sRGB.greenComponent, sRGB.blueComponent]
        return zip(rgb, background).map { Double($0) * alpha + $1 * (1 - alpha) }
    }

    private func ratio(_ foreground: Color, over background: [Double]) throws -> Double {
        func luminance(_ components: [Double]) -> Double {
            let linear = components.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722
        }
        let fg = try luminance(components(foreground, background: background))
        let bg = luminance(background)
        return (max(fg, bg) + 0.05) / (min(fg, bg) + 0.05)
    }
}
