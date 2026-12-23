import Foundation

public enum MarkdownSelectionIntent: Equatable, Sendable {
    case mouse
    case moveLeft
    case moveRight
    case moveUp
    case moveDown
    case lineStart
    case textInsertion
    case programmatic
}

/// 纯函数光标与选区归一化器：确保实时预览态下光标永不滞留在隐藏结构前缀内部或隐藏链接 URL 内部，同时不破坏源码模式与原生选区语义
public enum MarkdownSelectionResolver {
    public static func clampedSelection(_ range: NSRange, maxLength: Int) -> NSRange {
        let safeMax = max(0, maxLength)
        let loc = min(max(0, range.location), safeMax)
        let len = min(max(0, range.length), safeMax - loc)
        return NSRange(location: loc, length: len)
    }

    /// 归一化折叠光标落点；非空选区或源码模式仅做安全边界裁剪
    public static func resolveCaret(
        proposed: NSRange,
        previous: NSRange,
        in document: MarkdownDocumentParseResult,
        textLength: Int,
        isSourceMode: Bool,
        intent: MarkdownSelectionIntent
    ) -> NSRange {
        let clamped = clampedSelection(proposed, maxLength: textLength)
        guard !isSourceMode, clamped.length == 0 else { return clamped }
        guard let line = document.line(containing: clamped.location) else { return clamped }

        var target = clamped.location

        // 1. 绝不让光标停留在始终折叠隐藏的结构前缀内部（`- `、`- [ ] `、`> `）
        if let prefix = line.alwaysHiddenPrefixRange,
           target >= prefix.location && target < NSMaxRange(prefix) {
            switch intent {
            case .moveLeft:
                // 从内容起点向左移动时直接越过前缀跳到上一行末尾；首行则停留在内容起点
                if line.lineIndex > 0 {
                    let prevLine = document.lines[line.lineIndex - 1]
                    target = NSMaxRange(prevLine.lineRange)
                } else {
                    target = line.contentStart
                }
            case .mouse, .moveRight, .moveUp, .moveDown, .lineStart, .textInsertion, .programmatic:
                target = line.contentStart
            }
        }

        // 2. 鼠标单击命中此前处于折叠态的行内语法隐藏标记（如 `](url)` 或关闭 `**`）时，吸附到内容边界，避免落入隐藏 URL 中段
        if intent == .mouse,
           let targetLine = document.line(containing: target) {
            for span in targetLine.inlineSpans {
                let wasSpanRevealed = spanContains(span.fullRange, selection: previous)
                if wasSpanRevealed { continue }
                guard let hitHidden = span.hiddenRanges.first(where: {
                    target >= $0.location && target <= NSMaxRange($0)
                }) else { continue }

                if hitHidden.location == span.fullRange.location {
                    // 命中左边界隐藏符号（如 `[` 或开 `**`）：吸附到内容起点
                    if target > hitHidden.location {
                        target = span.contentRange.location
                    }
                } else {
                    // 命中右边界隐藏符号（如 `](https://...)` 或闭 `**`）：吸附到内容末尾
                    if target > NSMaxRange(span.contentRange) && target < NSMaxRange(span.fullRange) {
                        target = NSMaxRange(span.contentRange)
                    }
                }
                break
            }
        }

        return clampedSelection(NSRange(location: target, length: 0), maxLength: textLength)
    }

    /// 计算与选区相交的所有显露签名（覆盖跨行选区，供 Coordinator 缓存判等避免漏刷）
    public static func revealSignature(
        for document: MarkdownDocumentParseResult,
        selection: NSRange,
        isSourceMode: Bool
    ) -> String {
        if isSourceMode { return "source" }
        var parts: [String] = []
        for line in document.lines {
            guard lineContains(line, selection: selection) else { continue }
            var linePart = "L\(line.lineIndex)"
            switch line.kind {
            case .heading, .horizontalRule, .codeFenceOpen, .codeFenceClose:
                linePart += "B"
            default:
                break
            }
            for span in line.inlineSpans where spanContains(span.fullRange, selection: selection) {
                linePart += "|\(span.fullRange.location):\(span.fullRange.length)"
            }
            parts.append(linePart)
        }
        return parts.joined(separator: ";")
    }

    /// 返回选区当前命中的所有逻辑行索引集合（用于增量样式失效）
    public static func activeLineIndices(
        for document: MarkdownDocumentParseResult,
        selection: NSRange
    ) -> Set<Int> {
        var result: Set<Int> = []
        for line in document.lines where lineContains(line, selection: selection) {
            result.insert(line.lineIndex)
        }
        return result
    }

    public static func lineContains(_ line: MarkdownLineInfo, selection: NSRange) -> Bool {
        if selection.length == 0 {
            return selection.location >= line.lineRange.location && selection.location <= NSMaxRange(line.lineRange)
        }
        if line.isVirtualEOF {
            return NSMaxRange(selection) >= line.lineRange.location
        }
        return NSIntersectionRange(selection, line.fullLineRange).length > 0
            || (selection.location == NSMaxRange(line.lineRange) && selection.length == 0)
    }

    public static func spanContains(_ range: NSRange, selection: NSRange) -> Bool {
        if selection.length == 0 {
            return selection.location >= range.location && selection.location <= NSMaxRange(range)
        }
        return NSIntersectionRange(selection, range).length > 0
    }
}
