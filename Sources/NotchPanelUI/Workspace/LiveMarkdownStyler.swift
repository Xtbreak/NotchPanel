import AppKit
import NotchPanelCore

/// 纯原生 Typora 风格实时样式引擎：
/// - 实时渲染态根据光标所在行与行内区间动态隐藏/显露 Markdown 标记符号，保持字号稳定不跳动
/// - 源码态完整展示全部字符并附带克制的暗色语法高亮
@MainActor
enum LiveMarkdownStyler {
    private static let bodyFont = NSFont.systemFont(ofSize: 13.2, weight: .regular)
    private static let codeFont = NSFont.monospacedSystemFont(ofSize: 12.2, weight: .regular)
    private static let inlineCodeFont = NSFont.monospacedSystemFont(ofSize: 12.0, weight: .regular)

    private static let textPrimary = NSColor(calibratedRed: 0.94, green: 0.95, blue: 0.97, alpha: 1.0)
    private static let textSecondary = NSColor(calibratedRed: 0.65, green: 0.68, blue: 0.73, alpha: 1.0)
    private static let textMuted = NSColor(calibratedRed: 0.45, green: 0.48, blue: 0.54, alpha: 1.0)
    private static let syntaxReveal = NSColor.white.withAlphaComponent(0.36)
    private static let headingColor = NSColor(calibratedRed: 0.96, green: 0.97, blue: 0.99, alpha: 1.0)
    private static let headingSourceAccent = NSColor(calibratedRed: 0.45, green: 0.80, blue: 0.96, alpha: 1.0)
    private static let codeColor = NSColor(calibratedRed: 0.46, green: 0.85, blue: 0.72, alpha: 0.96)
    private static let linkColor = NSColor(calibratedRed: 0.34, green: 0.70, blue: 1.0, alpha: 1.0)
    private static let listMarkerColor = NSColor(calibratedRed: 0.36, green: 0.74, blue: 0.92, alpha: 0.92)

    static var defaultTypingAttributes: [NSAttributedString.Key: Any] {
        let p = makeParagraphStyle(lineSpacing: 5)
        return [
            .font: bodyFont,
            .foregroundColor: textPrimary,
            .paragraphStyle: p,
        ]
    }

    static func apply(
        document: MarkdownDocumentParseResult,
        to textView: NSTextView,
        layoutManager: LiveMarkdownLayoutManager,
        selection: NSRange,
        isSourceMode: Bool
    ) {
        guard let storage = textView.textStorage else { return }
        layoutManager.parsedDocument = document
        layoutManager.isSourceMode = isSourceMode
        layoutManager.activeSelection = selection

        let baseAttrs = defaultTypingAttributes
        textView.typingAttributes = baseAttrs
        guard storage.length > 0 else { return }

        let fullRange = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.setAttributes(baseAttrs, range: fullRange)

        for line in document.lines {
            guard NSMaxRange(line.lineRange) <= storage.length else { continue }
            let isActiveLine = lineContainsSelection(line, selection: selection)

            if isSourceMode {
                applySourceLine(line, to: storage)
            } else {
                applyLiveLine(line, isActiveLine: isActiveLine, selection: selection, to: storage)
            }
        }

        storage.endEditing()

        // 触发 TextKit 刷新隐藏/显露字形与背景装饰
        layoutManager.invalidateGlyphs(forCharacterRange: fullRange, changeInLength: 0, actualCharacterRange: nil)
        layoutManager.invalidateLayout(forCharacterRange: fullRange, actualCharacterRange: nil)
        textView.needsDisplay = true
    }

    private static func applySourceLine(_ line: MarkdownLineInfo, to storage: NSTextStorage) {
        let range = line.lineRange
        switch line.kind {
        case .heading(let level, let markerRange):
            let size: CGFloat = level == 1 ? 16 : (level == 2 ? 14.5 : 13.5)
            storage.addAttributes([
                .font: NSFont.systemFont(ofSize: size, weight: .semibold),
                .foregroundColor: headingSourceAccent,
            ], range: range)
            storage.addAttribute(.foregroundColor, value: syntaxReveal, range: markerRange)

        case .bulletList(_, let markerRange, _),
             .orderedList(_, _, let markerRange),
             .taskList(_, let markerRange, _, _):
            storage.addAttribute(.foregroundColor, value: listMarkerColor, range: markerRange)

        case .blockquote(let markerRange):
            storage.addAttribute(.foregroundColor, value: textSecondary, range: range)
            storage.addAttribute(.foregroundColor, value: listMarkerColor, range: markerRange)

        case .horizontalRule:
            storage.addAttribute(.foregroundColor, value: textMuted, range: range)

        case .codeFenceOpen, .codeFenceClose:
            storage.addAttributes([
                .font: codeFont,
                .foregroundColor: textMuted,
                .paragraphStyle: makeParagraphStyle(lineSpacing: 4, headIndent: 10, firstLineHeadIndent: 10),
            ], range: range)

        case .codeBody:
            storage.addAttributes([
                .font: codeFont,
                .foregroundColor: codeColor,
                .paragraphStyle: makeParagraphStyle(lineSpacing: 4, headIndent: 10, firstLineHeadIndent: 10),
            ], range: range)

        case .paragraph:
            break
        }

        for span in line.inlineSpans {
            applyInlineContentStyle(span, baseFont: bodyFont, revealMarkers: true, to: storage)
        }
    }

    private static func applyLiveLine(
        _ line: MarkdownLineInfo,
        isActiveLine: Bool,
        selection: NSRange,
        to storage: NSTextStorage
    ) {
        let range = line.lineRange
        var lineBaseFont = bodyFont

        switch line.kind {
        case .heading(let level, let markerRange):
            let size: CGFloat = level == 1 ? 18.5 : (level == 2 ? 15.8 : (level == 3 ? 14.0 : 13.2))
            let weight: NSFont.Weight = level <= 2 ? .bold : .semibold
            let hFont = NSFont.systemFont(ofSize: size, weight: weight)
            lineBaseFont = hFont
            let spacingBefore: CGFloat = line.lineIndex == 0 ? 0 : (level == 1 ? 10 : (level == 2 ? 8 : 5))
            let p = makeParagraphStyle(lineSpacing: 4, spacingBefore: spacingBefore, spacingAfter: level == 1 ? 3 : 2)
            storage.addAttributes([
                .font: hFont,
                .foregroundColor: headingColor,
                .paragraphStyle: p,
            ], range: range)
            if isActiveLine {
                storage.addAttribute(.foregroundColor, value: syntaxReveal, range: markerRange)
            } else {
                hideRange(markerRange, in: storage)
            }

        case .bulletList(let indent, let markerRange, _):
            let level = min(4, indent / 2)
            let leftMargin = CGFloat(level) * 14 + 20
            let p = makeParagraphStyle(lineSpacing: 5, spacingAfter: 2, headIndent: leftMargin, firstLineHeadIndent: leftMargin)
            storage.addAttribute(.paragraphStyle, value: p, range: range)
            hideRange(markerRange, in: storage)

        case .taskList(let indent, let markerRange, _, let checked):
            let level = min(4, indent / 2)
            let leftMargin = CGFloat(level) * 14 + 24
            let p = makeParagraphStyle(lineSpacing: 5, spacingAfter: 2, headIndent: leftMargin, firstLineHeadIndent: leftMargin)
            storage.addAttribute(.paragraphStyle, value: p, range: range)
            hideRange(markerRange, in: storage)
            if checked {
                let contentRange = NSRange(location: line.contentStart, length: max(0, NSMaxRange(range) - line.contentStart))
                if contentRange.length > 0 {
                    storage.addAttributes([
                        .foregroundColor: textMuted,
                        .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                        .strikethroughColor: textMuted,
                    ], range: contentRange)
                }
            }

        case .orderedList(let indent, _, let markerRange):
            let level = min(4, indent / 2)
            let leftMargin = CGFloat(level) * 14 + 4
            let p = makeParagraphStyle(lineSpacing: 5, spacingAfter: 2, headIndent: leftMargin + 18, firstLineHeadIndent: leftMargin)
            storage.addAttribute(.paragraphStyle, value: p, range: range)
            storage.addAttributes([
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium),
                .foregroundColor: listMarkerColor,
            ], range: markerRange)

        case .blockquote(let markerRange):
            let p = makeParagraphStyle(lineSpacing: 5, spacingBefore: 2, spacingAfter: 2, headIndent: 16, firstLineHeadIndent: 16)
            storage.addAttributes([
                .foregroundColor: textSecondary,
                .paragraphStyle: p,
            ], range: range)
            hideRange(markerRange, in: storage)

        case .horizontalRule:
            let p = makeParagraphStyle(lineSpacing: 2, spacingBefore: 4, spacingAfter: 4)
            storage.addAttribute(.paragraphStyle, value: p, range: range)
            if isActiveLine {
                storage.addAttribute(.foregroundColor, value: syntaxReveal, range: range)
            } else {
                hideRange(range, in: storage)
            }

        case .codeFenceOpen:
            let p = makeParagraphStyle(lineSpacing: 2, spacingBefore: 5, headIndent: 10, firstLineHeadIndent: 10)
            storage.addAttributes([
                .font: codeFont,
                .paragraphStyle: p,
            ], range: range)
            if isActiveLine {
                storage.addAttribute(.foregroundColor, value: syntaxReveal, range: range)
            } else {
                hideRange(range, in: storage)
            }

        case .codeFenceClose:
            let p = makeParagraphStyle(lineSpacing: 2, spacingAfter: 5, headIndent: 10, firstLineHeadIndent: 10)
            storage.addAttributes([
                .font: codeFont,
                .paragraphStyle: p,
            ], range: range)
            if isActiveLine {
                storage.addAttribute(.foregroundColor, value: syntaxReveal, range: range)
            } else {
                hideRange(range, in: storage)
            }

        case .codeBody:
            let p = makeParagraphStyle(lineSpacing: 4, headIndent: 10, firstLineHeadIndent: 10)
            storage.addAttributes([
                .font: codeFont,
                .foregroundColor: codeColor,
                .paragraphStyle: p,
            ], range: range)

        case .paragraph:
            break
        }

        for span in line.inlineSpans {
            let reveal = spanContainsSelection(span.fullRange, selection: selection)
            applyInlineContentStyle(span, baseFont: lineBaseFont, revealMarkers: reveal, to: storage)
        }
    }

    private static func applyInlineContentStyle(
        _ span: MarkdownInlineSpan,
        baseFont: NSFont,
        revealMarkers: Bool,
        to storage: NSTextStorage
    ) {
        switch span.kind {
        case .bold:
            let font = NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask)
            storage.addAttribute(.font, value: font, range: span.contentRange)
        case .italic:
            let font = NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)
            storage.addAttribute(.font, value: font, range: span.contentRange)
        case .boldItalic:
            let bold = NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask)
            let font = NSFontManager.shared.convert(bold, toHaveTrait: .italicFontMask)
            storage.addAttribute(.font, value: font, range: span.contentRange)
        case .strikethrough:
            storage.addAttributes([
                .foregroundColor: textMuted,
                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                .strikethroughColor: textMuted,
            ], range: span.contentRange)
        case .inlineCode:
            storage.addAttributes([
                .font: inlineCodeFont,
                .foregroundColor: codeColor,
                .liveMarkdownInlineCode: true,
            ], range: span.contentRange)
        case .link(let url):
            storage.addAttributes([
                .foregroundColor: linkColor,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .underlineColor: linkColor.withAlphaComponent(0.50),
                .liveMarkdownLinkURL: url,
            ], range: span.contentRange)
        }

        for hidden in span.hiddenRanges {
            if revealMarkers {
                storage.addAttribute(.foregroundColor, value: syntaxReveal, range: hidden)
            } else {
                hideRange(hidden, in: storage)
            }
        }
    }

    private static func hideRange(_ range: NSRange, in storage: NSTextStorage) {
        guard range.length > 0, NSMaxRange(range) <= storage.length else { return }
        storage.addAttributes([
            .liveMarkdownHidden: true,
            .foregroundColor: NSColor.clear,
        ], range: range)
    }

    private static func makeParagraphStyle(
        lineSpacing: CGFloat,
        spacingBefore: CGFloat = 0,
        spacingAfter: CGFloat = 3,
        headIndent: CGFloat = 0,
        firstLineHeadIndent: CGFloat = 0
    ) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.paragraphSpacingBefore = spacingBefore
        style.paragraphSpacing = spacingAfter
        style.headIndent = headIndent
        style.firstLineHeadIndent = firstLineHeadIndent
        return style
    }

    private static func lineContainsSelection(_ line: MarkdownLineInfo, selection: NSRange) -> Bool {
        if selection.length == 0 {
            return selection.location >= line.lineRange.location && selection.location <= NSMaxRange(line.lineRange)
        }
        return NSIntersectionRange(selection, line.lineRange).length > 0
    }

    private static func spanContainsSelection(_ range: NSRange, selection: NSRange) -> Bool {
        if selection.length == 0 {
            return selection.location >= range.location && selection.location <= NSMaxRange(range)
        }
        return NSIntersectionRange(selection, range).length > 0
    }
}
