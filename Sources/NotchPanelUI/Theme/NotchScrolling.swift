import AppKit
import SwiftUI

extension View {
    /// 复用外层的右侧留白给浮动滚动条，避免挤窄内容或挡住行尾操作。
    func notchScroll(_ axes: Axis.Set = .vertical, trailingGutter: CGFloat = 0) -> some View {
        self
            .scrollIndicators(.automatic, axes: axes)
            .scrollBounceBehavior(.basedOnSize, axes: axes)
            .environment(\.colorScheme, .dark)
            .contentMargins(.trailing, trailingGutter, for: .scrollContent)
            .padding(.trailing, -trailingGutter)
    }
}

extension NSScrollView {
    /// 滚动条样式留给 AppKit，跟随系统偏好和输入设备切换。
    func configureNotchEditorScrolling() {
        appearance = NSAppearance(named: .darkAqua)
        drawsBackground = false
        borderType = .noBorder
        hasHorizontalScroller = false
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerKnobStyle = .light
    }
}

@MainActor
enum NotchScrollMetrics {
    /// 只有非浮动滚动条会从内容区域扣除空间。
    static func trackThickness(for style: NSScroller.Style) -> CGFloat {
        style == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: style) : 0
    }
}
