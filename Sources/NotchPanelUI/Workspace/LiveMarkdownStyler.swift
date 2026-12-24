import AppKit
import NotchPanelCore

/// 纯原生 Typora 风格实时样式引擎：
/// - 段落样式统一覆盖 `fullLineRange`（含行尾换行符），杜绝空语法行缩进与光标高度跳变
/// - 区分全文刷新与选区增量刷新，并根据当前合法插入点独立计算 `typingAttributes`
@MainActor
enum LiveMarkdownStyler {
    private static let bodyFont = NSFont.systemFont(ofSize: 12.5, weight: .regular)
    private static let emptyLineFont = NSFont.systemFont(ofSize: 5.5, weight: .regular)
    private static let codeFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
    private static let orderedMarkerFont = NSFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .medium)

    private static let textPrimary = NSColor(calibratedRed: 0.929, green: 0.933, blue: 0.941, alpha: 1.0)
    private static let textSecondary = NSColor(calibratedRed: 0.627, green: 0.639, blue: 0.663, alpha: 1.0)
    private static let textMuted = NSColor(calibratedRed: 0.540, green: 0.560, blue: 0.600, alpha: 1.0)
    private static let syntaxReveal = NSColor.white.withAlphaComponent(0.36)
    private static let headingColor = NSColor(calibratedRed: 0.955, green: 0.960, blue: 0.970, alpha: 1.0)
    private static let headingSourceAccent = NSColor(calibratedRed: 0.302, green: 0.639, blue: 1.0, alpha: 1.0)
    private static let codeColor = NSColor(calibratedRed: 0.204, green: 0.780, blue: 0.482, alpha: 0.96)
    private static let linkColor = NSColor(calibratedRed: 0.302, green: 0.639, blue: 1.0, alpha: 1.0)
    private static let listMarkerColor = NSColor(calibratedRed: 0.302, green: 0.639, blue: 1.0, alpha: 0.92)

    static var defaultTypingAttributes: [NSAttributedString.Key: Any] {
        [
            .font: bodyFont,
            .foregroundColor: textPrimary,
            .paragraphStyle: makeParagraphStyle(lineSpacing: 5),
        ]
    }

    static func apply(
        document: MarkdownDocumentParseResult,
        to textView: NSTextView,
        layoutManager: LiveMarkdownLayoutManager,
        selection: NSRange,
        isSourceMode: Bool,
        affectedLineIndices: Set<Int>? = nil
    ) {
        guard let storage = textView.textStorage else { return }
        layoutManager.parsedDocument = document
        layoutManager.isSourceMode = isSourceMode
        layoutManager.activeSelection = selection

        guard storage.length > 0 else {
            textView.typingAttributes = typingAttributes(for: document, selection: selection, isSourceMode: isSourceMode)
            textView.needsDisplay = true
            return
        }

        let baseAttrs = defaultTypingAttributes
        let targetLines: [MarkdownLineInfo]
        let isIncremental: Bool
        if let subset = affectedLineIndices, !subset.isEmpty {
            targetLines = document.lines.filter { !$0.isVirtualEOF && subset.contains($0.lineIndex) }
            isIncremental = !targetLines.isEmpty
        } else {
            targetLines = document.lines.filter { !$0.isVirtualEOF }
            isIncremental = false
        }

        var invalidatedRanges: [NSRange] = []

        storage.beginEditing()
        if !isIncremental {
            let fullRange = NSRange(location: 0, length: storage.length)
            storage.setAttributes(baseAttrs, range: fullRange)
            invalidatedRanges.append(fullRange)
        } else {
            for line in targetLines {
                let range = safeRange(line.fullLineRange, limit: storage.length)
                guard range.length > 0 else { continue }
                storage.setAttributes(baseAttrs, range: range)
                invalidatedRanges.append(range)
            }
        }

        for line in targetLines {
            guard NSMaxRange(line.lineRange) <= storage.length else { continue }
            let isActiveLine = MarkdownSelectionResolver.lineContains(line, selection: selection)
            if isSourceMode {
                applySourceLine(line, to: storage)
            } else {
                applyLiveLine(line, isActiveLine: isActiveLine, selection: selection, to: storage)
            }
        }
        storage.endEditing()

        for range in invalidatedRanges where range.length > 0 {
            layoutManager.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
            layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        }

        textView.typingAttributes = typingAttributes(for: document, selection: selection, isSourceMode: isSourceMode)
        textView.needsDisplay = true
    }

    /// 针对当前光标所在逻辑行独立计算输入属性，剔除任何隐藏/链接/删除线等临时装饰属性，避免输入首字跳动
    static func typingAttributes(
        for document: MarkdownDocumentParseResult,
        selection: NSRange,
        isSourceMode: Bool
    ) -> [NSAttributedString.Key: Any] {
        guard let line = document.line(containing: selection.location) else {
            return defaultTypingAttributes
        }
        if isSourceMode {
            switch line.kind {
            case .codeFenceOpen, .codeFenceClose, .codeBody:
                return [
                    .font: codeFont,
                    .foregroundColor: codeColor,
                    .paragraphStyle: makeParagraphStyle(lineSpacing: 4, headIndent: 10, firstLineHeadIndent: 10),
                ]
            default:
                return defaultTypingAttributes
            }
        }

        switch line.kind {
        case .heading(let level, _):
            let style = headingParagraphStyle(level: level, lineIndex: line.lineIndex)
            return [
                .font: headingFont(level: level),
                .foregroundColor: headingColor,
                .paragraphStyle: style,
            ]
        case .bulletList(let indent, _, _):
            let leftMargin = CGFloat(min(4, indent / 2)) * 14 + 20
            return [
                .font: bodyFont,
                .foregroundColor: textPrimary,
                .paragraphStyle: makeParagraphStyle(lineSpacing: 5, spacingAfter: 2, headIndent: leftMargin, firstLineHeadIndent: leftMargin),
            ]
        case .taskList(let indent, _, _, _):
            let leftMargin = CGFloat(min(4, indent / 2)) * 14 + 24
            return [
                .font: bodyFont,
                .foregroundColor: textPrimary,
                .paragraphStyle: makeParagraphStyle(lineSpacing: 5, spacingAfter: 2, headIndent: leftMargin, firstLineHeadIndent: leftMargin),
            ]
        case .orderedList(let indent, let number, _):
            return [
                .font: bodyFont,
                .foregroundColor: textPrimary,
                .paragraphStyle: orderedListParagraphStyle(indent: indent, number: number),
            ]
        case .blockquote:
            return [
                .font: bodyFont,
                .foregroundColor: textSecondary,
                .paragraphStyle: makeParagraphStyle(lineSpacing: 5, spacingBefore: 2, spacingAfter: 2, headIndent: 16, firstLineHeadIndent: 16),
            ]
        case .codeBody, .codeFenceOpen, .codeFenceClose:
            return [
                .font: codeFont,
                .foregroundColor: codeColor,
                .paragraphStyle: makeParagraphStyle(lineSpacing: 4, headIndent: 10, firstLineHeadIndent: 10),
            ]
        case .paragraph, .horizontalRule:
            return defaultTypingAttributes
        }
    }

    private static func applySourceLine(_ line: MarkdownLineInfo, to storage: NSTextStorage) {
        let range = safeRange(line.lineRange, limit: storage.length)
        let fullRange = safeRange(line.fullLineRange, limit: storage.length)

        switch line.kind {
        case .heading(let level, let markerRange):
            let size: CGFloat = level == 1 ? 16 : (level == 2 ? 14.5 : 13.5)
            storage.addAttributes([
                .font: NSFont.systemFont(ofSize: size, weight: .semibold),
                .foregroundColor: headingSourceAccent,
            ], range: fullRange)
            storage.addAttribute(.foregroundColor, value: syntaxReveal, range: safeRange(markerRange, limit: storage.length))

        case .bulletList(_, let markerRange, _),
             .orderedList(_, _, let markerRange),
             .taskList(_, let markerRange, _, _):
            storage.addAttribute(.foregroundColor, value: listMarkerColor, range: safeRange(markerRange, limit: storage.length))

        case .blockquote(let markerRange):
            storage.addAttribute(.foregroundColor, value: textSecondary, range: range)
            storage.addAttribute(.foregroundColor, value: listMarkerColor, range: safeRange(markerRange, limit: storage.length))

        case .horizontalRule:
            storage.addAttribute(.foregroundColor, value: textMuted, range: range)

        case .codeFenceOpen, .codeFenceClose:
            storage.addAttributes([
                .font: codeFont,
                .foregroundColor: textMuted,
                .paragraphStyle: makeParagraphStyle(lineSpacing: 4, headIndent: 10, firstLineHeadIndent: 10),
            ], range: fullRange)

        case .codeBody:
            storage.addAttributes([
                .font: codeFont,
                .foregroundColor: codeColor,
                .paragraphStyle: makeParagraphStyle(lineSpacing: 4, headIndent: 10, firstLineHeadIndent: 10),
            ], range: fullRange)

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
        let range = safeRange(line.lineRange, limit: storage.length)
        let fullRange = safeRange(line.fullLineRange, limit: storage.length)
        var lineBaseFont = bodyFont

        switch line.kind {
        case .heading(let level, let markerRange):
            let hFont = headingFont(level: level)
            lineBaseFont = hFont
            let p = headingParagraphStyle(level: level, lineIndex: line.lineIndex)
            storage.addAttributes([
                .font: hFont,
                .foregroundColor: headingColor,
                .paragraphStyle: p,
            ], range: fullRange)
            if isActiveLine {
                storage.addAttribute(.foregroundColor, value: syntaxReveal, range: safeRange(markerRange, limit: storage.length))
            } else {
                hideRange(markerRange, isStructuralPrefix: true, in: storage)
            }

        case .bulletList(let indent, let markerRange, _):
            let level = min(4, indent / 2)
            let leftMargin = CGFloat(level) * 14 + 20
            let p = makeParagraphStyle(lineSpacing: 5, spacingAfter: 2, headIndent: leftMargin, firstLineHeadIndent: leftMargin)
            storage.addAttribute(.paragraphStyle, value: p, range: fullRange)
            hideRange(markerRange, isStructuralPrefix: true, in: storage)

        case .taskList(let indent, let markerRange, _, let checked):
            let level = min(4, indent / 2)
            let leftMargin = CGFloat(level) * 14 + 24
            let p = makeParagraphStyle(lineSpacing: 5, spacingAfter: 2, headIndent: leftMargin, firstLineHeadIndent: leftMargin)
            storage.addAttribute(.paragraphStyle, value: p, range: fullRange)
            hideRange(markerRange, isStructuralPrefix: true, in: storage)
            if checked {
                let contentRange = safeRange(
                    NSRange(location: line.contentStart, length: max(0, NSMaxRange(range) - line.contentStart)),
                    limit: storage.length
                )
                if contentRange.length > 0 {
                    storage.addAttributes([
                        .foregroundColor: textMuted,
                        .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                        .strikethroughColor: textMuted,
                    ], range: contentRange)
                }
            }

        case .orderedList(let indent, let number, let markerRange):
            let p = orderedListParagraphStyle(indent: indent, number: number)
            storage.addAttribute(.paragraphStyle, value: p, range: fullRange)
            storage.addAttributes([
                .font: orderedMarkerFont,
                .foregroundColor: listMarkerColor,
            ], range: safeRange(markerRange, limit: storage.length))

        case .blockquote(let markerRange):
            let p = makeParagraphStyle(lineSpacing: 5, spacingBefore: 2, spacingAfter: 2, headIndent: 16, firstLineHeadIndent: 16)
            storage.addAttributes([
                .foregroundColor: textSecondary,
                .paragraphStyle: p,
            ], range: fullRange)
            hideRange(markerRange, isStructuralPrefix: true, in: storage)

        case .horizontalRule:
            let p = makeParagraphStyle(lineSpacing: 2, spacingBefore: 4, spacingAfter: 4)
            storage.addAttribute(.paragraphStyle, value: p, range: fullRange)
            if isActiveLine {
                storage.addAttribute(.foregroundColor, value: syntaxReveal, range: range)
            } else {
                hideRange(range, isStructuralPrefix: false, in: storage)
            }

        case .codeFenceOpen, .codeFenceClose:
            let isOpen = if case .codeFenceOpen = line.kind { true } else { false }
            let p = makeParagraphStyle(
                lineSpacing: 2,
                spacingBefore: isOpen ? 5 : 0,
                spacingAfter: isOpen ? 0 : 5,
                headIndent: 10,
                firstLineHeadIndent: 10
            )
            storage.addAttributes([.font: codeFont, .paragraphStyle: p], range: fullRange)
            if isActiveLine {
                storage.addAttribute(.foregroundColor, value: syntaxReveal, range: range)
            } else {
                hideRange(range, isStructuralPrefix: false, in: storage)
            }

        case .codeBody:
            let p = makeParagraphStyle(lineSpacing: 4, headIndent: 10, firstLineHeadIndent: 10)
            storage.addAttributes([
                .font: codeFont,
                .foregroundColor: codeColor,
                .paragraphStyle: p,
            ], range: fullRange)

        case .paragraph:
            // 非编辑态纯空段压缩为约 0.55 行呼吸间距，消除段间过大空白
            if line.lineRange.length == 0 && !isActiveLine && fullRange.length > 0 {
                storage.addAttributes([
                    .font: emptyLineFont,
                    .paragraphStyle: makeParagraphStyle(lineSpacing: 1, spacingAfter: 2),
                ], range: fullRange)
            }
        }

        for span in line.inlineSpans {
            let reveal = MarkdownSelectionResolver.spanContains(span.fullRange, selection: selection)
            applyInlineContentStyle(span, baseFont: lineBaseFont, revealMarkers: reveal, to: storage)
        }
    }

    private static func applyInlineContentStyle(
        _ span: MarkdownInlineSpan,
        baseFont: NSFont,
        revealMarkers: Bool,
        to storage: NSTextStorage
    ) {
        let contentRange = safeRange(span.contentRange, limit: storage.length)
        guard contentRange.length > 0 else { return }

        switch span.kind {
        case .bold:
            let font = NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask)
            storage.addAttribute(.font, value: font, range: contentRange)
        case .italic:
            // 支持在粗体内部叠加斜体，保留现有粗体 trait
            let existing = (storage.attribute(.font, at: contentRange.location, effectiveRange: nil) as? NSFont) ?? baseFont
            let font = NSFontManager.shared.convert(existing, toHaveTrait: .italicFontMask)
            storage.addAttribute(.font, value: font, range: contentRange)
        case .boldItalic:
            let bold = NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask)
            let font = NSFontManager.shared.convert(bold, toHaveTrait: .italicFontMask)
            storage.addAttribute(.font, value: font, range: contentRange)
        case .strikethrough:
            storage.addAttributes([
                .foregroundColor: textMuted,
                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                .strikethroughColor: textMuted,
            ], range: contentRange)
        case .inlineCode:
            let scaledSize = max(12.0, round(baseFont.pointSize * 0.90 * 10) / 10)
            storage.addAttributes([
                .font: NSFont.monospacedSystemFont(ofSize: scaledSize, weight: .regular),
                .foregroundColor: codeColor,
                .liveMarkdownInlineCode: true,
            ], range: contentRange)
        case .link(let url):
            storage.addAttributes([
                .foregroundColor: linkColor,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .underlineColor: linkColor.withAlphaComponent(0.50),
                .liveMarkdownLinkURL: url,
            ], range: contentRange)
        }

        for hidden in span.hiddenRanges {
            let safeHidden = safeRange(hidden, limit: storage.length)
            guard safeHidden.length > 0 else { continue }
            if revealMarkers {
                storage.addAttribute(.foregroundColor, value: syntaxReveal, range: safeHidden)
            } else {
                hideRange(safeHidden, isStructuralPrefix: false, in: storage)
            }
        }
    }

    private static func hideRange(_ range: NSRange, isStructuralPrefix: Bool, in storage: NSTextStorage) {
        let safe = safeRange(range, limit: storage.length)
        guard safe.length > 0 else { return }
        var attrs: [NSAttributedString.Key: Any] = [
            .liveMarkdownHidden: true,
            .foregroundColor: NSColor.clear,
        ]
        if isStructuralPrefix {
            attrs[.liveMarkdownPrefixHidden] = true
        }
        storage.addAttributes(attrs, range: safe)
    }

    private static func headingFont(level: Int) -> NSFont {
        let size: CGFloat = level == 1 ? 17.5 : (level == 2 ? 15.0 : (level == 3 ? 13.5 : 12.5))
        return NSFont.systemFont(ofSize: size, weight: .semibold)
    }

    private static func headingParagraphStyle(level: Int, lineIndex: Int) -> NSMutableParagraphStyle {
        let spacingBefore: CGFloat = lineIndex == 0 ? 0 : (level == 1 ? 8 : (level == 2 ? 6 : 4))
        return makeParagraphStyle(lineSpacing: 4, spacingBefore: spacingBefore, spacingAfter: level == 1 ? 2 : 1.5)
    }

    private static func orderedListParagraphStyle(indent: Int, number: Int) -> NSMutableParagraphStyle {
        let level = min(4, indent / 2)
        let leftMargin = CGFloat(level) * 14 + 4
        let markerWidth = ceil(("\(number). " as NSString).size(withAttributes: [.font: orderedMarkerFont]).width)
        return makeParagraphStyle(
            lineSpacing: 5,
            spacingAfter: 2,
            headIndent: leftMargin + max(18, markerWidth + 2),
            firstLineHeadIndent: leftMargin
        )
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

    private static func safeRange(_ range: NSRange, limit: Int) -> NSRange {
        MarkdownSelectionResolver.clampedSelection(range, maxLength: limit)
    }
}
