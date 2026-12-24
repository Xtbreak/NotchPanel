import AppKit
import NotchPanelCore

/// 实时 Markdown 视觉装饰绘制器：消费 MarkdownLineGeometry 统一几何结果，绘制代码块卡片、行内代码胶囊、圆点、任务复选框、引用竖条与水平线
enum MarkdownDecorationRenderer {
    static func drawCodeBlocks(
        layoutManager: LiveMarkdownLayoutManager,
        in visibleCharRange: NSRange,
        container: NSTextContainer,
        width: CGFloat,
        origin: NSPoint
    ) {
        let lines = layoutManager.parsedDocument.lines
        for group in layoutManager.codeBlocks {
            guard NSIntersectionRange(group.charRange, visibleCharRange).length > 0
                || group.charRange.location == visibleCharRange.location else { continue }
            guard group.startLineIndex < lines.count, group.endLineIndex < lines.count else { continue }
            let startLine = lines[group.startLineIndex]
            let endLine = lines[group.endLineIndex]
            guard let topRect = MarkdownLineGeometry.firstLineFragmentRect(for: startLine, layoutManager: layoutManager),
                  let bottomRect = MarkdownLineGeometry.fullParagraphBoundingRect(for: endLine, layoutManager: layoutManager) else {
                continue
            }

            let cardRect = NSRect(
                x: origin.x + 2,
                y: origin.y + topRect.minY - 2,
                width: max(40, width - 4),
                height: max(22, bottomRect.maxY - topRect.minY + 4)
            )
            let path = NSBezierPath(roundedRect: cardRect, xRadius: 8, yRadius: 8)
            NSColor(calibratedRed: 0.086, green: 0.090, blue: 0.102, alpha: 0.96).setFill()
            path.fill()
            NSColor.white.withAlphaComponent(0.07).setStroke()
            path.lineWidth = 0.75
            path.stroke()

            if !group.language.isEmpty && !layoutManager.lineContainsSelection(startLine) {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedSystemFont(ofSize: 9.5, weight: .medium),
                    .foregroundColor: NSColor.white.withAlphaComponent(0.38),
                ]
                let label = group.language as NSString
                let size = label.size(withAttributes: attrs)
                let labelPoint = NSPoint(
                    x: cardRect.maxX - size.width - 9,
                    y: cardRect.minY + 4
                )
                label.draw(at: labelPoint, withAttributes: attrs)
            }
        }
    }

    static func drawInlineCodePills(
        layoutManager: LiveMarkdownLayoutManager,
        in visibleCharRange: NSRange,
        storage: NSTextStorage,
        container: NSTextContainer,
        origin: NSPoint
    ) {
        storage.enumerateAttribute(.liveMarkdownInlineCode, in: visibleCharRange, options: []) { value, range, _ in
            guard (value as? Bool) == true, range.length > 0 else { return }
            let gRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard gRange.length > 0 else { return }
            layoutManager.enumerateEnclosingRects(
                forGlyphRange: gRange,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: container
            ) { rect, _ in
                let pillRect = NSRect(
                    x: origin.x + rect.minX - 3,
                    y: origin.y + rect.minY + 1,
                    width: rect.width + 6,
                    height: max(14, rect.height - 2)
                )
                let path = NSBezierPath(roundedRect: pillRect, xRadius: 4.5, yRadius: 4.5)
                NSColor.white.withAlphaComponent(0.085).setFill()
                path.fill()
                NSColor.white.withAlphaComponent(0.08).setStroke()
                path.lineWidth = 0.5
                path.stroke()
            }
        }
    }

    static func drawLineDecorations(
        layoutManager: LiveMarkdownLayoutManager,
        in visibleCharRange: NSRange,
        container: NSTextContainer,
        width: CGFloat,
        origin: NSPoint
    ) {
        let lines = layoutManager.parsedDocument.lines
        for idx in layoutManager.decoratedLineIndices {
            guard idx < lines.count else { continue }
            let line = lines[idx]
            guard NSIntersectionRange(line.fullLineRange, visibleCharRange).length > 0
                || line.lineRange.location == visibleCharRange.location else { continue }

            switch line.kind {
            case .bulletList(let indent, _, _):
                guard let dotRect = MarkdownLineGeometry.bulletDrawRect(
                    for: line,
                    indent: indent,
                    layoutManager: layoutManager,
                    origin: origin
                ) else { continue }
                let level = min(4, indent / 2)
                if level == 0 {
                    NSColor(calibratedRed: 0.302, green: 0.639, blue: 1.0, alpha: 0.92).setFill()
                    NSBezierPath(ovalIn: dotRect).fill()
                } else {
                    NSColor(calibratedRed: 0.302, green: 0.639, blue: 1.0, alpha: 0.72).setStroke()
                    let ring = NSBezierPath(ovalIn: dotRect)
                    ring.lineWidth = 1.0
                    ring.stroke()
                }

            case .taskList(let indent, _, _, let checked):
                guard let boxRect = MarkdownLineGeometry.checkboxDrawRect(
                    for: line,
                    indent: indent,
                    layoutManager: layoutManager,
                    origin: origin
                ) else { continue }
                let circle = NSBezierPath(ovalIn: boxRect)
                if checked {
                    NSColor(calibratedRed: 0.302, green: 0.639, blue: 1.0, alpha: 0.96).setFill()
                    circle.fill()
                    let check = NSBezierPath()
                    check.move(to: NSPoint(x: boxRect.minX + 3.4, y: boxRect.midY + 0.2))
                    check.line(to: NSPoint(x: boxRect.minX + 5.7, y: boxRect.maxY - 3.6))
                    check.line(to: NSPoint(x: boxRect.maxX - 3.1, y: boxRect.minY + 3.8))
                    NSColor.white.setStroke()
                    check.lineWidth = 1.5
                    check.lineCapStyle = .round
                    check.lineJoinStyle = .round
                    check.stroke()
                } else {
                    NSColor.white.withAlphaComponent(0.36).setStroke()
                    circle.lineWidth = 1.15
                    circle.stroke()
                }

            case .blockquote:
                guard let barRect = MarkdownLineGeometry.quoteBarDrawRect(
                    for: line,
                    layoutManager: layoutManager,
                    origin: origin
                ) else { continue }
                NSColor(calibratedRed: 0.302, green: 0.639, blue: 1.0, alpha: 0.55).setFill()
                NSBezierPath(roundedRect: barRect, xRadius: 1.25, yRadius: 1.25).fill()

            case .horizontalRule:
                guard !layoutManager.lineContainsSelection(line),
                      let frag = MarkdownLineGeometry.firstLineFragmentRect(for: line, layoutManager: layoutManager) else { continue }
                let y = origin.y + MarkdownLineGeometry.visualMidY(for: line, in: frag, layoutManager: layoutManager)
                let hrRect = NSRect(x: origin.x + 2, y: y, width: max(20, width - 4), height: 1)
                NSColor.white.withAlphaComponent(0.14).setFill()
                hrRect.fill()

            default:
                break
            }
        }
    }
}
