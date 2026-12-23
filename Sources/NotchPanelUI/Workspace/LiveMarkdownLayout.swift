import AppKit
import NotchPanelCore

extension NSAttributedString.Key {
    static let liveMarkdownHidden = NSAttributedString.Key("notchpanel.liveMarkdownHidden")
    static let liveMarkdownInlineCode = NSAttributedString.Key("notchpanel.liveMarkdownInlineCode")
    static let liveMarkdownLinkURL = NSAttributedString.Key("notchpanel.liveMarkdownLinkURL")
}

/// 纯原生 TextKit 1 布局管理器：
/// 1. 对带 `.liveMarkdownHidden` 的语法符号直接输出 `.null` 字形属性，实现零宽度折叠隐藏而不破坏底层 Markdown 字符串
/// 2. 在绘制背景阶段叠加原生圆点、可点击圆形任务复选框、引用竖条、行内代码胶囊、代码块卡片与水平分隔线
final class LiveMarkdownLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    var parsedDocument = MarkdownDocumentParseResult(lines: [])
    var isSourceMode = false
    var activeSelection = NSRange(location: 0, length: 0)

    override init() {
        super.init()
        delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - 零宽折叠隐藏语法标记

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes charIndexes: UnsafePointer<Int>,
        font aFont: NSFont,
        forGlyphRange glyphRange: NSRange
    ) -> Int {
        guard !isSourceMode, let storage = textStorage, storage.length > 0 else { return 0 }
        let count = glyphRange.length
        guard count > 0 else { return 0 }

        var hasHidden = false
        for i in 0..<count {
            let charIndex = charIndexes[i]
            if charIndex < storage.length,
               (storage.attribute(.liveMarkdownHidden, at: charIndex, effectiveRange: nil) as? Bool) == true {
                hasHidden = true
                break
            }
        }
        guard hasHidden else { return 0 }

        var mutableGlyphs = Array(UnsafeBufferPointer(start: glyphs, count: count))
        var mutableProps = Array(UnsafeBufferPointer(start: props, count: count))
        for i in 0..<count {
            let charIndex = charIndexes[i]
            if charIndex < storage.length,
               (storage.attribute(.liveMarkdownHidden, at: charIndex, effectiveRange: nil) as? Bool) == true {
                mutableGlyphs[i] = 0
                mutableProps[i] = .null
            }
        }
        mutableGlyphs.withUnsafeBufferPointer { gBuf in
            mutableProps.withUnsafeBufferPointer { pBuf in
                layoutManager.setGlyphs(
                    gBuf.baseAddress!,
                    properties: pBuf.baseAddress!,
                    characterIndexes: charIndexes,
                    font: aFont,
                    forGlyphRange: glyphRange
                )
            }
        }
        return count
    }

    /// 禁止 TextKit 在被隐藏的语法前缀（如 `- [ ] `、`- `、`> `）末尾的空格处触发软换行，杜绝中文长句前出现空行
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldBreakLineByWordBeforeCharacterAt charIndex: Int
    ) -> Bool {
        guard !isSourceMode, let storage = textStorage, storage.length > 0 else { return true }
        if charIndex < storage.length,
           (storage.attribute(.liveMarkdownHidden, at: charIndex, effectiveRange: nil) as? Bool) == true {
            return false
        }
        if charIndex > 0, charIndex <= storage.length,
           (storage.attribute(.liveMarkdownHidden, at: charIndex - 1, effectiveRange: nil) as? Bool) == true {
            return false
        }
        return true
    }

    // MARK: - 块级与行内装饰绘制

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage,
              let container = textContainers.first,
              storage.length > 0 else { return }

        let visibleCharRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let containerWidth = container.containerSize.width

        drawCodeBlocks(in: visibleCharRange, container: container, width: containerWidth, origin: origin)

        if !isSourceMode {
            drawInlineCodePills(in: visibleCharRange, storage: storage, container: container, origin: origin)
            drawLineDecorations(in: visibleCharRange, container: container, width: containerWidth, origin: origin)
        }
    }

    /// 供点击命中检测：计算指定文本视图坐标下命中的任务清单复选框区间
    func checkboxRange(at textViewPoint: NSPoint, textContainerOrigin origin: NSPoint) -> NSRange? {
        guard !isSourceMode,
              let container = textContainers.first,
              let storage = textStorage,
              storage.length > 0 else { return nil }

        for line in parsedDocument.lines {
            guard case .taskList(let indent, _, let checkboxRange, _) = line.kind else { continue }
            guard let rect = checkboxDrawRect(for: line, indent: indent, container: container, origin: origin) else { continue }
            if rect.insetBy(dx: -5, dy: -5).contains(textViewPoint) {
                return checkboxRange
            }
        }
        return nil
    }

    private func drawCodeBlocks(
        in visibleCharRange: NSRange,
        container: NSTextContainer,
        width: CGFloat,
        origin: NSPoint
    ) {
        var groups: [Int: (startLine: MarkdownLineInfo, endLine: MarkdownLineInfo, language: String)] = [:]
        for line in parsedDocument.lines {
            switch line.kind {
            case .codeFenceOpen(let id, let lang):
                groups[id] = (line, line, lang)
            case .codeBody(let id), .codeFenceClose(let id):
                if var existing = groups[id] {
                    existing.endLine = line
                    groups[id] = existing
                }
            default:
                break
            }
        }

        for (_, group) in groups {
            let groupRange = NSRange(
                location: group.startLine.lineRange.location,
                length: max(1, NSMaxRange(group.endLine.fullLineRange) - group.startLine.lineRange.location)
            )
            guard NSIntersectionRange(groupRange, visibleCharRange).length > 0 else { continue }
            guard let topRect = lineFragmentRect(for: group.startLine, container: container),
                  let bottomRect = lineFragmentRect(for: group.endLine, container: container) else { continue }

            let cardRect = NSRect(
                x: origin.x + 2,
                y: origin.y + topRect.minY - 2,
                width: max(40, width - 4),
                height: max(22, bottomRect.maxY - topRect.minY + 4)
            )
            let path = NSBezierPath(roundedRect: cardRect, xRadius: 8, yRadius: 8)
            NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.13, alpha: 0.92).setFill()
            path.fill()
            NSColor.white.withAlphaComponent(0.065).setStroke()
            path.lineWidth = 0.7
            path.stroke()

            if !isSourceMode && !group.language.isEmpty && !lineContainsSelection(group.startLine) {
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

    private func drawInlineCodePills(
        in visibleCharRange: NSRange,
        storage: NSTextStorage,
        container: NSTextContainer,
        origin: NSPoint
    ) {
        storage.enumerateAttribute(.liveMarkdownInlineCode, in: visibleCharRange, options: []) { value, range, _ in
            guard (value as? Bool) == true, range.length > 0 else { return }
            let gRange = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard gRange.length > 0 else { return }
            enumerateEnclosingRects(forGlyphRange: gRange, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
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

    private func drawLineDecorations(
        in visibleCharRange: NSRange,
        container: NSTextContainer,
        width: CGFloat,
        origin: NSPoint
    ) {
        for line in parsedDocument.lines {
            guard NSIntersectionRange(line.fullLineRange, visibleCharRange).length > 0
                || line.lineRange.location == visibleCharRange.location else { continue }

            switch line.kind {
            case .bulletList(let indent, _, _):
                guard let frag = firstVisibleLineFragmentRect(for: line, container: container) else { continue }
                let level = min(4, indent / 2)
                let dotSize: CGFloat = level == 0 ? 4.5 : 4.0
                let x = origin.x + CGFloat(level) * 14 + 7
                let y = origin.y + frag.minY + (frag.height - 5.0) * 0.5 - dotSize * 0.5 + 1.5
                let dotRect = NSRect(x: x, y: y, width: dotSize, height: dotSize)
                if level == 0 {
                    NSColor(calibratedRed: 0.36, green: 0.74, blue: 0.92, alpha: 0.92).setFill()
                    NSBezierPath(ovalIn: dotRect).fill()
                } else {
                    NSColor(calibratedRed: 0.36, green: 0.74, blue: 0.92, alpha: 0.75).setStroke()
                    let ring = NSBezierPath(ovalIn: dotRect)
                    ring.lineWidth = 1.0
                    ring.stroke()
                }

            case .taskList(let indent, _, _, let checked):
                guard let boxRect = checkboxDrawRect(for: line, indent: indent, container: container, origin: origin) else { continue }
                let circle = NSBezierPath(ovalIn: boxRect)
                if checked {
                    NSColor(calibratedRed: 0.28, green: 0.66, blue: 1.0, alpha: 0.95).setFill()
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
                guard let frag = fullParagraphBoundingRect(for: line, container: container) else { continue }
                let barRect = NSRect(
                    x: origin.x + 5,
                    y: origin.y + frag.minY + 2,
                    width: 2.5,
                    height: max(12, frag.height - 6)
                )
                NSColor(calibratedRed: 0.36, green: 0.74, blue: 0.92, alpha: 0.58).setFill()
                NSBezierPath(roundedRect: barRect, xRadius: 1.25, yRadius: 1.25).fill()

            case .horizontalRule:
                guard !lineContainsSelection(line),
                      let frag = lineFragmentRect(for: line, container: container) else { continue }
                let y = origin.y + frag.midY - 1.5
                let hrRect = NSRect(x: origin.x + 2, y: y, width: max(20, width - 4), height: 1)
                NSColor.white.withAlphaComponent(0.14).setFill()
                hrRect.fill()

            default:
                break
            }
        }
    }

    private func checkboxDrawRect(
        for line: MarkdownLineInfo,
        indent: Int,
        container: NSTextContainer,
        origin: NSPoint
    ) -> NSRect? {
        guard let frag = firstVisibleLineFragmentRect(for: line, container: container) else { return nil }
        let level = min(4, indent / 2)
        let size: CGFloat = 13.5
        let x = origin.x + CGFloat(level) * 14 + 3
        let y = origin.y + frag.minY + (frag.height - 5.0) * 0.5 - size * 0.5 + 1.5
        return NSRect(x: x, y: y, width: size, height: size)
    }

    private func firstNonHiddenLocation(in line: MarkdownLineInfo, storage: NSTextStorage) -> Int {
        let limit = min(NSMaxRange(line.lineRange), storage.length)
        var loc = min(line.contentStart, limit)
        while loc < limit {
            if (storage.attribute(.liveMarkdownHidden, at: loc, effectiveRange: nil) as? Bool) != true {
                return loc
            }
            loc += 1
        }
        return min(line.lineRange.location, max(0, storage.length - 1))
    }

    private func firstVisibleLineFragmentRect(for line: MarkdownLineInfo, container: NSTextContainer) -> NSRect? {
        guard let storage = textStorage, storage.length > 0 else { return nil }
        let safeLoc = min(firstNonHiddenLocation(in: line, storage: storage), storage.length - 1)
        let glyphIdx = glyphIndexForCharacter(at: safeLoc)
        guard glyphIdx < numberOfGlyphs else {
            return extraLineFragmentRect.isEmpty ? nil : extraLineFragmentRect
        }
        return lineFragmentRect(forGlyphAt: glyphIdx, effectiveRange: nil)
    }

    private func fullParagraphBoundingRect(for line: MarkdownLineInfo, container: NSTextContainer) -> NSRect? {
        guard let storage = textStorage, storage.length > 0 else { return nil }
        let startLoc = min(firstNonHiddenLocation(in: line, storage: storage), storage.length - 1)
        let endLoc = min(max(startLoc, NSMaxRange(line.lineRange) - 1), storage.length - 1)
        let startG = glyphIndexForCharacter(at: startLoc)
        let endG = glyphIndexForCharacter(at: endLoc)
        guard startG < numberOfGlyphs, endG < numberOfGlyphs else { return nil }
        let top = lineFragmentRect(forGlyphAt: startG, effectiveRange: nil)
        let bottom = lineFragmentRect(forGlyphAt: endG, effectiveRange: nil)
        return top.union(bottom)
    }

    private func lineFragmentRect(for line: MarkdownLineInfo, container: NSTextContainer) -> NSRect? {
        guard let storage = textStorage, storage.length > 0 else { return nil }
        let safeLoc = min(line.lineRange.location, storage.length - 1)
        let glyphIdx = glyphIndexForCharacter(at: safeLoc)
        guard glyphIdx < numberOfGlyphs else {
            return extraLineFragmentRect.isEmpty ? nil : extraLineFragmentRect
        }
        return lineFragmentRect(forGlyphAt: glyphIdx, effectiveRange: nil)
    }

    private func lineContainsSelection(_ line: MarkdownLineInfo) -> Bool {
        let sel = activeSelection
        if sel.length == 0 {
            return sel.location >= line.lineRange.location && sel.location <= NSMaxRange(line.lineRange)
        }
        return NSIntersectionRange(sel, line.lineRange).length > 0
    }
}
