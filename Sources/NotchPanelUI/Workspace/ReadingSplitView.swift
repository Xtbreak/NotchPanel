import SwiftUI

/// 笔记和录音使用同一个分栏边界，卡片左边框同时承担分隔线的作用。
struct ReadingSplitView<Sidebar: View, Detail: View>: View {
    @ViewBuilder let sidebar: Sidebar
    @ViewBuilder let detail: Detail
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchTheme.cardCornerRadius, style: .continuous)
        GeometryReader { area in
            let layout = RecordingLayout(width: area.size.width, contentHeight: area.size.height)
            HStack(spacing: 0) {
                sidebar.frame(width: layout.sidebarWidth)
                detail
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                    .background(NotchPalette.readingCard, in: shape)
                    .overlay {
                        shape.strokeBorder(NotchPalette.borderColor(for: contrast, strong: true), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                    .padding([.top, .trailing, .bottom], NotchTheme.outerPadding)
            }
            .environment(\.recordingLayout, layout)
        }
    }
}
