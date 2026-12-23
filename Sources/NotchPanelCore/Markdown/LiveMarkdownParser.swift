import Foundation

public enum MarkdownLineKind: Equatable, Sendable {
    case paragraph
    case heading(level: Int, markerRange: NSRange)
    case bulletList(indent: Int, markerRange: NSRange, bulletChar: String)
    case orderedList(indent: Int, number: Int, markerRange: NSRange)
    case taskList(indent: Int, markerRange: NSRange, checkboxRange: NSRange, checked: Bool)
    case blockquote(markerRange: NSRange)
    case horizontalRule
    case codeFenceOpen(blockID: Int, language: String)
    case codeFenceClose(blockID: Int)
    case codeBody(blockID: Int)
}

public enum MarkdownInlineKind: Equatable, Sendable {
    case bold
    case italic
    case boldItalic
    case strikethrough
    case inlineCode
    case link(url: String)
}

public struct MarkdownInlineSpan: Equatable, Sendable {
    public let kind: MarkdownInlineKind
    public let fullRange: NSRange
    public let contentRange: NSRange
    public let hiddenRanges: [NSRange]

    public init(kind: MarkdownInlineKind, fullRange: NSRange, contentRange: NSRange, hiddenRanges: [NSRange]) {
        self.kind = kind
        self.fullRange = fullRange
        self.contentRange = contentRange
        self.hiddenRanges = hiddenRanges
    }
}

public struct MarkdownLineInfo: Equatable, Sendable {
    public let lineIndex: Int
    public let lineRange: NSRange
    public let fullLineRange: NSRange
    public let contentStart: Int
    public let kind: MarkdownLineKind
    public let inlineSpans: [MarkdownInlineSpan]

    public init(
        lineIndex: Int,
        lineRange: NSRange,
        fullLineRange: NSRange,
        contentStart: Int,
        kind: MarkdownLineKind,
        inlineSpans: [MarkdownInlineSpan]
    ) {
        self.lineIndex = lineIndex
        self.lineRange = lineRange
        self.fullLineRange = fullLineRange
        self.contentStart = contentStart
        self.kind = kind
        self.inlineSpans = inlineSpans
    }
}

public struct MarkdownDocumentParseResult: Equatable, Sendable {
    public let lines: [MarkdownLineInfo]

    public init(lines: [MarkdownLineInfo]) {
        self.lines = lines
    }
}

/// 纯原生 UTF-16 NSRange Markdown 词法扫描器，供 Typora 风格即时渲染画布与编辑操作复用
public enum LiveMarkdownParser {
    public static func parse(_ text: String) -> MarkdownDocumentParseResult {
        let ns = text as NSString
        guard ns.length > 0 else { return MarkdownDocumentParseResult(lines: []) }

        var results: [MarkdownLineInfo] = []
        var lineIndex = 0
        var activeCodeBlockID: Int?
        var nextCodeBlockID = 0

        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines]) { _, lineRange, enclosingRange, _ in
            let lineText = ns.substring(with: lineRange)
            let trimmed = lineText.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                if let blockID = activeCodeBlockID {
                    results.append(MarkdownLineInfo(
                        lineIndex: lineIndex,
                        lineRange: lineRange,
                        fullLineRange: enclosingRange,
                        contentStart: lineRange.location,
                        kind: .codeFenceClose(blockID: blockID),
                        inlineSpans: []
                    ))
                    activeCodeBlockID = nil
                } else {
                    let blockID = nextCodeBlockID
                    nextCodeBlockID += 1
                    activeCodeBlockID = blockID
                    let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    results.append(MarkdownLineInfo(
                        lineIndex: lineIndex,
                        lineRange: lineRange,
                        fullLineRange: enclosingRange,
                        contentStart: lineRange.location,
                        kind: .codeFenceOpen(blockID: blockID, language: lang),
                        inlineSpans: []
                    ))
                }
                lineIndex += 1
                return
            }

            if let blockID = activeCodeBlockID {
                results.append(MarkdownLineInfo(
                    lineIndex: lineIndex,
                    lineRange: lineRange,
                    fullLineRange: enclosingRange,
                    contentStart: lineRange.location,
                    kind: .codeBody(blockID: blockID),
                    inlineSpans: []
                ))
                lineIndex += 1
                return
            }

            let (kind, contentStart) = classifyLine(lineText, lineRange: lineRange)
            let spans: [MarkdownInlineSpan]
            if case .horizontalRule = kind {
                spans = []
            } else {
                let contentLen = max(0, NSMaxRange(lineRange) - contentStart)
                let contentRange = NSRange(location: contentStart, length: contentLen)
                spans = parseInlineSpans(in: ns, range: contentRange)
            }

            results.append(MarkdownLineInfo(
                lineIndex: lineIndex,
                lineRange: lineRange,
                fullLineRange: enclosingRange,
                contentStart: contentStart,
                kind: kind,
                inlineSpans: spans
            ))
            lineIndex += 1
        }

        return MarkdownDocumentParseResult(lines: results)
    }

    private static func classifyLine(_ lineText: String, lineRange: NSRange) -> (MarkdownLineKind, Int) {
        let lineNS = lineText as NSString
        let len = lineNS.length
        guard len > 0 else { return (.paragraph, lineRange.location) }

        // 计算前导空格/Tab 缩进
        var pos = 0
        var indentCols = 0
        while pos < len {
            let ch = lineNS.character(at: pos)
            if ch == 0x20 { // space
                indentCols += 1
                pos += 1
            } else if ch == 0x09 { // tab
                indentCols += 2
                pos += 1
            } else {
                break
            }
        }
        guard pos < len else { return (.paragraph, lineRange.location) }

        // 水平分隔线（至少三个 - / * / _）
        if isHorizontalRule(lineText) {
            return (.horizontalRule, lineRange.location)
        }

        // 标题：# ~ ###### 后接空格（顶格或最多 3 空格）
        if indentCols <= 3, lineNS.character(at: pos) == 0x23 { // '#'
            var hashEnd = pos
            while hashEnd < len && lineNS.character(at: hashEnd) == 0x23 && (hashEnd - pos) < 6 {
                hashEnd += 1
            }
            let level = hashEnd - pos
            if level >= 1 && hashEnd < len && lineNS.character(at: hashEnd) == 0x20 {
                let markerLen = (hashEnd + 1)
                let markerRange = NSRange(location: lineRange.location, length: markerLen)
                return (.heading(level: level, markerRange: markerRange), lineRange.location + markerLen)
            }
        }

        // 引用：> 或 > 空格
        if lineNS.character(at: pos) == 0x3E { // '>'
            var markerEnd = pos + 1
            if markerEnd < len && lineNS.character(at: markerEnd) == 0x20 {
                markerEnd += 1
            }
            let markerRange = NSRange(location: lineRange.location, length: markerEnd)
            return (.blockquote(markerRange: markerRange), lineRange.location + markerEnd)
        }

        // 任务清单与无序列表：- / * / + 后接空格
        let ch = lineNS.character(at: pos)
        if (ch == 0x2D || ch == 0x2A || ch == 0x2B), // '-', '*', '+'
           pos + 1 < len, lineNS.character(at: pos + 1) == 0x20 {
            let bulletChar = String(UnicodeScalar(ch)!)
            // 检查任务清单：[ ] 或 [x] / [X] 后接空格
            if pos + 5 < len,
               lineNS.character(at: pos + 2) == 0x5B, // '['
               lineNS.character(at: pos + 4) == 0x5D, // ']'
               lineNS.character(at: pos + 5) == 0x20 {
                let stateChar = lineNS.character(at: pos + 3)
                if stateChar == 0x20 || stateChar == 0x78 || stateChar == 0x58 {
                    let checked = (stateChar == 0x78 || stateChar == 0x58)
                    let checkboxRange = NSRange(location: lineRange.location + pos + 2, length: 3)
                    let markerLen = pos + 6
                    let markerRange = NSRange(location: lineRange.location, length: markerLen)
                    return (.taskList(indent: indentCols, markerRange: markerRange, checkboxRange: checkboxRange, checked: checked),
                            lineRange.location + markerLen)
                }
            }
            let markerLen = pos + 2
            let markerRange = NSRange(location: lineRange.location, length: markerLen)
            return (.bulletList(indent: indentCols, markerRange: markerRange, bulletChar: bulletChar),
                    lineRange.location + markerLen)
        }

        // 有序列表：数字 + ". "
        if ch >= 0x30 && ch <= 0x39 {
            var digitEnd = pos
            while digitEnd < len && lineNS.character(at: digitEnd) >= 0x30 && lineNS.character(at: digitEnd) <= 0x39 && (digitEnd - pos) < 6 {
                digitEnd += 1
            }
            if digitEnd + 1 < len,
               lineNS.character(at: digitEnd) == 0x2E, // '.'
               lineNS.character(at: digitEnd + 1) == 0x20 {
                let numStr = lineNS.substring(with: NSRange(location: pos, length: digitEnd - pos))
                if let num = Int(numStr) {
                    let markerLen = digitEnd + 2
                    let markerRange = NSRange(location: lineRange.location, length: markerLen)
                    return (.orderedList(indent: indentCols, number: num, markerRange: markerRange),
                            lineRange.location + markerLen)
                }
            }
        }

        return (.paragraph, lineRange.location)
    }

    private static func isHorizontalRule(_ line: String) -> Bool {
        let stripped = line.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\t", with: "")
        guard stripped.count >= 3, let first = stripped.first, first == "-" || first == "*" || first == "_" else {
            return false
        }
        return stripped.allSatisfy { $0 == first }
    }

    static func parseInlineSpans(in ns: NSString, range: NSRange) -> [MarkdownInlineSpan] {
        guard range.length >= 2 else { return [] }
        let end = NSMaxRange(range)
        var spans: [MarkdownInlineSpan] = []
        var i = range.location

        while i < end {
            let ch = ns.character(at: i)

            // 1. 行内代码 `...`
            if ch == 0x60 { // '`'
                var ticks = 1
                while i + ticks < end && ns.character(at: i + ticks) == 0x60 { ticks += 1 }
                let delim = String(repeating: "`", count: ticks)
                let searchStart = i + ticks
                if searchStart < end {
                    let close = ns.range(of: delim, options: [], range: NSRange(location: searchStart, length: end - searchStart))
                    if close.location != NSNotFound && close.location > searchStart {
                        let full = NSRange(location: i, length: NSMaxRange(close) - i)
                        let content = NSRange(location: searchStart, length: close.location - searchStart)
                        spans.append(MarkdownInlineSpan(
                            kind: .inlineCode,
                            fullRange: full,
                            contentRange: content,
                            hiddenRanges: [NSRange(location: i, length: ticks), close]
                        ))
                        i = NSMaxRange(close)
                        continue
                    }
                }
                i += ticks
                continue
            }

            // 2. 链接 [label](url)
            if ch == 0x5B { // '['
                let closeBracket = ns.range(of: "](", options: [], range: NSRange(location: i + 1, length: end - (i + 1)))
                if closeBracket.location != NSNotFound && closeBracket.location > i + 1 {
                    let urlStart = NSMaxRange(closeBracket)
                    let closeParen = ns.range(of: ")", options: [], range: NSRange(location: urlStart, length: end - urlStart))
                    if closeParen.location != NSNotFound && closeParen.location > urlStart {
                        let urlStr = ns.substring(with: NSRange(location: urlStart, length: closeParen.location - urlStart))
                        if !urlStr.contains(" ") {
                            let full = NSRange(location: i, length: NSMaxRange(closeParen) - i)
                            let content = NSRange(location: i + 1, length: closeBracket.location - (i + 1))
                            let trailingHidden = NSRange(location: closeBracket.location, length: NSMaxRange(closeParen) - closeBracket.location)
                            spans.append(MarkdownInlineSpan(
                                kind: .link(url: urlStr),
                                fullRange: full,
                                contentRange: content,
                                hiddenRanges: [NSRange(location: i, length: 1), trailingHidden]
                            ))
                            i = NSMaxRange(closeParen)
                            continue
                        }
                    }
                }
            }

            // 3. 删除线 ~~...~~
            if ch == 0x7E, i + 1 < end, ns.character(at: i + 1) == 0x7E {
                if let matched = matchSymmetricDelimiter("~~", kind: .strikethrough, in: ns, from: i, limit: end, allowEdgeSpaces: false) {
                    spans.append(matched)
                    i = NSMaxRange(matched.fullRange)
                    continue
                }
            }

            // 4. 粗斜体 ***...*** / 粗体 **...** / 斜体 *...*
            if ch == 0x2A { // '*'
                if i + 2 < end, ns.character(at: i + 1) == 0x2A, ns.character(at: i + 2) == 0x2A,
                   let matched = matchSymmetricDelimiter("***", kind: .boldItalic, in: ns, from: i, limit: end, allowEdgeSpaces: false) {
                    spans.append(matched)
                    i = NSMaxRange(matched.fullRange)
                    continue
                }
                if i + 1 < end, ns.character(at: i + 1) == 0x2A,
                   let matched = matchSymmetricDelimiter("**", kind: .bold, in: ns, from: i, limit: end, allowEdgeSpaces: true) {
                    spans.append(matched)
                    i = NSMaxRange(matched.fullRange)
                    continue
                }
                if let matched = matchSymmetricDelimiter("*", kind: .italic, in: ns, from: i, limit: end, allowEdgeSpaces: false) {
                    spans.append(matched)
                    i = NSMaxRange(matched.fullRange)
                    continue
                }
            }

            i += 1
        }

        return spans
    }

    private static func matchSymmetricDelimiter(
        _ delim: String,
        kind: MarkdownInlineKind,
        in ns: NSString,
        from start: Int,
        limit: Int,
        allowEdgeSpaces: Bool
    ) -> MarkdownInlineSpan? {
        let dLen = (delim as NSString).length
        let contentStart = start + dLen
        guard contentStart < limit else { return nil }
        if !allowEdgeSpaces && ns.character(at: contentStart) == 0x20 { return nil }

        var searchPos = contentStart
        while searchPos < limit {
            let found = ns.range(of: delim, options: [], range: NSRange(location: searchPos, length: limit - searchPos))
            guard found.location != NSNotFound else { return nil }
            let contentLen = found.location - contentStart
            if contentLen > 0 {
                let trimmedContent = ns.substring(with: NSRange(location: contentStart, length: contentLen))
                    .trimmingCharacters(in: .whitespaces)
                let edgeOK = allowEdgeSpaces || ns.character(at: found.location - 1) != 0x20
                // 单星号斜体不吃掉紧邻的 ** 闭合符
                let notPartOfDouble = !(delim == "*" && found.location + 1 < limit && ns.character(at: found.location + 1) == 0x2A)
                if !trimmedContent.isEmpty && edgeOK && notPartOfDouble {
                    let full = NSRange(location: start, length: NSMaxRange(found) - start)
                    let content = NSRange(location: contentStart, length: contentLen)
                    return MarkdownInlineSpan(
                        kind: kind,
                        fullRange: full,
                        contentRange: content,
                        hiddenRanges: [NSRange(location: start, length: dLen), found]
                    )
                }
            }
            searchPos = found.location + 1
        }
        return nil
    }
}
