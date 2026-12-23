import Foundation

/// 行内 Markdown 词法扫描器：支持反斜杠转义、括号平衡链接、图片跳过、精确反引号计数与有界嵌套（如粗体内含代码/斜体）
enum MarkdownInlineParser {
    static func parse(in ns: NSString, range: NSRange, depth: Int = 0) -> [MarkdownInlineSpan] {
        guard range.length >= 2, depth <= 3 else { return [] }
        let end = NSMaxRange(range)
        var spans: [MarkdownInlineSpan] = []
        var i = range.location

        while i < end {
            let ch = ns.character(at: i)

            // 0. 反斜杠转义（如 \*、\`、\[、\~、\\）跳过下一个 ASCII 标点
            if ch == 0x5C, i + 1 < end, isEscapableASCII(ns.character(at: i + 1)) {
                i += 2
                continue
            }

            // 1. 图片语法 ![alt](url) 跳过前导 ! 与内部链接匹配，避免残留孤立 !
            if ch == 0x21, i + 1 < end, ns.character(at: i + 1) == 0x5B,
               let linkMatch = matchLink(in: ns, from: i + 1, limit: end) {
                i = NSMaxRange(linkMatch.fullRange)
                continue
            }

            // 2. 行内代码 `...`（严格匹配等长反引号，内部不再递归解析）
            if ch == 0x60 {
                var ticks = 1
                while i + ticks < end && ns.character(at: i + ticks) == 0x60 { ticks += 1 }
                if let close = findExactBacktickClose(in: ns, count: ticks, from: i + ticks, limit: end),
                   close.location > i + ticks {
                    let full = NSRange(location: i, length: NSMaxRange(close) - i)
                    let content = NSRange(location: i + ticks, length: close.location - (i + ticks))
                    spans.append(MarkdownInlineSpan(
                        kind: .inlineCode,
                        fullRange: full,
                        contentRange: content,
                        hiddenRanges: [NSRange(location: i, length: ticks), close]
                    ))
                    i = NSMaxRange(close)
                    continue
                }
                i += ticks
                continue
            }

            // 3. 链接 [label](url)（支持 URL 内嵌套括号与转义字符）
            if ch == 0x5B, let linkSpan = matchLink(in: ns, from: i, limit: end) {
                spans.append(linkSpan)
                i = NSMaxRange(linkSpan.fullRange)
                continue
            }

            // 4. 删除线 ~~...~~
            if ch == 0x7E, i + 1 < end, ns.character(at: i + 1) == 0x7E {
                if let matched = matchSymmetricDelimiter(
                    "~~",
                    kind: .strikethrough,
                    in: ns,
                    from: i,
                    limit: end,
                    allowEdgeSpaces: false
                ) {
                    spans.append(matched)
                    spans.append(contentsOf: parse(in: ns, range: matched.contentRange, depth: depth + 1))
                    i = NSMaxRange(matched.fullRange)
                    continue
                }
            }

            // 5. 粗斜体 ***...*** / 粗体 **...** / 斜体 *...*
            if ch == 0x2A {
                if i + 2 < end, ns.character(at: i + 1) == 0x2A, ns.character(at: i + 2) == 0x2A,
                   let matched = matchSymmetricDelimiter(
                       "***",
                       kind: .boldItalic,
                       in: ns,
                       from: i,
                       limit: end,
                       allowEdgeSpaces: false
                   ) {
                    spans.append(matched)
                    spans.append(contentsOf: parse(in: ns, range: matched.contentRange, depth: depth + 1))
                    i = NSMaxRange(matched.fullRange)
                    continue
                }
                if i + 1 < end, ns.character(at: i + 1) == 0x2A,
                   let matched = matchBoldDelimiter(in: ns, from: i, limit: end) {
                    spans.append(matched)
                    spans.append(contentsOf: parse(in: ns, range: matched.contentRange, depth: depth + 1))
                    i = NSMaxRange(matched.fullRange)
                    continue
                }
                if let matched = matchSymmetricDelimiter(
                    "*",
                    kind: .italic,
                    in: ns,
                    from: i,
                    limit: end,
                    allowEdgeSpaces: false
                ) {
                    spans.append(matched)
                    spans.append(contentsOf: parse(in: ns, range: matched.contentRange, depth: depth + 1))
                    i = NSMaxRange(matched.fullRange)
                    continue
                }
            }

            i += 1
        }

        return spans
    }

    private static func isEscapableASCII(_ ch: unichar) -> Bool {
        switch ch {
        case 0x21...0x2F, 0x3A...0x40, 0x5B...0x60, 0x7B...0x7E:
            return true
        default:
            return false
        }
    }

    private static func isEscaped(in ns: NSString, at index: Int, rangeStart: Int) -> Bool {
        var backslashes = 0
        var pos = index - 1
        while pos >= rangeStart && ns.character(at: pos) == 0x5C {
            backslashes += 1
            pos -= 1
        }
        return (backslashes % 2) == 1
    }

    private static func findExactBacktickClose(in ns: NSString, count: Int, from start: Int, limit: Int) -> NSRange? {
        var pos = start
        while pos < limit {
            if ns.character(at: pos) == 0x60 {
                var run = 1
                while pos + run < limit && ns.character(at: pos + run) == 0x60 { run += 1 }
                if run == count {
                    return NSRange(location: pos, length: run)
                }
                pos += run
            } else {
                pos += 1
            }
        }
        return nil
    }

    private static func matchLink(in ns: NSString, from start: Int, limit: Int) -> MarkdownInlineSpan? {
        var pos = start + 1
        var bracketDepth = 0
        var closeBracket = NSNotFound
        while pos < limit {
            let ch = ns.character(at: pos)
            if ch == 0x5C && pos + 1 < limit {
                pos += 2
                continue
            }
            if ch == 0x5B {
                bracketDepth += 1
            } else if ch == 0x5D {
                if bracketDepth == 0 {
                    closeBracket = pos
                    break
                }
                bracketDepth -= 1
            }
            pos += 1
        }
        guard closeBracket != NSNotFound,
              closeBracket > start + 1,
              closeBracket + 1 < limit,
              ns.character(at: closeBracket + 1) == 0x28 else {
            return nil
        }

        let urlStart = closeBracket + 2
        var urlPos = urlStart
        var parenDepth = 0
        var closeParen = NSNotFound
        while urlPos < limit {
            let ch = ns.character(at: urlPos)
            if ch == 0x5C && urlPos + 1 < limit {
                urlPos += 2
                continue
            }
            if ch == 0x20 || ch == 0x09 {
                return nil
            }
            if ch == 0x28 {
                parenDepth += 1
            } else if ch == 0x29 {
                if parenDepth == 0 {
                    closeParen = urlPos
                    break
                }
                parenDepth -= 1
            }
            urlPos += 1
        }

        guard closeParen != NSNotFound, closeParen > urlStart else { return nil }
        let urlStr = ns.substring(with: NSRange(location: urlStart, length: closeParen - urlStart))
        let full = NSRange(location: start, length: (closeParen + 1) - start)
        let content = NSRange(location: start + 1, length: closeBracket - (start + 1))
        let trailingHidden = NSRange(location: closeBracket, length: (closeParen + 1) - closeBracket)
        return MarkdownInlineSpan(
            kind: .link(url: urlStr),
            fullRange: full,
            contentRange: content,
            hiddenRanges: [NSRange(location: start, length: 1), trailingHidden]
        )
    }

    /// 粗体匹配支持尾部紧邻内层斜体的 `***`（如 `**粗体含 *斜体***` 会优先闭合最外层 `**`）
    private static func matchBoldDelimiter(in ns: NSString, from start: Int, limit: Int) -> MarkdownInlineSpan? {
        let contentStart = start + 2
        guard contentStart < limit else { return nil }

        var searchPos = contentStart
        while searchPos + 1 < limit {
            let found = ns.range(of: "**", options: [], range: NSRange(location: searchPos, length: limit - searchPos))
            guard found.location != NSNotFound else { return nil }
            if isEscaped(in: ns, at: found.location, rangeStart: contentStart) {
                searchPos = found.location + 1
                continue
            }
            // 若命中 `***` 结尾（前有未闭合单星号），让内层 `*` 占第一位、外层 `**` 占后两位
            var closeStart = found.location
            if closeStart + 2 < limit && ns.character(at: closeStart + 2) == 0x2A {
                let innerBefore = ns.substring(with: NSRange(location: contentStart, length: closeStart - contentStart))
                if innerBefore.contains("*") {
                    closeStart += 1
                }
            }
            let contentLen = closeStart - contentStart
            if contentLen > 0 {
                let trimmed = ns.substring(with: NSRange(location: contentStart, length: contentLen))
                    .trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty {
                    let closeRange = NSRange(location: closeStart, length: 2)
                    return MarkdownInlineSpan(
                        kind: .bold,
                        fullRange: NSRange(location: start, length: NSMaxRange(closeRange) - start),
                        contentRange: NSRange(location: contentStart, length: contentLen),
                        hiddenRanges: [NSRange(location: start, length: 2), closeRange]
                    )
                }
            }
            searchPos = found.location + 1
        }
        return nil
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
            if isEscaped(in: ns, at: found.location, rangeStart: contentStart) {
                searchPos = found.location + 1
                continue
            }
            let contentLen = found.location - contentStart
            if contentLen > 0 {
                let trimmedContent = ns.substring(with: NSRange(location: contentStart, length: contentLen))
                    .trimmingCharacters(in: .whitespaces)
                let edgeOK = allowEdgeSpaces || ns.character(at: found.location - 1) != 0x20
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
