import AppKit
import NotchPanelCore

extension NSAttributedString.Key {
    static let liveMarkdownHidden = NSAttributedString.Key("notchpanel.liveMarkdownHidden")
    static let liveMarkdownPrefixHidden = NSAttributedString.Key("notchpanel.liveMarkdownPrefixHidden")
    static let liveMarkdownInlineCode = NSAttributedString.Key("notchpanel.liveMarkdownInlineCode")
    static let liveMarkdownLinkURL = NSAttributedString.Key("notchpanel.liveMarkdownLinkURL")
}

struct MarkdownCodeBlockGroup {
    let blockID: Int
    let startLineIndex: Int
    let endLineIndex: Int
    let language: String
    let charRange: NSRange
}

/// 纯原生 TextKit 1 布局管理器：
/// 1. 使用 `.controlCharacter + .zeroAdvancement` 替代 `.null` 折叠隐藏语法标记，彻底杜绝空语法行跨段落错位
/// 2. 预计算代码块、装饰行与任务行索引，减少每次重绘与鼠标移动的全文档遍历开销
final class LiveMarkdownLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    var parsedDocument = MarkdownDocumentParseResult(lines: []) {
        didSet { rebuildSnapshot() }
    }
    var tables = MarkdownTableLayout()
    var editingCell: MarkdownCellPosition?
    var isSourceMode = false
    var activeSelection = NSRange(location: 0, length: 0)

    private(set) var codeBlocks: [MarkdownCodeBlockGroup] = []
    private(set) var decoratedLineIndices: [Int] = []
    private(set) var taskLineIndices: [Int] = []

    override init() {
        super.init()
        delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func rebuildSnapshot() {
        var blockMap: [Int: (start: Int, end: Int, lang: String)] = [:]
        var blockOrder: [Int] = []
        var decorated: [Int] = []
        var tasks: [Int] = []

        for line in parsedDocument.lines {
            switch line.kind {
            case .codeFenceOpen(let id, let lang):
                blockMap[id] = (line.lineIndex, line.lineIndex, lang)
                blockOrder.append(id)
            case .codeBody(let id), .codeFenceClose(let id):
                if var existing = blockMap[id] {
                    existing.end = line.lineIndex
                    blockMap[id] = existing
                }
            case .bulletList, .blockquote, .horizontalRule:
                decorated.append(line.lineIndex)
            case .taskList:
                decorated.append(line.lineIndex)
                tasks.append(line.lineIndex)
            default:
                break
            }
        }

        codeBlocks = blockOrder.compactMap { id in
            guard let info = blockMap[id],
                  info.start < parsedDocument.lines.count,
                  info.end < parsedDocument.lines.count else { return nil }
            let startLine = parsedDocument.lines[info.start]
            let endLine = parsedDocument.lines[info.end]
            let loc = startLine.lineRange.location
            let end = max(loc, NSMaxRange(endLine.fullLineRange))
            return MarkdownCodeBlockGroup(
                blockID: id,
                startLineIndex: info.start,
                endLineIndex: info.end,
                language: info.lang,
                charRange: NSRange(location: loc, length: max(1, end - loc))
            )
        }
        decoratedLineIndices = decorated
        taskLineIndices = tasks
    }

    // MARK: - 零宽控制字形折叠隐藏语法标记

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes charIndexes: UnsafePointer<Int>,
        font aFont: NSFont,
        forGlyphRange glyphRange: NSRange
    ) -> Int {
        guard !isSourceMode, let storage = textStorage, storage.length > 0 else { return 0 }
        let count = glyphRange.length
        guard count > 0 else { return 0 }

        var mutableGlyphs: [CGGlyph]?
        var mutableProps: [NSLayoutManager.GlyphProperty]?

        for i in 0..<count {
            let charIndex = charIndexes[i]
            if isHiddenCharacter(at: charIndex, in: storage) {
                if mutableGlyphs == nil {
                    mutableGlyphs = Array(UnsafeBufferPointer(start: glyphs, count: count))
                    mutableProps = Array(UnsafeBufferPointer(start: props, count: count))
                }
                mutableGlyphs![i] = 0
                mutableProps![i] = .controlCharacter
            }
        }

        guard let finalGlyphs = mutableGlyphs, let finalProps = mutableProps else { return 0 }
        finalGlyphs.withUnsafeBufferPointer { gBuf in
            finalProps.withUnsafeBufferPointer { pBuf in
                layoutManager.setGlyphs(
                    gBuf.baseAddress!,
                    properties: pBuf.baseAddress!,
                    characterIndexes: charIndexes,
                    font: aFont,
                    forGlyphRange: glyphRange
                )
            }
        }
        return count
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldUse action: NSLayoutManager.ControlCharacterAction,
        forControlCharacterAt charIndex: Int
    ) -> NSLayoutManager.ControlCharacterAction {
        guard !isSourceMode, let storage = textStorage, charIndex < storage.length else { return action }
        if isHiddenCharacter(at: charIndex, in: storage) {
            return .zeroAdvancement
        }
        return action
    }

    /// 仅禁止在隐藏语法字符本身以及被隐藏的结构性前缀（如 `- [ ] `、`- `、`> `）末尾空格之后触发软换行，不影响正文正常折行
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldBreakLineByWordBeforeCharacterAt charIndex: Int
    ) -> Bool {
        guard !isSourceMode, let storage = textStorage, storage.length > 0 else { return true }
        if isHiddenCharacter(at: charIndex, in: storage) {
            return false
        }
        if charIndex > 0, charIndex <= storage.length,
           (storage.attribute(.liveMarkdownPrefixHidden, at: charIndex - 1, effectiveRange: nil) as? Bool) == true {
            return false
        }
        return true
    }

    func isHiddenCharacter(at charIndex: Int, in storage: NSTextStorage) -> Bool {
        guard charIndex >= 0, charIndex < storage.length else { return false }
        let ch = (storage.string as NSString).character(at: charIndex)
        if ch == 0x0A || ch == 0x0D { return false }
        return (storage.attribute(.liveMarkdownHidden, at: charIndex, effectiveRange: nil) as? Bool) == true
    }

    // MARK: - 块级与行内装饰绘制（先画卡片与胶囊，再画系统选区高亮，最后画边距装饰）

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        guard let storage = textStorage,
              let container = textContainers.first,
              storage.length > 0 else {
            super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
            return
        }

        let visibleCharRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let containerWidth = container.containerSize.width

        if !isSourceMode {
            MarkdownDecorationRenderer.drawCodeBlocks(
                layoutManager: self,
                in: visibleCharRange,
                container: container,
                width: containerWidth,
                origin: origin
            )
            MarkdownDecorationRenderer.drawInlineCodePills(
                layoutManager: self,
                in: visibleCharRange,
                storage: storage,
                container: container,
                origin: origin
            )
        }

        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)

        if !isSourceMode {
            drawTables(in: visibleCharRange, origin: origin)
            MarkdownDecorationRenderer.drawLineDecorations(
                layoutManager: self,
                in: visibleCharRange,
                container: container,
                width: containerWidth,
                origin: origin
            )
        }
    }

    func lineContainsSelection(_ line: MarkdownLineInfo) -> Bool {
        MarkdownSelectionResolver.lineContains(line, selection: activeSelection)
    }
}
