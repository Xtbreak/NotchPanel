import AppKit
import CoreText
import NotchPanelCore
import SwiftUI

struct MarkdownCellPosition {
    static let toolbarHeight: CGFloat = 24
    let header: Int
    let line: Int
    let column: Int
    var contentHeight: CGFloat = 0
}

extension LiveMarkdownLayoutManager {
    var tableWidth: CGFloat {
        guard let container = textContainers.first else { return 0 }
        return floor(max(0, container.containerSize.width - 2 * container.lineFragmentPadding))
    }

    @MainActor
    func prepareTables(_ text: NSString, sourceMode: Bool) {
        if sourceMode {
            tables = MarkdownTableLayout()
        } else {
            tables.prepare(text, document: parsedDocument, width: tableWidth, editingHeader: editingCell?.header)
        }
    }

    /// 活动行与非空选区交还给原生编辑器。未选中的行独立占位，原始换行符仍参与排版。
    func styleTableRow(_ line: MarkdownLineInfo, storage: NSTextStorage) -> Bool {
        guard let row = tables.rows[line.lineIndex] else { return false }
        let paragraph = NSMutableParagraphStyle()
        if lineContainsSelection(line) {
            paragraph.lineSpacing = 3
            paragraph.paragraphSpacingBefore = 6
            paragraph.paragraphSpacing = 6
            storage.addAttribute(.paragraphStyle, value: paragraph, range: line.fullLineRange)
            storage.addAttribute(.foregroundColor, value: NSColor(NotchPalette.textTertiary), range: line.lineRange)
            let color = MarkdownTableCellLayout.textColor(header: row.header)
            for cell in row.source.cells where cell.length > 0 {
                storage.addAttribute(.foregroundColor, value: color, range: cell)
            }
        } else {
            let toolHeight = editingCell?.header == line.lineIndex ? MarkdownCellPosition.toolbarHeight : 0
            let editorHeight = editingCell?.line == line.lineIndex ? (editingCell?.contentHeight ?? 0) : 0
            let height = toolHeight + max(row.height, editorHeight)
            paragraph.minimumLineHeight = height
            paragraph.maximumLineHeight = height
            storage.addAttribute(.paragraphStyle, value: paragraph, range: line.fullLineRange)
            storage.addAttributes([.liveMarkdownHidden: true, .foregroundColor: NSColor.clear], range: line.lineRange)
        }
        return true
    }

    func tableRect(at index: Int, origin: CGPoint) -> CGRect? {
        guard !isSourceMode, tables.rows[index] != nil, parsedDocument.lines.indices.contains(index),
              let container = textContainers.first, let storage = textStorage else { return nil }
        let line = parsedDocument.lines[index]
        let loc = line.lineRange.location
        guard !lineContainsSelection(line), loc < storage.length,
              storage.attribute(.liveMarkdownHidden, at: loc, effectiveRange: nil) != nil else { return nil }
        let glyph = glyphIndexForCharacter(at: loc)
        guard glyph < numberOfGlyphs else { return nil }
        let fragment = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let inset = editingCell?.header == index ? MarkdownCellPosition.toolbarHeight : 0
        return CGRect(x: origin.x + container.lineFragmentPadding, y: origin.y + fragment.minY + inset,
                      width: tables.width, height: fragment.height - inset)
    }

    func tableHit(at point: CGPoint, origin: CGPoint) -> (index: Int, link: String?)? {
        guard !isSourceMode, !tables.indices.isEmpty, let container = textContainers.first else { return nil }
        let local = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = glyphIndex(for: local, in: container, fractionOfDistanceThroughGlyph: nil)
        guard glyph < numberOfGlyphs,
              let line = parsedDocument.line(containing: characterIndexForGlyph(at: glyph)) else { return nil }
        // 零宽字形在行尾命中时 TextKit 有时会给出相邻行，最终以行框为准。
        for index in (line.lineIndex - 1)...(line.lineIndex + 1) {
            guard let row = tables.rows[index], let rect = tableRect(at: index, origin: origin),
                  rect.contains(point) else { continue }
            let x = point.x - rect.minX
            guard let cell = row.cells.first(where: { x < $0.frame.maxX }) else { return nil }
            return cell.hit(x: x, y: point.y - rect.minY - row.inset(for: cell, height: rect.height))
        }
        return nil
    }

    func drawTables(in range: NSRange, origin: CGPoint) {
        guard !tables.indices.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        for index in tables.indices {
            let line = parsedDocument.lines[index]
            guard NSMaxRange(line.fullLineRange) > range.location else { continue }
            if line.lineRange.location >= NSMaxRange(range) { break }
            guard let row = tables.rows[index], let rect = tableRect(at: index, origin: origin) else { continue }
            row.draw(in: rect, context: context, active: editingCell?.line == index ? editingCell?.column : nil)
        }
    }
}

private extension MarkdownTableRowLayout {
    func draw(in rect: CGRect, context: CGContext, active: Int?) {
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: rect)
        let border = NSColor(NotchPalette.borderStrong).cgColor
        if divider {
            context.setFillColor(border)
            context.fill(rect)
            return
        }
        // 相邻行共用边线，只在表头上沿和最后一行下沿做圆角。
        var outline = rect.insetBy(dx: 0.5, dy: 0)
        if !header { outline.origin.y -= 9; outline.size.height += 9 }
        if !last { outline.size.height += 9 }
        let path = CGPath(roundedRect: outline.insetBy(dx: 0, dy: 0.5), cornerWidth: 7, cornerHeight: 7, transform: nil)
        let fill = header ? NotchPalette.surface3 : (striped ? NotchPalette.surface2 : NotchPalette.surface1)
        context.setFillColor(NSColor(fill).cgColor)
        context.setStrokeColor(border)
        context.setLineWidth(1)
        context.addPath(path)
        context.drawPath(using: .fillStroke)
        context.setFillColor(border)
        if !last && !header {
            context.fill(CGRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1))
        }
        for (column, cell) in cells.enumerated() {
            let x = rect.minX + cell.frame.minX
            if cell.frame.minX > 0 {
                context.fill(CGRect(x: x, y: rect.minY, width: 1, height: rect.height))
            }
            if active == column {
                // 输入光标闪烁或单元格为空时，也能辨认正在编辑的格子。
                let area = CGRect(x: x, y: rect.minY, width: cell.frame.width, height: rect.height).insetBy(dx: 1, dy: 1)
                context.saveGState()
                context.addPath(path)
                context.clip()
                context.setFillColor(NSColor(NotchPalette.accent).withAlphaComponent(0.065).cgColor)
                context.fill(area)
                context.setFillColor(NSColor(NotchPalette.accent).withAlphaComponent(0.65).cgColor)
                context.fill(CGRect(x: area.minX, y: area.maxY - 1, width: area.width, height: 1))
                context.restoreGState()
                continue
            }
            context.saveGState()
            context.clip(to: CGRect(x: x, y: rect.minY, width: cell.frame.width, height: rect.height))
            context.translateBy(x: rect.minX, y: rect.minY + inset(for: cell, height: rect.height))
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            for fragment in cell.fragments {
                context.textPosition = CGPoint(x: fragment.x, y: -fragment.baseline)
                CTLineDraw(fragment.line, context)
            }
            context.restoreGState()
        }
    }
}
