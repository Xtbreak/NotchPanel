import AppKit
import NotchPanelCore

/// 实时 Markdown 统一几何计算层：圆点绘制、复选框绘制与点击命中、引用竖条、代码块卡片与测试断言共享同一套锚点逻辑
enum MarkdownLineGeometry {
    /// 计算逻辑行的有效锚点字符索引：
    /// 1. 优先取本行内容区的第一个非隐藏字符
    /// 2. 空语法行（如 `- \n`、`- [ ] \n`、`> \n`、`---\n`）若带换行符，锚定到本行自身的换行符
    /// 3. 末尾无换行的空语法行（如 `A\n- `）锚定到本行零宽控制字形起点
    /// 4. 虚拟 EOF 行返回 nil，由调用方读取 `extraLineFragmentRect`
    static func anchorLocation(for line: MarkdownLineInfo, storage: NSTextStorage) -> Int? {
        guard !line.isVirtualEOF, storage.length > 0 else { return nil }
        let lineEnd = min(NSMaxRange(line.lineRange), storage.length)
        var loc = min(line.contentStart, lineEnd)
        while loc < lineEnd {
            if (storage.attribute(.liveMarkdownHidden, at: loc, effectiveRange: nil) as? Bool) != true {
                return loc
            }
            loc += 1
        }
        if line.hasTrailingNewline {
            let newlineLoc = NSMaxRange(line.lineRange)
            if newlineLoc < storage.length {
                return newlineLoc
            }
        }
        guard line.lineRange.location < storage.length else { return nil }
        return line.lineRange.location
    }

    static func firstLineFragmentRect(
        for line: MarkdownLineInfo,
        layoutManager: LiveMarkdownLayoutManager
    ) -> NSRect? {
        guard let storage = layoutManager.textStorage else { return nil }
        if line.isVirtualEOF {
            let extra = layoutManager.extraLineFragmentRect
            return extra.isEmpty ? nil : extra
        }
        guard let loc = anchorLocation(for: line, storage: storage) else {
            let extra = layoutManager.extraLineFragmentRect
            return extra.isEmpty ? nil : extra
        }
        let glyphIdx = layoutManager.glyphIndexForCharacter(at: loc)
        guard glyphIdx < layoutManager.numberOfGlyphs else {
            let extra = layoutManager.extraLineFragmentRect
            return extra.isEmpty ? nil : extra
        }
        let rect = layoutManager.lineFragmentRect(forGlyphAt: glyphIdx, effectiveRange: nil)
        return rect.isEmpty ? nil : rect
    }

    static func fullParagraphBoundingRect(
        for line: MarkdownLineInfo,
        layoutManager: LiveMarkdownLayoutManager
    ) -> NSRect? {
        guard let storage = layoutManager.textStorage else { return nil }
        if line.isVirtualEOF {
            let extra = layoutManager.extraLineFragmentRect
            return extra.isEmpty ? nil : extra
        }
        guard let startLoc = anchorLocation(for: line, storage: storage) else { return nil }
        let endLoc: Int
        if line.lineRange.length > 0 {
            endLoc = min(max(startLoc, NSMaxRange(line.lineRange) - 1), storage.length - 1)
        } else {
            endLoc = startLoc
        }

        let startGlyph = layoutManager.glyphIndexForCharacter(at: startLoc)
        let endGlyph = layoutManager.glyphIndexForCharacter(at: endLoc)
        guard startGlyph < layoutManager.numberOfGlyphs else {
            let extra = layoutManager.extraLineFragmentRect
            return extra.isEmpty ? nil : extra
        }
        let safeEndGlyph = min(max(startGlyph, endGlyph), layoutManager.numberOfGlyphs - 1)
        let top = layoutManager.lineFragmentRect(forGlyphAt: startGlyph, effectiveRange: nil)
        let bottom = layoutManager.lineFragmentRect(forGlyphAt: safeEndGlyph, effectiveRange: nil)
        return top.union(bottom)
    }

    /// 计算逻辑行首视觉行的视觉垂直中心（基于字形基线与字体 capHeight，不依赖硬编码偏移）
    static func visualMidY(
        for line: MarkdownLineInfo,
        in frag: NSRect,
        layoutManager: LiveMarkdownLayoutManager
    ) -> CGFloat {
        guard let storage = layoutManager.textStorage,
              let loc = anchorLocation(for: line, storage: storage),
              loc < storage.length else {
            return frag.minY + min(frag.height * 0.5, 8.5)
        }
        let font = (storage.attribute(.font, at: loc, effectiveRange: nil) as? NSFont)
            ?? NSFont.systemFont(ofSize: 12.5, weight: .regular)
        let glyphIdx = layoutManager.glyphIndexForCharacter(at: loc)
        if glyphIdx < layoutManager.numberOfGlyphs {
            let glyphPoint = layoutManager.location(forGlyphAt: glyphIdx)
            if glyphPoint.y > 0 {
                return frag.minY + glyphPoint.y - font.capHeight * 0.48
            }
        }
        return frag.minY + font.ascender - font.capHeight * 0.48
    }

    static func bulletDrawRect(
        for line: MarkdownLineInfo,
        indent: Int,
        layoutManager: LiveMarkdownLayoutManager,
        origin: NSPoint
    ) -> NSRect? {
        guard let frag = firstLineFragmentRect(for: line, layoutManager: layoutManager) else { return nil }
        let level = min(4, indent / 2)
        let dotSize: CGFloat = level == 0 ? 4.6 : 4.2
        let x = origin.x + CGFloat(level) * 14 + 7
        let midY = origin.y + visualMidY(for: line, in: frag, layoutManager: layoutManager)
        return NSRect(x: x, y: midY - dotSize * 0.5, width: dotSize, height: dotSize)
    }

    static func checkboxDrawRect(
        for line: MarkdownLineInfo,
        indent: Int,
        layoutManager: LiveMarkdownLayoutManager,
        origin: NSPoint
    ) -> NSRect? {
        guard let frag = firstLineFragmentRect(for: line, layoutManager: layoutManager) else { return nil }
        let level = min(4, indent / 2)
        let size: CGFloat = 13.5
        let x = origin.x + CGFloat(level) * 14 + 3
        let midY = origin.y + visualMidY(for: line, in: frag, layoutManager: layoutManager)
        return NSRect(x: x, y: midY - size * 0.5, width: size, height: size)
    }

    static func quoteBarDrawRect(
        for line: MarkdownLineInfo,
        layoutManager: LiveMarkdownLayoutManager,
        origin: NSPoint
    ) -> NSRect? {
        guard let frag = fullParagraphBoundingRect(for: line, layoutManager: layoutManager) else { return nil }
        return NSRect(
            x: origin.x + 5,
            y: origin.y + frag.minY + 2,
            width: 2.5,
            height: max(12, frag.height - 6)
        )
    }

    /// 供鼠标移动与单击复用：仅遍历可见任务行进行复选框命中检测
    static func checkboxRange(
        at textViewPoint: NSPoint,
        textContainerOrigin origin: NSPoint,
        visibleRect: NSRect?,
        layoutManager: LiveMarkdownLayoutManager
    ) -> NSRange? {
        guard !layoutManager.isSourceMode,
              let storage = layoutManager.textStorage,
              storage.length > 0 else { return nil }

        let visibleCharRange: NSRange? = {
            guard let visRect = visibleRect, let container = layoutManager.textContainers.first else { return nil }
            let containerRect = NSRect(
                x: visRect.minX - origin.x,
                y: visRect.minY - origin.y,
                width: visRect.width,
                height: visRect.height
            )
            let gRange = layoutManager.glyphRange(forBoundingRect: containerRect, in: container)
            return layoutManager.characterRange(forGlyphRange: gRange, actualGlyphRange: nil)
        }()

        let lines = layoutManager.parsedDocument.lines
        for idx in layoutManager.taskLineIndices {
            guard idx < lines.count else { continue }
            let line = lines[idx]
            if let visChars = visibleCharRange,
               NSIntersectionRange(line.fullLineRange, visChars).length == 0,
               line.lineRange.location != visChars.location {
                continue
            }
            guard case .taskList(let indent, _, let checkboxRange, _) = line.kind else { continue }
            guard let rect = checkboxDrawRect(for: line, indent: indent, layoutManager: layoutManager, origin: origin) else { continue }
            if rect.insetBy(dx: -4, dy: -4).contains(textViewPoint) {
                return checkboxRange
            }
        }
        return nil
    }
}
