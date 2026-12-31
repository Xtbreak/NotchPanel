import AppKit
import SwiftUI
import NotchPanelCore

/// 纯原生 Typora 风格实时样式引擎：
/// - 段落样式统一覆盖 `fullLineRange`（含行尾换行符），杜绝空语法行缩进与光标高度跳变
/// - 区分全文刷新与选区增量刷新，并根据当前合法插入点独立计算 `typingAttributes`
@MainActor
enum LiveMarkdownStyler {
    private static let bodyFont = NotchType.readingFont
    private static let emptyLineFont = NSFont.systemFont(ofSize: 5.5, weight: .regular)
    private static let codeFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    private static let orderedMarkerFont = NSFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .medium)

    // 笔记直接显示在较暗的面板上，正文对比度与待办卡片对齐，标题保留原色。
    nonisolated static let bodyColor = NSColor(NotchPalette.rgb(0xEBECEE))
    private static let textSecondary = NSColor(NotchPalette.textSecondary)
    private static let textMuted = NSColor(NotchPalette.textTertiary)
    private static let syntaxReveal = NSColor(NotchPalette.textTertiary)
    private static let headingColor = NSColor(NotchPalette.textPrimary)
    private static let headingSourceAccent = NSColor(NotchPalette.accent)
    private static let codeColor = NSColor(NotchPalette.success)
    private static let linkColor = NSColor(NotchPalette.accent)
    private static let listMarkerColor = NSColor(NotchPalette.accent)

    static var defaultTypingAttributes: [NSAttributedString.Key: Any] {
        [
            .font: bodyFont,
            .foregroundColor: bodyColor,
            .paragraphStyle: makeParagraphStyle(lineSpacing: NotchType.readingSpacing),
        ]
    }

    static func apply(
        document: MarkdownDocumentParseResult,
        to textView: NSTextView,
        layoutManager: LiveMarkdownLayoutManager,
        selection: NSRange,
        isSourceMode: Bool,
        summaryPrefixLength: Int = 0,
        affectedLineIndices: Set<Int>? = nil
    ) {
        guard let storage = textView.textStorage else { return }
        if affectedLineIndices == nil {
            layoutManager.parsedDocument = document
            layoutManager.prepareTables(storage.string as NSString, sourceMode: isSourceMode)
        }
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
            targetLines = subset.sorted().compactMap { document.lines.indices.contains($0) ? document.lines[$0] : nil }.filter { !$0.isVirtualEOF }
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
            } else if line.fullLineRange.location < summaryPrefixLength && !isActiveLine {
                let style = NSMutableParagraphStyle()
                style.maximumLineHeight = 0.5
                storage.setAttributes([.paragraphStyle: style, .foregroundColor: NSColor.clear,
                                       .liveMarkdownHidden: true], range: line.fullLineRange)
            } else if !layoutManager.styleTableRow(line, storage: storage) {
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
            case .heading(let level, _):
                var attributes = defaultTypingAttributes
                attributes[.font] = headingFont(level: level)
                attributes[.foregroundColor] = headingSourceAccent
                return attributes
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
                .foregroundColor: bodyColor,
                .paragraphStyle: makeParagraphStyle(lineSpacing: NotchType.readingSpacing, spacingAfter: 2, headIndent: leftMargin, firstLineHeadIndent: leftMargin),
            ]
        case .taskList(let indent, _, _, _):
            let leftMargin = CGFloat(min(4, indent / 2)) * 14 + 24
            return [
                .font: bodyFont,
                .foregroundColor: bodyColor,
                .paragraphStyle: makeParagraphStyle(lineSpacing: NotchType.readingSpacing, spacingAfter: 2, headIndent: leftMargin, firstLineHeadIndent: leftMargin),
            ]
        case .orderedList(let indent, let number, _):
            return [
                .font: bodyFont,
                .foregroundColor: bodyColor,
                .paragraphStyle: orderedListParagraphStyle(indent: indent, number: number),
            ]
        case .blockquote:
            return [
                .font: bodyFont,
                .foregroundColor: textSecondary,
                .paragraphStyle: makeParagraphStyle(lineSpacing: NotchType.readingSpacing, spacingBefore: 2, spacingAfter: 2, headIndent: 16, firstLineHeadIndent: 16),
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
            storage.addAttributes([
                .font: headingFont(level: level),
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
            let p = makeParagraphStyle(lineSpacing: NotchType.readingSpacing, spacingAfter: 2, headIndent: leftMargin, firstLineHeadIndent: leftMargin)
            storage.addAttribute(.paragraphStyle, value: p, range: fullRange)
            hideRange(markerRange, isStructuralPrefix: true, in: storage)

        case .taskList(let indent, let markerRange, _, let checked):
            let level = min(4, indent / 2)
            let leftMargin = CGFloat(level) * 14 + 24
            let p = makeParagraphStyle(lineSpacing: NotchType.readingSpacing, spacingAfter: 2, headIndent: leftMargin, firstLineHeadIndent: leftMargin)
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
            let p = makeParagraphStyle(lineSpacing: NotchType.readingSpacing, spacingBefore: 2, spacingAfter: 2, headIndent: 16, firstLineHeadIndent: 16)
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

    static func applyInlineContentStyle(
        _ span: MarkdownInlineSpan,
        baseFont: NSFont,
        revealMarkers: Bool,
        to storage: NSMutableAttributedString
    ) {
        let contentRange = safeRange(span.contentRange, limit: storage.length)
        guard contentRange.length > 0 else { return }

        switch span.kind {
        case .bold, .boldItalic:
            let emphasis = baseFont == bodyFont
                ? NSFont.systemFont(ofSize: baseFont.pointSize, weight: .semibold)
                : NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask)
            let font = span.kind == .boldItalic ? NSFontManager.shared.convert(emphasis, toHaveTrait: .italicFontMask) : emphasis
            storage.addAttribute(.font, value: font, range: contentRange)
        case .italic:
            // 支持在粗体内部叠加斜体，保留现有粗体 trait
            let existing = (storage.attribute(.font, at: contentRange.location, effectiveRange: nil) as? NSFont) ?? baseFont
            let font = NSFontManager.shared.convert(existing, toHaveTrait: .italicFontMask)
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

    private static func hideRange(_ range: NSRange, isStructuralPrefix: Bool, in storage: NSMutableAttributedString) {
        let safe = safeRange(range, limit: storage.length)
        guard safe.length > 0 else { return }
        var attrs: [NSAttributedString.Key: Any] = [.liveMarkdownHidden: true, .foregroundColor: NSColor.clear]
        if isStructuralPrefix { attrs[.liveMarkdownPrefixHidden] = true }
        storage.addAttributes(attrs, range: safe)
    }

    private static func headingFont(level: Int) -> NSFont {
        let size: CGFloat = level == 1 ? 16 : (level == 2 ? 14 : (level == 3 ? 13 : bodyFont.pointSize))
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
            lineSpacing: NotchType.readingSpacing,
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
