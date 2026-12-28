import AppKit

/// 以刘海的真实边缘为起点。宽度先打开，高度随后跟上，收起时沿原轮廓逆行。
struct NotchMorphGeometry {
    let small: CGRect
    let full: CGRect
    let flipped: Bool
    let popover: Bool

    /// 宽、高的偏移等量反向，两轴进度的平均值即为原始进度。
    /// 反向时用可见轮廓解出当前进度，避免再次叠加宽高差。
    private func progress(at rect: CGRect) -> CGFloat {
        let dw = full.width - small.width
        let dh = full.height - small.height
        let x = abs(dw) > 0.01 ? (rect.width - small.width) / dw : nil
        let y = abs(dh) > 0.01 ? (rect.height - small.height) / dh : nil
        let t = (x ?? y ?? 0) * 0.5 + (y ?? x ?? 0) * 0.5
        return min(1, max(0, t))
    }

    private func path(at t: CGFloat) -> CGPath {
        // 最大错峰为全程的 5%，导数始终为正，短距离反向不会回弹越界。
        let lead = (popover ? 0.14 : 0.20) * t * (1 - t)
        let x = t + lead
        let y = t - lead
        let width = small.width + (full.width - small.width) * x
        let height = small.height + (full.height - small.height) * y
        let originX = small.minX + (full.minX - small.minX) * x
        let originY = flipped ? full.minY : full.maxY - height
        let rect = CGRect(x: originX, y: originY, width: width, height: height)
        let startRadius: CGFloat = popover ? 4 : 8
        let endRadius = popover ? NotchRadius.notch : NotchRadius.panel
        return Self.path(rect, radius: startRadius + (endRadius - startRadius) * t,
                         flipped: flipped, roundAllCorners: popover)
    }

    /// 仅在切换瞬间取样，遮罩和阴影共享路径，逐帧插值交给 Core Animation。
    func paths(opening: Bool, previous: CGPath?) -> [CGPath] {
        let start = previous.map { progress(at: $0.boundingBoxOfPath) } ?? (opening ? 0 : 1)
        let end: CGFloat = opening ? 1 : 0
        let segments = max(1, Int(ceil(abs(end - start) * 12)))
        var result = [previous ?? path(at: start)]
        result.reserveCapacity(segments + 1)
        for index in 1...segments {
            let fraction = CGFloat(index) / CGFloat(segments)
            result.append(path(at: start + (end - start) * fraction))
        }
        return result
    }

    // 两端保持相同的路径指令；工作台顶角直角贴合刘海，悬停弹层四角圆角避免移除遮罩时跳变。
    static func path(_ rect: CGRect, radius: CGFloat, flipped: Bool, roundAllCorners: Bool) -> CGPath {
        if roundAllCorners {
            let r = min(radius, rect.width / 2, rect.height / 2)
            return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        }
        let top = flipped ? rect.minY : rect.maxY
        let bottom = flipped ? rect.maxY : rect.minY
        let r = min(radius, rect.width / 2, rect.height / 2)
        let tangent = bottom + (flipped ? -r : r)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX, y: top))
        path.addLine(to: CGPoint(x: rect.maxX, y: top))
        path.addLine(to: CGPoint(x: rect.maxX, y: tangent))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: bottom), control: CGPoint(x: rect.maxX, y: bottom))
        path.addLine(to: CGPoint(x: rect.minX + r, y: bottom))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: tangent), control: CGPoint(x: rect.minX, y: bottom))
        path.closeSubpath()
        return path
    }
}
