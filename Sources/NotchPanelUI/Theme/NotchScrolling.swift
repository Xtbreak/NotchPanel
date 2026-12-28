import AppKit
import SwiftUI

extension View {
    /// 系统设为「始终显示」时 .hidden 仍会预留轨道，.never 才能保留全部内容宽度。
    func notchScroll(_ axes: Axis.Set = .vertical) -> some View {
        self
            .scrollIndicators(.never, axes: axes)
            .scrollBounceBehavior(.basedOnSize, axes: axes)
            .environment(\.colorScheme, .dark)
    }
}

extension NSScrollView {
    /// 原生编辑器与 SwiftUI 列表采用相同的隐藏策略。
    func configureNotchEditorScrolling() {
        appearance = NSAppearance(named: .darkAqua)
        drawsBackground = false
        borderType = .noBorder
        hasHorizontalScroller = false
        hasVerticalScroller = false
        autohidesScrollers = true
    }
}
