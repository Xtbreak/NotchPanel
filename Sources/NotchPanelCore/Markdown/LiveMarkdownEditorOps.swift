import Foundation

public struct MarkdownTextEdit: Equatable, Sendable {
    public let replaceRange: NSRange
    public let replacement: String
    public let selectedRange: NSRange

    public init(replaceRange: NSRange, replacement: String, selectedRange: NSRange) {
        self.replaceRange = replaceRange
        self.replacement = replacement
        self.selectedRange = selectedRange
    }
}

/// 纯函数 Markdown 写作交互辅助：智能回车续行、退格/向前删、多行缩进、快捷键包裹、标题切换、清单勾选与输入法行首直通
public enum LiveMarkdownEditorOps {
    public static func smartNewline(in text: String, at location: Int) -> MarkdownTextEdit? {
        let ns = text as NSString
        let safeLoc = min(max(0, location), ns.length)
        let doc = LiveMarkdownParser.parse(text)
        guard let line = doc.line(containing: safeLoc), !line.isVirtualEOF else { return nil }

        let contentLen = max(0, NSMaxRange(line.lineRange) - line.contentStart)
        let contentText = ns.substring(with: NSRange(location: line.contentStart, length: contentLen))
            .trimmingCharacters(in: .whitespaces)
        let rawIndent = leadingWhitespace(in: ns, lineRange: line.lineRange)
        // 若光标误落入隐藏结构前缀内部，先归一化到内容起点，避免把 `- ` 拆断
        let insertLoc = max(safeLoc, line.contentStart)

        switch line.kind {
        case .taskList(_, let markerRange, _, _):
            if contentText.isEmpty {
                return makeSafeEdit(textLength: ns.length, replaceRange: line.lineRange, replacement: "", selectedRange: NSRange(location: line.lineRange.location, length: 0))
            }
            let bulletChar = firstNonSpaceChar(in: ns, range: markerRange) ?? "-"
            let insertion = "\n" + rawIndent + "\(bulletChar) [ ] "
            return makeSafeEdit(
                textLength: ns.length,
                replaceRange: NSRange(location: insertLoc, length: 0),
                replacement: insertion,
                selectedRange: NSRange(location: insertLoc + (insertion as NSString).length, length: 0)
            )

        case .bulletList(_, _, let bulletChar):
            if contentText.isEmpty {
                return makeSafeEdit(textLength: ns.length, replaceRange: line.lineRange, replacement: "", selectedRange: NSRange(location: line.lineRange.location, length: 0))
            }
            let insertion = "\n" + rawIndent + "\(bulletChar) "
            return makeSafeEdit(
                textLength: ns.length,
                replaceRange: NSRange(location: insertLoc, length: 0),
                replacement: insertion,
                selectedRange: NSRange(location: insertLoc + (insertion as NSString).length, length: 0)
            )

        case .orderedList(_, let number, _):
            if contentText.isEmpty {
                return makeSafeEdit(textLength: ns.length, replaceRange: line.lineRange, replacement: "", selectedRange: NSRange(location: line.lineRange.location, length: 0))
            }
            let insertion = "\n" + rawIndent + "\(number + 1). "
            return makeSafeEdit(
                textLength: ns.length,
                replaceRange: NSRange(location: insertLoc, length: 0),
                replacement: insertion,
                selectedRange: NSRange(location: insertLoc + (insertion as NSString).length, length: 0)
            )

        case .blockquote:
            if contentText.isEmpty {
                return makeSafeEdit(textLength: ns.length, replaceRange: line.lineRange, replacement: "", selectedRange: NSRange(location: line.lineRange.location, length: 0))
            }
            let insertion = "\n" + rawIndent + "> "
            return makeSafeEdit(
                textLength: ns.length,
                replaceRange: NSRange(location: insertLoc, length: 0),
                replacement: insertion,
                selectedRange: NSRange(location: insertLoc + (insertion as NSString).length, length: 0)
            )

        default:
            return nil
        }
    }

    /// 光标紧贴隐藏列表/任务/引用/标题前缀之后按退格，一次性移除整段前缀
    public static func smartBackspace(in text: String, at location: Int) -> MarkdownTextEdit? {
        let ns = text as NSString
        let safeLoc = min(max(0, location), ns.length)
        let doc = LiveMarkdownParser.parse(text)
        guard let line = doc.line(containing: safeLoc), !line.isVirtualEOF else { return nil }
        guard safeLoc == line.contentStart else { return nil }

        switch line.kind {
        case .bulletList(_, let markerRange, _),
             .taskList(_, let markerRange, _, _),
             .blockquote(let markerRange),
             .orderedList(_, _, let markerRange),
             .heading(_, let markerRange):
            return makeSafeEdit(
                textLength: ns.length,
                replaceRange: markerRange,
                replacement: "",
                selectedRange: NSRange(location: markerRange.location, length: 0)
            )
        default:
            return nil
        }
    }

    /// 在非空行末尾按向前删除（Fn+Delete）且下一行带隐藏列表/任务/引用前缀时，一并移除换行与隐藏前缀，避免残留孤立 `- `
    public static func smartDeleteForward(in text: String, at location: Int) -> MarkdownTextEdit? {
        let ns = text as NSString
        let safeLoc = min(max(0, location), ns.length)
        let doc = LiveMarkdownParser.parse(text)
        guard let line = doc.line(containing: safeLoc),
              !line.isVirtualEOF,
              line.hasTrailingNewline,
              safeLoc == NSMaxRange(line.lineRange),
              line.lineRange.length > 0,
              line.lineIndex + 1 < doc.lines.count else {
            return nil
        }
        let nextLine = doc.lines[line.lineIndex + 1]
        guard let nextPrefix = nextLine.alwaysHiddenPrefixRange else { return nil }
        let deleteRange = NSRange(location: safeLoc, length: NSMaxRange(nextPrefix) - safeLoc)
        return makeSafeEdit(
            textLength: ns.length,
            replaceRange: deleteRange,
            replacement: "",
            selectedRange: NSRange(location: safeLoc, length: 0)
        )
    }

    public static func toggleWrap(in text: String, selection: NSRange, prefix: String, suffix: String) -> MarkdownTextEdit {
        let ns = text as NSString
        let sel = MarkdownSelectionResolver.clampedSelection(selection, maxLength: ns.length)
        var effectivePrefix = prefix
        var effectiveSuffix = suffix
        let selected = ns.substring(with: sel)

        // 1. 链接快捷键若当前已在链接区间内，直接解包为纯文字避免嵌套 `[[...](url)](https://)`
        if prefix == "[" && suffix.hasPrefix("](") {
            let doc = LiveMarkdownParser.parse(text)
            if let line = doc.line(containing: sel.location),
               let link = line.inlineSpans.first(where: {
                   if case .link = $0.kind {
                       return MarkdownSelectionResolver.spanContains($0.fullRange, selection: sel)
                   }
                   return false
               }) {
                let label = ns.substring(with: link.contentRange)
                return makeSafeEdit(
                    textLength: ns.length,
                    replaceRange: link.fullRange,
                    replacement: label,
                    selectedRange: NSRange(location: link.fullRange.location, length: (label as NSString).length)
                )
            }
        }

        // 2. 行内代码内容本身含反引号时自动升级为双反引号
        if prefix == "`" && suffix == "`" && selected.contains("`") {
            effectivePrefix = "`` "
            effectiveSuffix = " ``"
        }

        let pLen = (effectivePrefix as NSString).length
        let sLen = (effectiveSuffix as NSString).length

        // 3. 选区外侧已被相同标记包裹 -> 解除包裹
        if sel.location >= pLen && NSMaxRange(sel) + sLen <= ns.length {
            let before = ns.substring(with: NSRange(location: sel.location - pLen, length: pLen))
            let after = ns.substring(with: NSRange(location: NSMaxRange(sel), length: sLen))
            if before == effectivePrefix && after == effectiveSuffix {
                let outer = NSRange(location: sel.location - pLen, length: sel.length + pLen + sLen)
                return makeSafeEdit(
                    textLength: ns.length,
                    replaceRange: outer,
                    replacement: selected,
                    selectedRange: NSRange(location: outer.location, length: sel.length)
                )
            }
        }

        // 4. 选区自身首尾已含完整标记（例如选中了 `**粗体**` 后按 ⌘B）-> 直接解包
        if sel.length >= pLen + sLen && selected.hasPrefix(effectivePrefix) && selected.hasSuffix(effectiveSuffix) {
            let innerRange = NSRange(location: pLen, length: sel.length - pLen - sLen)
            let inner = (selected as NSString).substring(with: innerRange)
            return makeSafeEdit(
                textLength: ns.length,
                replaceRange: sel,
                replacement: inner,
                selectedRange: NSRange(location: sel.location, length: (inner as NSString).length)
            )
        }

        let wrapped = effectivePrefix + selected + effectiveSuffix
        return makeSafeEdit(
            textLength: ns.length,
            replaceRange: sel,
            replacement: wrapped,
            selectedRange: NSRange(location: sel.location + pLen, length: sel.length)
        )
    }

    public static func toggleHeading(in text: String, selection: NSRange, level: Int) -> MarkdownTextEdit? {
        let ns = text as NSString
        let sel = MarkdownSelectionResolver.clampedSelection(selection, maxLength: ns.length)
        let doc = LiveMarkdownParser.parse(text)
        guard let current = doc.line(containing: sel.location) else { return nil }

        let targetPrefix = level > 0 ? String(repeating: "#", count: min(6, level)) + " " : ""
        let replaceRange: NSRange
        let replacement: String

        if case .heading(let existingLevel, let markerRange) = current.kind {
            replaceRange = markerRange
            replacement = (existingLevel == level) ? "" : targetPrefix
        } else {
            guard !targetPrefix.isEmpty else { return nil }
            replaceRange = NSRange(location: current.lineRange.location, length: 0)
            replacement = targetPrefix
        }

        let nextSel = remapSelection(sel, afterReplacing: replaceRange, withLength: (replacement as NSString).length)
        return makeSafeEdit(textLength: ns.length, replaceRange: replaceRange, replacement: replacement, selectedRange: nextSel)
    }

    /// 支持单行与多行选区的列表缩进 / 反缩进，单次事务原子替换并精确重映射选区两端点
    public static func adjustListIndent(in text: String, selection: NSRange, outdent: Bool) -> MarkdownTextEdit? {
        let ns = text as NSString
        let sel = MarkdownSelectionResolver.clampedSelection(selection, maxLength: ns.length)
        let doc = LiveMarkdownParser.parse(text)
        let affected = affectedLines(in: doc, selection: sel)
        guard !affected.isEmpty else { return nil }

        let hasListLine = affected.contains { line in
            switch line.kind {
            case .bulletList, .orderedList, .taskList: return true
            default: return false
            }
        }
        guard hasListLine else { return nil }

        let blockStart = affected.first!.lineRange.location
        let blockEnd = NSMaxRange(affected.last!.lineRange)
        let blockRange = NSRange(location: blockStart, length: blockEnd - blockStart)
        let originalBlock = ns.substring(with: blockRange) as NSString

        var output = ""
        var cursor = blockStart
        var startDelta = 0
        var endDelta = 0
        let selStart = sel.location
        let selEnd = NSMaxRange(sel)
        var changedAny = false

        for line in affected {
            if line.lineRange.location > cursor {
                output += ns.substring(with: NSRange(location: cursor, length: line.lineRange.location - cursor))
            }
            let lineStr = ns.substring(with: line.lineRange)
            let isList: Bool = {
                switch line.kind {
                case .bulletList, .orderedList, .taskList: return true
                default: return false
                }
            }()

            if isList {
                if outdent {
                    var remove = 0
                    if line.lineRange.length > 0 && ns.character(at: line.lineRange.location) == 0x09 {
                        remove = 1
                    } else {
                        while remove < 2 && remove < line.lineRange.length
                            && ns.character(at: line.lineRange.location + remove) == 0x20 {
                            remove += 1
                        }
                    }
                    if remove > 0 {
                        changedAny = true
                        output += (lineStr as NSString).substring(from: remove)
                        if selStart > line.lineRange.location {
                            startDelta -= min(remove, selStart - line.lineRange.location)
                        }
                        if selEnd > line.lineRange.location {
                            endDelta -= min(remove, selEnd - line.lineRange.location)
                        }
                    } else {
                        output += lineStr
                    }
                } else {
                    changedAny = true
                    output += "  " + lineStr
                    if selStart >= line.lineRange.location { startDelta += 2 }
                    if selEnd >= line.lineRange.location { endDelta += 2 }
                }
            } else {
                output += lineStr
            }
            cursor = NSMaxRange(line.lineRange)
        }
        if blockEnd > cursor {
            output += ns.substring(with: NSRange(location: cursor, length: blockEnd - cursor))
        }

        guard changedAny, output != (originalBlock as String) else { return nil }
        let nextStart = max(0, selStart + startDelta)
        let nextEnd = max(nextStart, selEnd + endDelta)
        return makeSafeEdit(
            textLength: ns.length,
            replaceRange: blockRange,
            replacement: output,
            selectedRange: NSRange(location: nextStart, length: nextEnd - nextStart)
        )
    }

    public static func toggleTaskCheckbox(in text: String, checkboxRange: NSRange) -> MarkdownTextEdit? {
        let ns = text as NSString
        guard checkboxRange.length == 3, NSMaxRange(checkboxRange) <= ns.length else { return nil }
        let current = ns.substring(with: checkboxRange)
        let next: String
        if current == "[ ]" {
            next = "[x]"
        } else if current == "[x]" || current == "[X]" {
            next = "[ ]"
        } else {
            return nil
        }
        return makeSafeEdit(
            textLength: ns.length,
            replaceRange: checkboxRange,
            replacement: next,
            selectedRange: NSRange(location: min(NSMaxRange(checkboxRange) + 1, ns.length), length: 0)
        )
    }

    /// 行首 Markdown 触发符识别：仅在中文输入法环境于行首直通 `-`、`+`、`#`、`>`、`*`、`` ` ``、`[`、`]` 与紧随空格，
    /// 避免微信输入法等第三方输入法弹出符号选单，同时绝不拦截正文中的正常中文输入。
    public static func directPrefixInsertion(forASCIIChar char: String, lineBeforeCaret: String) -> String? {
        let trimmedLeft = lineBeforeCaret.drop(while: { $0 == " " || $0 == "\t" })
        let prefix = String(trimmedLeft)

        switch char {
        case "-":
            if prefix.isEmpty || prefix == "-" || prefix == "--" { return "-" }
        case "+":
            if prefix.isEmpty { return "+" }
        case "*":
            if prefix.isEmpty || prefix == "*" || prefix == "**" { return "*" }
        case "#":
            if prefix.count <= 5 && prefix.allSatisfy({ $0 == "#" }) { return "#" }
        case ">":
            if prefix.isEmpty { return ">" }
        case "`":
            if prefix.count <= 2 && prefix.allSatisfy({ $0 == "`" }) { return "`" }
        case "[":
            if prefix == "- " || prefix == "* " || prefix == "+ " { return "[" }
        case "]":
            if prefix == "- [ " || prefix == "- [x" || prefix == "- [X"
                || prefix == "* [ " || prefix == "* [x" || prefix == "* [X"
                || prefix == "+ [ " || prefix == "+ [x" || prefix == "+ [X" {
                return "]"
            }
        case " ":
            if prefix == "-" || prefix == "*" || prefix == "+" || prefix == ">" { return " " }
            if !prefix.isEmpty && prefix.count <= 6 && prefix.allSatisfy({ $0 == "#" }) { return " " }
            if prefix == "- [" || prefix == "* [" || prefix == "+ [" { return " " }
            if prefix == "- [ ]" || prefix == "- [x]" || prefix == "- [X]"
                || prefix == "* [ ]" || prefix == "* [x]" || prefix == "* [X]"
                || prefix == "+ [ ]" || prefix == "+ [x]" || prefix == "+ [X]" {
                return " "
            }
            if prefix.hasSuffix("."), prefix.count >= 2, prefix.count <= 7,
               prefix.dropLast().allSatisfy({ $0.isASCII && $0.isNumber }) {
                return " "
            }
        default:
            break
        }
        return nil
    }

    // MARK: - Helpers

    private static func makeSafeEdit(
        textLength: Int,
        replaceRange: NSRange,
        replacement: String,
        selectedRange: NSRange
    ) -> MarkdownTextEdit {
        let safeReplace = MarkdownSelectionResolver.clampedSelection(replaceRange, maxLength: textLength)
        let newLength = max(0, textLength - safeReplace.length + (replacement as NSString).length)
        let safeSel = MarkdownSelectionResolver.clampedSelection(selectedRange, maxLength: newLength)
        return MarkdownTextEdit(replaceRange: safeReplace, replacement: replacement, selectedRange: safeSel)
    }

    private static func remapSelection(_ sel: NSRange, afterReplacing range: NSRange, withLength repLen: Int) -> NSRange {
        func mapPoint(_ p: Int) -> Int {
            if p <= range.location { return p }
            if p >= NSMaxRange(range) { return p - range.length + repLen }
            return range.location + repLen
        }
        let s = mapPoint(sel.location)
        let e = max(s, mapPoint(NSMaxRange(sel)))
        return NSRange(location: s, length: e - s)
    }

    private static func affectedLines(in doc: MarkdownDocumentParseResult, selection: NSRange) -> [MarkdownLineInfo] {
        if selection.length == 0 {
            guard let line = doc.line(containing: selection.location), !line.isVirtualEOF else { return [] }
            return [line]
        }
        let selEnd = NSMaxRange(selection)
        return doc.lines.filter { line in
            guard !line.isVirtualEOF else { return false }
            if selection.location >= NSMaxRange(line.fullLineRange) { return false }
            if selEnd <= line.lineRange.location { return false }
            return true
        }
    }

    private static func leadingWhitespace(in ns: NSString, lineRange: NSRange) -> String {
        var end = lineRange.location
        let limit = NSMaxRange(lineRange)
        while end < limit {
            let ch = ns.character(at: end)
            if ch == 0x20 || ch == 0x09 { end += 1 } else { break }
        }
        return ns.substring(with: NSRange(location: lineRange.location, length: end - lineRange.location))
    }

    private static func firstNonSpaceChar(in ns: NSString, range: NSRange) -> String? {
        var pos = range.location
        let limit = NSMaxRange(range)
        while pos < limit {
            let ch = ns.character(at: pos)
            if ch != 0x20 && ch != 0x09, let scalar = UnicodeScalar(ch) {
                return String(scalar)
            }
            pos += 1
        }
        return nil
    }
}
