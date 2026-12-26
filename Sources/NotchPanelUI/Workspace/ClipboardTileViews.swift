import AppKit
import ImageIO
import NotchPanelCore
import SwiftUI

/// 卡片与大图共用 ImageIO 的按需缩小解码。复制、粘贴始终使用原始文件。
private struct ClipboardImagePreview: View {
    let url: URL?
    let full: Bool
    @ViewState private var image: CGImage?
    @ViewState private var loading = true

    var body: some View {
        GeometryReader { geo in
            ZStack {
                NotchPalette.inset
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: full ? .fit : .fill)
                } else if loading {
                    Image(systemName: "photo")
                        .foregroundStyle(NotchPalette.textTertiary)
                } else {
                    Label("图片不可用", systemImage: "exclamationmark.triangle")
                        .font(NotchType.callout)
                        .foregroundStyle(NotchPalette.textSecondary)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .task(id: url) {
            loading = true
            image = nil
            let result = await Self.decode(url, limit: full ? 1600 : 480)
            guard !Task.isCancelled else { return }
            image = result
            loading = false
        }
    }

    private nonisolated static func decode(_ url: URL?, limit: Int) async -> CGImage? {
        guard let url, !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

struct ClipboardGridTile: View {
    let item: ClipboardItem
    let imageURL: URL?
    let isKeyboardFocused: Bool
    let autoPaste: Bool
    let onSelect: () -> Void
    let onPreview: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovering = false

    private var sourceName: String {
        if let name = item.sourceAppName, !name.isEmpty { return name }
        return item.kind == .image ? "图片" : "文本"
    }

    private var pinTitle: String { item.isPinned ? "取消置顶" : "置顶" }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.m, style: .continuous)
        VStack(spacing: 0) {
            if item.kind == .image {
                ClipboardImagePreview(url: imageURL, full: false)
            } else {
                Text(verbatim: Self.readablePreviewText(item.textContent ?? ""))
                    .font(NotchType.calloutRegular)
                    .lineSpacing(2.5)
                    .foregroundStyle(NotchPalette.textPrimary)
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 11)
                    .padding(.top, 10)
                    .padding(.bottom, 5)
            }
            Color.clear.frame(height: 30)
        }
        .frame(height: 116)
        .background {
            shape.fill(NotchPalette.cardFill)
            shape.fill(NotchPalette.hoverOverlay)
                .opacity(isHovering ? 1 : 0)
                .animation(reduceMotion ? nil : NotchMotion.fast, value: isHovering)
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                isKeyboardFocused ? NotchPalette.accent :
                    NotchPalette.borderColor(for: contrast, strong: isHovering || item.isPinned),
                lineWidth: isKeyboardFocused ? 1.5 : 0.75
            )
            .animation(reduceMotion ? nil : NotchMotion.fast, value: isHovering)
            .allowsHitTesting(false)
        }
        .contentShape(shape)
        .onTapGesture(perform: onSelect)
        .overlay(alignment: .bottom) {
            footer
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: NotchRadius.m, bottomTrailingRadius: NotchRadius.m))
                .padding(1)
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("预览", systemImage: "eye", action: onPreview)
            Button(pinTitle, systemImage: item.isPinned ? "pin.slash" : "pin", action: onTogglePin)
            Divider()
            Button("删除记录", systemImage: "trash", role: .destructive, action: onDelete)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(sourceName)，\(item.isPinned ? "已置顶，" : "")\(String((item.textContent ?? item.previewTitle).prefix(100)))"))
        .accessibilityValue(Text(NotchFormatters.shortRelativeDate(item.createdAt)))
        .accessibilityHint(autoPaste ? "粘贴到原应用" : "复制到剪贴板")
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isKeyboardFocused ? .isSelected : [])
        .accessibilityAction(.default, onSelect)
        .accessibilityAction(named: "预览", onPreview)
        .accessibilityAction(named: Text(pinTitle), onTogglePin)
        .accessibilityAction(named: "删除记录", onDelete)
    }

    private static func readablePreviewText(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "空文本" }
        var out = ""
        var previous: Character?
        // 只为卡片可见部分设置软换行，全文预览与粘贴保持原文。
        for character in text.prefix(240) {
            if let p = previous, p == "/" || p == "." || (p.isLowercase && character.isUppercase) {
                out.append("\u{200B}")
            }
            out.append(character)
            previous = character
        }
        return out
    }

    private var footer: some View {
        HStack(spacing: 5) {
            if isHovering {
                tileButton("eye", title: "预览（空格）", action: onPreview)
                tileButton(item.isPinned ? "pin.slash" : "pin", title: pinTitle,
                           tint: item.isPinned ? NotchPalette.warning : nil, action: onTogglePin)
                Spacer(minLength: 0)
                tileButton("trash", title: "删除记录", tint: NotchPalette.danger, action: onDelete)
            } else {
                NotchMedallion(
                    symbol: item.isPinned ? "pin.fill" : (item.kind == .image ? "photo" : "text.alignleft"),
                    tint: item.isPinned ? NotchPalette.warning : NotchPalette.textSecondary,
                    size: 20
                )
                Text(sourceName)
                    .font(NotchType.captionMedium)
                    .foregroundStyle(NotchPalette.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(NotchFormatters.timeOnly(item.createdAt))
                    .font(NotchType.caption)
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.textTertiary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, isHovering ? 5 : 8)
        .frame(height: 29)
        .background(NotchPalette.surface1.opacity(isHovering ? 1 : 0.85))
        .overlay(alignment: .top) {
            Rectangle().fill(NotchPalette.separatorColor(for: contrast)).frame(height: 0.5)
        }
        .animation(reduceMotion ? nil : NotchMotion.fast) { footer in
            footer.opacity(isHovering ? 1 : 0.95)
        }
    }

    private func tileButton(_ symbol: String, title: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        NotchIconButton(systemName: symbol, tint: tint, size: 24, helpText: title, action: action)
            .accessibilityLabel(Text(title))
    }
}

struct ClipboardFullPreviewSheet: View {
    let item: ClipboardItem
    let imageURL: URL?
    let onCopy: () -> Void
    let onPaste: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: NotchSpace.sm) {
            HStack(spacing: NotchSpace.xs) {
                Label(item.kind == .image ? "图片预览" : "剪贴板全文",
                      systemImage: item.kind == .image ? "photo" : "doc.text")
                    .font(NotchType.headline)
                    .foregroundStyle(NotchPalette.textPrimary)
                    .fixedSize()
                if let source = item.sourceAppName {
                    Text(source).font(NotchType.callout).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(NotchFormatters.shortRelativeDate(item.createdAt))
                    .font(NotchType.caption)
                    .monospacedDigit()
                    .fixedSize()
            }
            .foregroundStyle(NotchPalette.textSecondary)

            Group {
                if item.kind == .image {
                    ClipboardImagePreview(url: imageURL, full: true)
                        .accessibilityLabel(Text(item.previewTitle))
                } else {
                    ScrollView(.vertical) {
                        Text(verbatim: item.textContent ?? item.previewTitle)
                            .font(NotchType.reading)
                            .lineSpacing(NotchType.readingSpacing)
                            .foregroundStyle(NotchPalette.textPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(NotchSpace.sm)
                    }
                    .notchScroll()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(NotchPalette.inset)
            .clipShape(RoundedRectangle(cornerRadius: NotchRadius.s))

            HStack(spacing: NotchSpace.xs) {
                Button("关闭") { dismiss() }
                    .buttonStyle(NotchButtonStyle(role: .secondary))
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("仅复制") {
                    dismiss()
                    onCopy()
                }
                .buttonStyle(NotchButtonStyle(role: .secondary))
                Button("快捷粘贴") { onPaste() }
                    .buttonStyle(NotchButtonStyle(role: .primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(NotchSpace.md)
        .frame(width: 532, height: 332)
        .background(NotchPalette.canvas)
        .preferredColorScheme(.dark)
    }
}
