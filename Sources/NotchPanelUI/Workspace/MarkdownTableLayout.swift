import AppKit
import CoreText
import NotchPanelCore
import SwiftUI

/// 保留原文和 UTF-16 选区，排版、绘制和点击共用同一组 Core Text 行。
struct MarkdownTableCellLayout {
    static func textColor(header: Bool) -> NSColor {
        header ? NSColor(NotchPalette.textPrimary) : LiveMarkdownStyler.bodyColor
    }

    struct Fragment {
        let line: CTLine
        let x: CGFloat
        let y: CGFloat
        let baseline: CGFloat
        let width: CGFloat
    }

    let source: NSRange
    let text: NSAttributedString
    let hidden: IndexSet
    let fragments: [Fragment]
    let height: CGFloat
    let frame: CGRect

    @MainActor
    init(source: NSRange, content: NSString, spans: [MarkdownInlineSpan], header: Bool,
         alignment: NSTextAlignment, x: CGFloat, width: CGFloat) {
        self.source = source
        let font = header ? NSFont.systemFont(ofSize: NotchType.readingSize, weight: .semibold)
                          : NotchType.readingFont
        let string = NSMutableAttributedString(string: content.substring(with: source), attributes: [
            .font: font, .foregroundColor: Self.textColor(header: header)
        ])
        var removed = IndexSet()
        func local(_ range: NSRange) -> NSRange {
            NSRange(location: range.location - source.location, length: range.length)
        }
        for span in spans where NSIntersectionRange(source, span.fullRange) == span.fullRange {
            let relative = MarkdownInlineSpan(kind: span.kind, fullRange: local(span.fullRange),
                                              contentRange: local(span.contentRange), hiddenRanges: span.hiddenRanges.map(local))
            LiveMarkdownStyler.applyInlineContentStyle(relative, baseFont: font, revealMarkers: false, to: string)
            for marker in relative.hiddenRanges {
                removed.insert(integersIn: marker.location..<NSMaxRange(marker))
            }
        }
        var cursor = source.location
        while cursor + 1 < NSMaxRange(source) {
            if content.character(at: cursor) == 0x5C {
                if content.character(at: cursor + 1) == 0x7C { removed.insert(cursor - source.location) }
                cursor += 2
            } else { cursor += 1 }
        }
        for range in removed.rangeView.reversed() { string.deleteCharacters(in: NSRange(range)) }
        hidden = removed
        text = string
        let padding = min(8, floor(width * 0.15))
        let available = max(1, width - 2 * padding)
        let flush = alignment == .right ? 1.0 : (alignment == .center ? 0.5 : 0.0)
        var y: CGFloat = 0
        var segments: [Fragment] = []
        if string.length > 0 {
            let typesetter = CTTypesetterCreateWithAttributedString(string)
            var start = 0
            while start < string.length {
                var count = CTTypesetterSuggestLineBreak(typesetter, start, available)
                if count == 0 {
                    let cluster = (string.string as NSString).rangeOfComposedCharacterSequence(at: start)
                    count = NSMaxRange(cluster) - start
                }
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
                var ascent: CGFloat = 0, descent: CGFloat = 0
                let extent = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
                let offset = CTLineGetPenOffsetForFlush(line, flush, available)
                segments.append(Fragment(line: line, x: x + padding + max(0, offset), y: y,
                                         baseline: y + ceil(ascent), width: extent))
                y += max(18, ceil(ascent + descent) + 3)
                start += count
            }
        }
        fragments = segments
        height = max(18, y)
        frame = CGRect(x: x, y: 0, width: width, height: height)
    }

    /// 删除的语法只存在于显示副本。点击位置映射回原文，并避开代理对和组合字符内部。
    func hit(x: CGFloat, y: CGFloat) -> (index: Int, link: String?) {
        guard let fragment = fragments.last(where: { $0.y <= y }) ?? fragments.first else {
            return (source.location, nil)
        }
        let dx = x - fragment.x
        let range = CTLineGetStringRange(fragment.line)
        var offset = CTLineGetStringIndexForPosition(fragment.line, CGPoint(x: dx, y: 0))
        if offset == kCFNotFound { offset = dx < 0 ? range.location : range.location + range.length }
        let ns = text.string as NSString
        if offset < ns.length { offset = ns.rangeOfComposedCharacterSequence(at: offset).location }
        var link: String?
        if dx >= 0, dx < fragment.width, y >= 0, y < height {
            let glyph = min(offset, range.location + range.length - 1)
            if glyph >= 0, glyph < text.length {
                link = text.attribute(.liveMarkdownLinkURL, at: glyph, effectiveRange: nil) as? String
            }
        }
        var original = offset
        for range in hidden.rangeView {
            if range.lowerBound > original || (offset == ns.length && range.lowerBound == original) { break }
            original += range.count
        }
        return (source.location + min(original, source.length), link)
    }
}

struct MarkdownTableRowLayout {
    let source: MarkdownTableRow
    let header: Bool
    let striped: Bool
    let last: Bool
    let cells: [MarkdownTableCellLayout]
    let height: CGFloat
    var divider: Bool { cells.isEmpty }
    func inset(for cell: MarkdownTableCellLayout, height: CGFloat) -> CGFloat {
        floor((height - cell.height) * 0.5)
    }
}

struct MarkdownTableLayout {
    private(set) var width: CGFloat = 0
    private(set) var rows: [Int: MarkdownTableRowLayout] = [:]
    private(set) var indices: [Int] = []
    private(set) var groups: [MarkdownTable] = []
    private var frozenHeader: Int?
    static func columnLimit(for width: CGFloat) -> Int {
        guard width.isFinite, width > 0 else { return 0 }
        return Int(min(CGFloat(MarkdownTableParser.maxColumns), floor(width / 26)))
    }
    private var blocks: [Int: (range: NSRange, text: String)] = [:]
    var hasTables: Bool { !blocks.isEmpty }

    @MainActor
    mutating func prepare(_ text: NSString, document: MarkdownDocumentParseResult, width: CGFloat,
                          editingHeader: Int? = nil) {
        let previous = self
        self = Self()
        self.width = width
        frozenHeader = editingHeader
        groups = MarkdownTableParser.parse(text, document: document)
        for table in groups {
            guard let first = table.rows.first?.lineIndex, let last = table.rows.last?.lineIndex else { continue }
            let range = NSUnionRange(document.lines[first].lineRange, document.lines[last].lineRange)
            let raw = text.substring(with: range)
            blocks[first] = (range, raw)
            guard table.alignments.count <= Self.columnLimit(for: width) else { continue }
            let needsReflow = previous.frozenHeader == first && editingHeader != first
            if !needsReflow, previous.width == width, let old = previous.blocks[first], old.range == range,
               old.text.utf16.elementsEqual(raw.utf16) {
                for index in first...last { rows[index] = previous.rows[index] }
            } else {
                let keepWidths = previous.width == width && editingHeader == first
                let widths = keepWidths ? previous.rows[first]?.cells.map { $0.frame.width } : nil
                layout(table, in: text, document: document, frozenWidths: widths)
            }
            indices.append(contentsOf: first...last)
        }
    }

    @MainActor
    private func columnWidths(_ table: MarkdownTable, in text: NSString) -> [CGFloat] {
        // 按实际中文/英文内容量分栏。短字段保留基础宽度，长说明获得更多空间。
        var weights = [CGFloat](repeating: 24, count: table.alignments.count)
        for row in table.rows where row.lineIndex != table.rows[1].lineIndex {
            for (i, range) in row.cells.enumerated() {
                let measured = (text.substring(with: range) as NSString).size(withAttributes: [.font: NotchType.readingFont]).width
                weights[i] = max(weights[i], min(620, measured))
            }
        }
        weights = weights.map { sqrt($0) }
        let total = weights.reduce(0, +)
        let minimum = min(64, floor(width / CGFloat(weights.count) * 0.58))
        var widths = weights.map { max(minimum, width * $0 / total) }
        let adjustable = widths.reduce(0, +) - minimum * CGFloat(widths.count)
        if adjustable > 0 {
            let factor = (width - minimum * CGFloat(widths.count)) / adjustable
            widths = widths.map { minimum + ($0 - minimum) * factor }
        }
        return widths
    }

    @MainActor
    private mutating func layout(_ table: MarkdownTable, in text: NSString, document: MarkdownDocumentParseResult,
                                 frozenWidths: [CGFloat]?) {
        let widths = frozenWidths.flatMap { $0.count == table.alignments.count ? $0 : nil } ?? columnWidths(table, in: text)
        for (index, row) in table.rows.enumerated() {
            var cells: [MarkdownTableCellLayout] = []
            let header = index == 0
            var x: CGFloat = 0
            if index != 1 {
                for (i, range) in row.cells.enumerated() {
                    let end = i == widths.count - 1 ? width : (x + widths[i]).rounded()
                    let cell = MarkdownTableCellLayout(source: range, content: text,
                        spans: document.lines[row.lineIndex].inlineSpans, header: header,
                        alignment: table.alignments[i], x: x, width: end - x)
                    cells.append(cell)
                    x = end
                }
            }
            let height = cells.map(\.height).max().map { $0 + (header ? 12 : 14) } ?? 1
            rows[row.lineIndex] = MarkdownTableRowLayout(source: row, header: header,
                                                         striped: index % 2 == 1, last: index == table.rows.count - 1,
                                                         cells: cells, height: height)
        }
    }
}
