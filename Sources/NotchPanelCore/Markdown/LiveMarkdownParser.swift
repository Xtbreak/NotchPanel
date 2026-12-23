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
    public let isVirtualEOF: Bool

    public init(
        lineIndex: Int,
        lineRange: NSRange,
        fullLineRange: NSRange,
        contentStart: Int,
        kind: MarkdownLineKind,
        inlineSpans: [MarkdownInlineSpan],
        isVirtualEOF: Bool = false
    ) {
        self.lineIndex = lineIndex
        self.lineRange = lineRange
        self.fullLineRange = fullLineRange
        self.contentStart = contentStart
        self.kind = kind
        self.inlineSpans = inlineSpans
        self.isVirtualEOF = isVirtualEOF
    }

    /// 实时渲染模式下始终折叠隐藏的结构性前缀（圆点列表、任务清单、引用）
    public var alwaysHiddenPrefixRange: NSRange? {
        switch kind {
        case .bulletList(_, let markerRange, _),
             .taskList(_, let markerRange, _, _),
             .blockquote(let markerRange):
            return markerRange
        default:
            return nil
        }
    }

    /// 是否带有行尾换行符
    public var hasTrailingNewline: Bool {
        NSMaxRange(fullLineRange) > NSMaxRange(lineRange)
    }
}

public struct MarkdownDocumentParseResult: Equatable, Sendable {
    public let lines: [MarkdownLineInfo]

    public init(lines: [MarkdownLineInfo]) {
        self.lines = lines
    }

    public func line(containing location: Int) -> MarkdownLineInfo? {
        if let exact = lines.first(where: {
            !($0.isVirtualEOF) && location >= $0.lineRange.location && location <= NSMaxRange($0.lineRange)
        }) {
            return exact
        }
        return lines.first(where: {
            location >= $0.lineRange.location && location <= NSMaxRange($0.fullLineRange)
        })
    }

    public func lineIndex(containing location: Int) -> Int? {
        line(containing: location)?.lineIndex
    }
}

/// 纯原生 UTF-16 NSRange Markdown 词法扫描器，供 Typora 风格即时渲染画布与编辑操作复用
public enum LiveMarkdownParser {
    private struct ActiveFence {
        let blockID: Int
        let char: unichar
        let length: Int
    }

    public static func parse(_ text: String) -> MarkdownDocumentParseResult {
        let ns = text as NSString
        guard ns.length > 0 else {
            return MarkdownDocumentParseResult(lines: [
                MarkdownLineInfo(
                    lineIndex: 0,
                    lineRange: NSRange(location: 0, length: 0),
                    fullLineRange: NSRange(location: 0, length: 0),
                    contentStart: 0,
                    kind: .paragraph,
                    inlineSpans: [],
                    isVirtualEOF: true
                ),
            ])
        }

        var results: [MarkdownLineInfo] = []
        var lineIndex = 0
        var activeFence: ActiveFence?
        var nextCodeBlockID = 0

        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines]) { _, lineRange, enclosingRange, _ in
            let lineText = ns.substring(with: lineRange)

            if let fence = activeFence {
                if isClosingFence(lineText, matching: fence) {
                    results.append(MarkdownLineInfo(
                        lineIndex: lineIndex,
                        lineRange: lineRange,
                        fullLineRange: enclosingRange,
                        contentStart: lineRange.location,
                        kind: .codeFenceClose(blockID: fence.blockID),
                        inlineSpans: []
                    ))
                    activeFence = nil
                } else {
                    results.append(MarkdownLineInfo(
                        lineIndex: lineIndex,
                        lineRange: lineRange,
                        fullLineRange: enclosingRange,
                        contentStart: lineRange.location,
                        kind: .codeBody(blockID: fence.blockID),
                        inlineSpans: []
                    ))
                }
                lineIndex += 1
                return
            }

            if let opened = parseOpeningFence(lineText, nextBlockID: nextCodeBlockID) {
                nextCodeBlockID += 1
                activeFence = opened.fence
                results.append(MarkdownLineInfo(
                    lineIndex: lineIndex,
                    lineRange: lineRange,
                    fullLineRange: enclosingRange,
                    contentStart: lineRange.location,
                    kind: .codeFenceOpen(blockID: opened.fence.blockID, language: opened.language),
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
                spans = MarkdownInlineParser.parse(in: ns, range: contentRange)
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

        // 若原文以换行符结束，补齐末尾虚拟逻辑行，确保光标落在新空行或未闭合代码块末尾时仍有明确行上下文
        if let last = results.last, last.hasTrailingNewline {
            let eofKind: MarkdownLineKind = activeFence.map { .codeBody(blockID: $0.blockID) } ?? .paragraph
            results.append(MarkdownLineInfo(
                lineIndex: lineIndex,
                lineRange: NSRange(location: ns.length, length: 0),
                fullLineRange: NSRange(location: ns.length, length: 0),
                contentStart: ns.length,
                kind: eofKind,
                inlineSpans: [],
                isVirtualEOF: true
            ))
        }

        return MarkdownDocumentParseResult(lines: results)
    }

    private static func parseOpeningFence(_ lineText: String, nextBlockID: Int) -> (fence: ActiveFence, language: String)? {
        let trimmed = lineText.trimmingCharacters(in: .whitespaces)
        let ns = trimmed as NSString
        guard ns.length >= 3 else { return nil }
        let ch = ns.character(at: 0)
        guard ch == 0x60 || ch == 0x7E else { return nil } // '`' or '~'
        var count = 0
        while count < ns.length && ns.character(at: count) == ch { count += 1 }
        guard count >= 3 else { return nil }
        let rest = ns.substring(from: count).trimmingCharacters(in: .whitespaces)
        // 反引号开围栏信息串中不得再包含反引号
        if ch == 0x60 && rest.contains("`") { return nil }
        return (ActiveFence(blockID: nextBlockID, char: ch, length: count), rest)
    }

    private static func isClosingFence(_ lineText: String, matching fence: ActiveFence) -> Bool {
        let trimmed = lineText.trimmingCharacters(in: .whitespaces)
        let ns = trimmed as NSString
        guard ns.length >= fence.length else { return false }
        var count = 0
        while count < ns.length && ns.character(at: count) == fence.char { count += 1 }
        return count >= fence.length && count == ns.length
    }

    private static func classifyLine(_ lineText: String, lineRange: NSRange) -> (MarkdownLineKind, Int) {
        let lineNS = lineText as NSString
        let len = lineNS.length
        guard len > 0 else { return (.paragraph, lineRange.location) }

        var pos = 0
        var indentCols = 0
        while pos < len {
            let ch = lineNS.character(at: pos)
            if ch == 0x20 {
                indentCols += 1
                pos += 1
            } else if ch == 0x09 {
                indentCols += 2
                pos += 1
            } else {
                break
            }
        }
        guard pos < len else { return (.paragraph, lineRange.location) }

        if isHorizontalRule(lineText) {
            return (.horizontalRule, lineRange.location)
        }

        // 标题：# ~ ###### 后接空格（顶格或最多 3 空格）
        if indentCols <= 3, lineNS.character(at: pos) == 0x23 {
            var hashEnd = pos
            while hashEnd < len && lineNS.character(at: hashEnd) == 0x23 && (hashEnd - pos) < 6 {
                hashEnd += 1
            }
            let level = hashEnd - pos
            if level >= 1 && hashEnd < len && lineNS.character(at: hashEnd) == 0x20 {
                let markerLen = hashEnd + 1
                let markerRange = NSRange(location: lineRange.location, length: markerLen)
                return (.heading(level: level, markerRange: markerRange), lineRange.location + markerLen)
            }
        }

        // 引用：> 或 > 空格
        if lineNS.character(at: pos) == 0x3E {
            var markerEnd = pos + 1
            if markerEnd < len && lineNS.character(at: markerEnd) == 0x20 {
                markerEnd += 1
            }
            let markerRange = NSRange(location: lineRange.location, length: markerEnd)
            return (.blockquote(markerRange: markerRange), lineRange.location + markerEnd)
        }

        // 任务清单与无序列表：- / * / + 后接空格
        let ch = lineNS.character(at: pos)
        if (ch == 0x2D || ch == 0x2A || ch == 0x2B),
           pos + 1 < len, lineNS.character(at: pos + 1) == 0x20 {
            let bulletChar = String(UnicodeScalar(ch)!)
            // 支持 `- [ ] 内容` 与行尾无空格的空任务 `- [ ]` / `- [x]`
            if pos + 4 < len,
               lineNS.character(at: pos + 2) == 0x5B,
               lineNS.character(at: pos + 4) == 0x5D {
                let stateChar = lineNS.character(at: pos + 3)
                let trailingOK = (pos + 5 == len) || (pos + 5 < len && lineNS.character(at: pos + 5) == 0x20)
                if trailingOK && (stateChar == 0x20 || stateChar == 0x78 || stateChar == 0x58) {
                    let checked = (stateChar == 0x78 || stateChar == 0x58)
                    let checkboxRange = NSRange(location: lineRange.location + pos + 2, length: 3)
                    let markerLen = (pos + 5 < len && lineNS.character(at: pos + 5) == 0x20) ? (pos + 6) : (pos + 5)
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

        // 有序列表：1~6 位数字 + ". "
        if ch >= 0x30 && ch <= 0x39 {
            var digitEnd = pos
            while digitEnd < len && lineNS.character(at: digitEnd) >= 0x30 && lineNS.character(at: digitEnd) <= 0x39 && (digitEnd - pos) < 6 {
                digitEnd += 1
            }
            if digitEnd + 1 < len,
               lineNS.character(at: digitEnd) == 0x2E,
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
}
