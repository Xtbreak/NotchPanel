import SwiftUI

/// 回放、采集与保存状态共用同一个垂直布局，时钟、音量和转写内容都不参与卡片定高。
struct RecordingStageLayout<Header: View, Transport: View, SectionHeader: View, Transcript: View>: View {
    @Environment(\.recordingLayout) private var layout
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder let header: Header
    @ViewBuilder let transport: Transport
    @ViewBuilder let sectionHeader: SectionHeader
    @ViewBuilder let transcript: Transcript

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: layout.isCompact ? 17 : 22, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            header
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: layout.headerHeight)
                .zIndex(1)
                .padding(.bottom, layout.gap)
            transport
                .padding(.horizontal, layout.isSmall ? 10 : layout.isCompact ? 13 : 18)
                .padding(.top, layout.isSmall ? 7 : layout.isCompact ? 8 : 11)
                .padding(.bottom, layout.isSmall ? 6 : 8)
                .frame(maxWidth: .infinity)
                .frame(height: layout.playerHeight)
                .background(NotchPalette.cardFill, in: shape)
                .overlay {
                    shape.strokeBorder(
                        contrast == .increased ? NotchPalette.borderContrast : Color.white.opacity(0.065),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
                }
                .padding(.bottom, layout.gap + (layout.isCompact ? 0 : 3))
            sectionHeader
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: layout.isCompact ? 29 : 32)
                .padding(.bottom, layout.gap / 2)
            transcript
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.leading, layout.padding * 1.1)
        .padding(.trailing, layout.padding)
        .padding(.top, layout.topInset + 3)
        .padding(.bottom, layout.padding)
    }
}

/// 使用同样的柱宽、间距和中心线绘制实时电平和文件峰值。无采样时由进度控件回退到普通轨道。
enum RecordingWaveGeometry {
    static let count = 116

    static func strokeWidth(in size: CGSize, count: Int) -> CGFloat {
        min(3, max(1, size.width / CGFloat(max(1, count)) * 0.55))
    }

    static func path(in size: CGSize, samples: [Float], first: Int = 0) -> CGPath {
        let path = CGMutablePath()
        guard !samples.isEmpty, size.width > 0, size.height > 0 else { return path }
        let pitch = size.width / CGFloat(samples.count)
        let radius = strokeWidth(in: size, count: samples.count) / 2
        let center = size.height / 2
        for index in samples.indices {
            let value = samples[(index + first) % samples.count]
            let level = value.isFinite ? CGFloat(min(1, max(0, value))) : 0
            let half = max(0.25, (center - radius) * level)
            let x = (CGFloat(index) + 0.5) * pitch
            path.move(to: CGPoint(x: x, y: center - half))
            path.addLine(to: CGPoint(x: x, y: center + half))
        }
        return path
    }
}
