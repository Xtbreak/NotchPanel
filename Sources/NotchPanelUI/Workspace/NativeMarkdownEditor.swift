import AppKit
import SwiftUI

/// 纯原生 Markdown 块级解析结果，不依赖任何内嵌网页引擎
public enum MarkdownBlock: Identifiable, Equatable, Sendable {
    case heading(level: Int, text: String, index: Int)
    case paragraph(text: String, index: Int)
    case bulletItem(text: String, index: Int)
    case numberedItem(number: String, text: String, index: Int)
    case quote(text: String, index: Int)
    case codeBlock(language: String, code: String, index: Int)

    public var id: Int {
        switch self {
        case .heading(_, _, let i),
             .paragraph(_, let i),
             .bulletItem(_, let i),
             .numberedItem(_, _, let i),
             .quote(_, let i),
             .codeBlock(_, _, let i):
            return i
        }
    }
}

public enum NativeMarkdownParser {
    public static func parse(_ markdown: String) -> [MarkdownBlock] {
        let lines = markdown.components(separatedBy: .newlines)
        var blocks: [MarkdownBlock] = []
        var index = 0
        var idx = 0

        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                idx += 1
                while idx < lines.count && !lines[idx].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[idx])
                    idx += 1
                }
                blocks.append(.codeBlock(language: lang, code: codeLines.joined(separator: "\n"), index: index))
                index += 1
                idx += 1
                continue
            }

            if trimmed.isEmpty {
                idx += 1
                continue
            }

            if trimmed.hasPrefix("### ") {
                blocks.append(.heading(level: 3, text: String(trimmed.dropFirst(4)), index: index))
                index += 1
            } else if trimmed.hasPrefix("## ") {
                blocks.append(.heading(level: 2, text: String(trimmed.dropFirst(3)), index: index))
                index += 1
            } else if trimmed.hasPrefix("# ") {
                blocks.append(.heading(level: 1, text: String(trimmed.dropFirst(2)), index: index))
                index += 1
            } else if trimmed.hasPrefix("> ") {
                blocks.append(.quote(text: String(trimmed.dropFirst(2)), index: index))
                index += 1
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                blocks.append(.bulletItem(text: String(trimmed.dropFirst(2)), index: index))
                index += 1
            } else if let dotRange = trimmed.range(of: ". "),
                      trimmed[..<dotRange.lowerBound].allSatisfy(\.isNumber),
                      !trimmed[..<dotRange.lowerBound].isEmpty {
                let num = String(trimmed[..<dotRange.lowerBound])
                let body = String(trimmed[dotRange.upperBound...])
                blocks.append(.numberedItem(number: num, text: body, index: index))
                index += 1
            } else {
                blocks.append(.paragraph(text: line, index: index))
                index += 1
            }
            idx += 1
        }
        return blocks
    }
}

/// 纯原生 Markdown 预览视图（使用 SwiftUI AttributedString，无任何 WebView）
public struct NativeMarkdownPreviewView: View {
    public let markdown: String

    public init(markdown: String) {
        self.markdown = markdown
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                let blocks = NativeMarkdownParser.parse(markdown)
                if blocks.isEmpty {
                    Text("空白笔记")
                        .font(.system(size: 12.5))
                        .foregroundStyle(NotchTheme.textTertiary)
                } else {
                    ForEach(blocks) { block in
                        renderBlock(block)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
    }

    @ViewBuilder
    private func renderBlock(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text, _):
            inlineText(text)
                .font(.system(size: level == 1 ? 16 : (level == 2 ? 14.5 : 13.5), weight: .bold))
                .foregroundStyle(NotchTheme.textPrimary)
                .padding(.top, level == 1 ? 4 : 2)
        case .paragraph(let text, _):
            inlineText(text)
                .font(.system(size: 12.5))
                .foregroundStyle(NotchTheme.textPrimary)
                .lineSpacing(3)
        case .bulletItem(let text, _):
            HStack(alignment: .top, spacing: 7) {
                Text("•")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(NotchTheme.quotaNormal)
                inlineText(text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(NotchTheme.textPrimary)
            }
        case .numberedItem(let number, let text, _):
            HStack(alignment: .top, spacing: 6) {
                Text("\(number).")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(NotchTheme.contextNormal)
                inlineText(text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(NotchTheme.textPrimary)
            }
        case .quote(let text, _):
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(NotchTheme.quotaNormal.opacity(0.6))
                    .frame(width: 3)
                inlineText(text)
                    .font(.system(size: 12))
                    .foregroundStyle(NotchTheme.textSecondary)
            }
            .padding(.vertical, 2)
        case .codeBlock(let lang, let code, _):
            VStack(alignment: .leading, spacing: 4) {
                if !lang.isEmpty {
                    Text(lang)
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(NotchTheme.textTertiary)
                }
                Text(code)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(NotchTheme.contextNormal.opacity(0.95))
                    .textSelection(.enabled)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.36), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func inlineText(_ raw: String) -> Text {
        if let attr = try? AttributedString(markdown: raw, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(attr)
        }
        return Text(raw)
    }
}

/// 纯原生 AppKit NSTextView 编辑器（带轻量深色 Markdown 语法着色）
public struct NativeMarkdownTextView: NSViewRepresentable {
    @Binding public var text: String

    public init(text: Binding<String>) {
        self._text = text
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.scrollerStyle = .overlay
        scrollView.appearance = NSAppearance(named: .darkAqua)

        let textView = NSTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.drawsBackground = false
        textView.textColor = NSColor.white.withAlphaComponent(0.92)
        textView.insertionPointColor = NSColor.systemCyan
        textView.font = NSFont.systemFont(ofSize: 13)
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        textView.string = text
        applyLightweightHighlighting(to: textView)
        scrollView.documentView = textView
        return scrollView
    }

    public func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? NSTextView else { return }
        if textView.string != text {
            let selected = textView.selectedRange()
            textView.string = text
            applyLightweightHighlighting(to: textView)
            if selected.location <= (textView.string as NSString).length {
                textView.setSelectedRange(selected)
            }
        }
    }

    fileprivate func applyLightweightHighlighting(to textView: NSTextView) {
        guard let storage = textView.textStorage else { return }
        let fullRange = NSRange(location: 0, length: storage.length)
        let baseFont = NSFont.systemFont(ofSize: 13)
        let baseColor = NSColor.white.withAlphaComponent(0.90)

        storage.beginEditing()
        storage.setAttributes([.font: baseFont, .foregroundColor: baseColor], range: fullRange)

        let source = storage.string as NSString
        source.enumerateSubstrings(in: fullRange, options: .byLines) { line, lineRange, _, _ in
            guard let line else { return }
            if line.hasPrefix("#") {
                storage.addAttributes([
                    .font: NSFont.boldSystemFont(ofSize: 14),
                    .foregroundColor: NSColor(calibratedRed: 0.45, green: 0.85, blue: 1.0, alpha: 1.0),
                ], range: lineRange)
            } else if line.hasPrefix(">") {
                storage.addAttribute(.foregroundColor, value: NSColor.white.withAlphaComponent(0.58), range: lineRange)
            } else if line.hasPrefix("```") {
                storage.addAttributes([
                    .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                    .foregroundColor: NSColor(calibratedRed: 0.30, green: 0.86, blue: 0.68, alpha: 1.0),
                ], range: lineRange)
            }
        }
        storage.endEditing()
    }

    public final class Coordinator: NSObject, NSTextViewDelegate {
        private var parent: NativeMarkdownTextView

        init(_ parent: NativeMarkdownTextView) {
            self.parent = parent
        }

        public func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            parent.applyLightweightHighlighting(to: textView)
        }
    }
}
