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

/// 纯函数 Markdown 写作交互辅助：智能回车续行、退格清前缀、快捷键包裹、标题切换、缩进与清单勾选
public enum LiveMarkdownEditorOps {
    public static func smartNewline(in text: String, at location: Int) -> MarkdownTextEdit? {
        let doc = LiveMarkdownParser.parse(text)
        guard let line = doc.lines.first(where: { location >= $0.lineRange.location && location <= NSMaxRange($0.lineRange) }) else {
            return nil
        }
        let ns = text as NSString
        let contentLen = max(0, NSMaxRange(line.lineRange) - line.contentStart)
        let contentText = ns.substring(with: NSRange(location: line.contentStart, length: contentLen))
            .trimmingCharacters(in: .whitespaces)

        switch line.kind {
        case .taskList(let indent, let markerRange, _, _):
            if contentText.isEmpty {
                return MarkdownTextEdit(replaceRange: markerRange, replacement: "", selectedRange: NSRange(location: markerRange.location, length: 0))
            }
            let insertion = "\n" + String(repeating: " ", count: indent) + "- [ ] "
            return MarkdownTextEdit(replaceRange: NSRange(location: location, length: 0), replacement: insertion, selectedRange: NSRange(location: location + (insertion as NSString).length, length: 0))

        case .bulletList(let indent, let markerRange, let bulletChar):
            if contentText.isEmpty {
                return MarkdownTextEdit(replaceRange: markerRange, replacement: "", selectedRange: NSRange(location: markerRange.location, length: 0))
            }
            let insertion = "\n" + String(repeating: " ", count: indent) + "\(bulletChar) "
            return MarkdownTextEdit(replaceRange: NSRange(location: location, length: 0), replacement: insertion, selectedRange: NSRange(location: location + (insertion as NSString).length, length: 0))

        case .orderedList(let indent, let number, let markerRange):
            if contentText.isEmpty {
                return MarkdownTextEdit(replaceRange: markerRange, replacement: "", selectedRange: NSRange(location: markerRange.location, length: 0))
            }
            let insertion = "\n" + String(repeating: " ", count: indent) + "\(number + 1). "
            return MarkdownTextEdit(replaceRange: NSRange(location: location, length: 0), replacement: insertion, selectedRange: NSRange(location: location + (insertion as NSString).length, length: 0))

        case .blockquote(let markerRange):
            if contentText.isEmpty {
                return MarkdownTextEdit(replaceRange: markerRange, replacement: "", selectedRange: NSRange(location: markerRange.location, length: 0))
            }
            let insertion = "\n> "
            return MarkdownTextEdit(replaceRange: NSRange(location: location, length: 0), replacement: insertion, selectedRange: NSRange(location: location + 3, length: 0))

        default:
            return nil
        }
    }

    /// 光标紧贴隐藏列表/任务/引用前缀之后按退格，一次性移除整段前缀
    public static func smartBackspace(in text: String, at location: Int) -> MarkdownTextEdit? {
        let doc = LiveMarkdownParser.parse(text)
        guard let line = doc.lines.first(where: { $0.contentStart == location }) else { return nil }
        switch line.kind {
        case .bulletList(_, let markerRange, _),
             .taskList(_, let markerRange, _, _),
             .blockquote(let markerRange),
             .orderedList(_, _, let markerRange):
            return MarkdownTextEdit(replaceRange: markerRange, replacement: "", selectedRange: NSRange(location: markerRange.location, length: 0))
        default:
            return nil
        }
    }

    public static func toggleWrap(in text: String, selection: NSRange, prefix: String, suffix: String) -> MarkdownTextEdit {
        let ns = text as NSString
        let pLen = (prefix as NSString).length
        let sLen = (suffix as NSString).length
        let selected = ns.substring(with: selection)

        if selection.location >= pLen && NSMaxRange(selection) + sLen <= ns.length {
            let before = ns.substring(with: NSRange(location: selection.location - pLen, length: pLen))
            let after = ns.substring(with: NSRange(location: NSMaxRange(selection), length: sLen))
            if before == prefix && after == suffix {
                let outer = NSRange(location: selection.location - pLen, length: selection.length + pLen + sLen)
                return MarkdownTextEdit(
                    replaceRange: outer,
                    replacement: selected,
                    selectedRange: NSRange(location: outer.location, length: selection.length)
                )
            }
        }

        let wrapped = prefix + selected + suffix
        let nextSel = NSRange(location: selection.location + pLen, length: selection.length)
        return MarkdownTextEdit(replaceRange: selection, replacement: wrapped, selectedRange: nextSel)
    }

    public static func toggleHeading(in text: String, selection: NSRange, level: Int) -> MarkdownTextEdit {
        let ns = text as NSString
        let lineRange = ns.lineRange(for: NSRange(location: min(selection.location, ns.length), length: 0))
        let doc = LiveMarkdownParser.parse(text)
        let current = doc.lines.first(where: { $0.lineRange.location == lineRange.location })

        let targetPrefix = level > 0 ? String(repeating: "#", count: min(6, level)) + " " : ""
        if case .heading(let existingLevel, let markerRange) = current?.kind {
            let nextPrefix = (existingLevel == level) ? "" : targetPrefix
            let delta = (nextPrefix as NSString).length - markerRange.length
            let nextLoc = max(lineRange.location, selection.location + delta)
            return MarkdownTextEdit(replaceRange: markerRange, replacement: nextPrefix, selectedRange: NSRange(location: nextLoc, length: selection.length))
        }

        let insertRange = NSRange(location: lineRange.location, length: 0)
        let delta = (targetPrefix as NSString).length
        return MarkdownTextEdit(replaceRange: insertRange, replacement: targetPrefix, selectedRange: NSRange(location: selection.location + delta, length: selection.length))
    }

    public static func adjustListIndent(in text: String, selection: NSRange, outdent: Bool) -> MarkdownTextEdit? {
        let doc = LiveMarkdownParser.parse(text)
        guard let line = doc.lines.first(where: { selection.location >= $0.lineRange.location && selection.location <= NSMaxRange($0.lineRange) }) else {
            return nil
        }
        switch line.kind {
        case .bulletList, .orderedList, .taskList:
            break
        default:
            return nil
        }

        let ns = text as NSString
        let start = line.lineRange.location
        if outdent {
            var remove = 0
            while remove < 2 && start + remove < NSMaxRange(line.lineRange) && ns.character(at: start + remove) == 0x20 {
                remove += 1
            }
            guard remove > 0 else { return nil }
            let nextLoc = max(start, selection.location - remove)
            return MarkdownTextEdit(replaceRange: NSRange(location: start, length: remove), replacement: "", selectedRange: NSRange(location: nextLoc, length: selection.length))
        } else {
            return MarkdownTextEdit(replaceRange: NSRange(location: start, length: 0), replacement: "  ", selectedRange: NSRange(location: selection.location + 2, length: selection.length))
        }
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
        return MarkdownTextEdit(replaceRange: checkboxRange, replacement: next, selectedRange: NSRange(location: NSMaxRange(checkboxRange) + 1, length: 0))
    }

    /// 行首 Markdown 触发符识别：用于在中文输入法下直通 `-`、`#`、`>`、`*`、`` ` ``、`[`、`]` 与紧随空格，
    /// 避免触发微信输入法等第三方输入法的符号候选栏，同时不影响正文中的正常中文输入。
    public static func directPrefixInsertion(forASCIIChar char: String, lineBeforeCaret: String) -> String? {
        let trimmedLeft = lineBeforeCaret.drop(while: { $0 == " " || $0 == "\t" })
        let prefix = String(trimmedLeft)

        switch char {
        case "-":
            if prefix.isEmpty || prefix == "-" || prefix == "--" { return "-" }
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
                || prefix == "* [ " || prefix == "* [x" || prefix == "* [X" {
                return "]"
            }
        case " ":
            if prefix == "-" || prefix == "*" || prefix == "+" || prefix == ">" { return " " }
            if !prefix.isEmpty && prefix.count <= 6 && prefix.allSatisfy({ $0 == "#" }) { return " " }
            if prefix == "- [" || prefix == "* [" || prefix == "+ [" { return " " }
            if prefix == "- [ ]" || prefix == "- [x]" || prefix == "- [X]"
                || prefix == "* [ ]" || prefix == "* [x]" || prefix == "* [X]" {
                return " "
            }
            if prefix.hasSuffix("."), prefix.count >= 2, prefix.count <= 6,
               prefix.dropLast().allSatisfy(\.isNumber) {
                return " "
            }
        default:
            break
        }
        return nil
    }
}
