import SwiftUI

/// 回放工具栏保持单行，时钟和转写内容不参与卡片定高。
struct RecordingStageLayout<Header: View, Transport: View, Transcript: View>: View {
    @Environment(\.recordingLayout) private var layout
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder let header: Header
    @ViewBuilder let transport: Transport
    @ViewBuilder let transcript: Transcript

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.m, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            header
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: layout.headerHeight)
                .zIndex(1)
                .padding(.bottom, layout.isCompact ? 6 : 10)
            transport
                .padding(.horizontal, layout.padding)
                .frame(maxWidth: .infinity)
                .frame(height: layout.playerHeight)
                .background(NotchPalette.surface1, in: shape)
                .overlay {
                    shape.strokeBorder(NotchPalette.borderColor(for: contrast), lineWidth: 0.75)
                        .allowsHitTesting(false)
                }
                .padding(.bottom, layout.isCompact ? 8 : 12)
            transcript
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, layout.isCompact ? NotchSpace.sm : NotchSpace.md)
        .padding(.top, layout.topInset)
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
