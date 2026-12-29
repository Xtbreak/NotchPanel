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
    static let height: CGFloat = 112
    let item: ClipboardItem
    let imageURL: URL?
    let isKeyboardFocused: Bool
    let autoPaste: Bool
    let onSelect: () -> Void
    let onPreview: () -> Void
    let onTogglePin: () -> Void
    let onToggleFavorite: () -> Void
    let onEditFavorite: () -> Void
    let onDelete: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovering = false

    private var sourceName: String {
        if let name = item.sourceAppName, !name.isEmpty { return name }
        return item.kind == .image ? "图片" : "文本"
    }

    private var pinTitle: String { item.isPinned ? "取消置顶" : "置顶" }
    private var favoriteTitle: String { item.isFavorite ? "取消收藏" : "收藏" }
    private var noteTitle: String { item.favoriteNote?.isEmpty == false ? "编辑备注" : "添加备注" }
    private var caption: String {
        if let note = item.favoriteNote, !note.isEmpty { return note }
        return sourceName
    }

    private var spokenLabel: String {
        var fields = [sourceName]
        if item.isPinned { fields.append("已置顶") }
        if let note = item.favoriteNote {
            fields.append(note.isEmpty ? "已收藏" : "已收藏，备注 \(note)")
        }
        fields.append(String((item.textContent ?? item.previewTitle).prefix(100)))
        return fields.joined(separator: "，")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.m, style: .continuous)
        let content = ZStack {
            if item.kind == .image {
                ClipboardImagePreview(url: imageURL, full: false)
            } else {
                Text(verbatim: Self.readablePreviewText(item.textContent ?? ""))
                    .font(NotchType.calloutRegular)
                    .lineSpacing(3.5)
                    .foregroundStyle(NotchPalette.textPrimary)
                    .lineLimit(4)
                    .allowsTightening(true)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
            }
        }
        .frame(height: Self.height)
        .background {
            shape.fill(NotchPalette.surface1)
            shape.fill(NotchPalette.hoverOverlay)
                .opacity(isHovering ? 1 : 0)
                .animation(reduceMotion ? nil : NotchMotion.fast, value: isHovering)
        }
        .contentShape(shape)
        .onTapGesture(perform: onSelect)
        // 图片和渐变共用一条裁剪边界。底栏按钮在选择手势上方，避免操作时触发粘贴。
        .overlay(alignment: .bottom) { footer }

        Group {
            if item.kind == .image {
                // 只栅格化蒙版，让图片与底栏渐变共用一次圆角抗锯齿，避免浅色边缘透出。
                content.mask { shape.fill(.white).drawingGroup() }
            } else {
                content.clipShape(shape)
            }
        }
        .overlay {
            Group {
                if isKeyboardFocused {
                    shape.strokeBorder(NotchPalette.accent, lineWidth: 1.5)
                } else if item.isPinned {
                    shape.strokeBorder(NotchPalette.warning.opacity(isHovering ? 0.46 : 0.26), lineWidth: 0.75)
                } else if item.kind != .image || contrast == .increased {
                    shape.strokeBorder(
                        NotchPalette.borderColor(for: contrast, strong: isHovering),
                        lineWidth: contrast == .increased ? 1.0 : 0.75
                    )
                }
            }
            .allowsHitTesting(false)
        }
        .notchFocusRing(isKeyboardFocused, cornerRadius: NotchRadius.m)
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("预览", systemImage: "eye", action: onPreview)
            Button(pinTitle, systemImage: item.isPinned ? "pin.slash" : "pin", action: onTogglePin)
            Button(favoriteTitle, systemImage: item.isFavorite ? "star.slash" : "star", action: onToggleFavorite)
            if item.isFavorite {
                Button(noteTitle, systemImage: "pencil", action: onEditFavorite)
            }
            Divider()
            Button("删除记录", systemImage: "trash", role: .destructive, action: onDelete)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spokenLabel))
        .accessibilityValue(Text(NotchFormatters.shortRelativeDate(item.createdAt)))
        .accessibilityHint(autoPaste ? "粘贴到原应用" : "复制到剪贴板")
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isKeyboardFocused ? .isSelected : [])
        .accessibilityAction(.default, onSelect)
        .accessibilityAction(named: "预览", onPreview)
        .accessibilityAction(named: Text(pinTitle), onTogglePin)
        .accessibilityAction(named: Text(favoriteTitle), onToggleFavorite)
        .accessibilityActions {
            if item.isFavorite { Button(noteTitle, action: onEditFavorite) }
        }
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
        let isImage = item.kind == .image
        return HStack(spacing: isHovering ? 2 : 5) {
            if isHovering {
                tileButton("eye", title: "预览（空格）", action: onPreview)
                tileButton(item.isPinned ? "pin.slash" : "pin", title: pinTitle,
                           tint: item.isPinned ? NotchPalette.warning : nil, action: onTogglePin)
                tileButton(item.isFavorite ? "star.fill" : "star", title: favoriteTitle,
                           tint: item.isFavorite ? NotchPalette.warning : nil, action: onToggleFavorite)
                if item.isFavorite { tileButton("pencil", title: noteTitle, action: onEditFavorite) }
                Spacer(minLength: 0)
                tileButton("trash", title: "删除记录", tint: NotchPalette.danger, action: onDelete)
            } else {
                if item.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(NotchPalette.warning)
                }
                if item.isFavorite {
                    Image(systemName: "star.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(NotchPalette.warning)
                }
                Text(verbatim: caption)
                    .font(NotchType.caption)
                    .foregroundStyle(isImage || item.isFavorite ? NotchPalette.textPrimary.opacity(0.92) : NotchPalette.textTertiary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(NotchFormatters.timeOnly(item.createdAt))
                    .font(NotchType.caption)
                    .monospacedDigit()
                    .fixedSize()
                    .foregroundStyle(isImage ? NotchPalette.textPrimary.opacity(0.88) : NotchPalette.textTertiary)
            }
        }
        .padding(.horizontal, isHovering ? 6 : 10)
        .padding(.top, isImage ? 18 : 4)
        .padding(.bottom, isImage ? 8 : 7)
        .padding(1)
        .background {
            if isImage {
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.0),
                        Color.black.opacity(isHovering ? 0.62 : 0.42),
                        Color.black.opacity(isHovering ? 0.88 : 0.72),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else if isHovering {
                LinearGradient(
                    colors: [NotchPalette.surface2.opacity(0.0), NotchPalette.surface2.opacity(0.96)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .animation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion), value: isHovering)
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

            if let note = item.favoriteNote, !note.isEmpty {
                Label {
                    Text(verbatim: note).lineLimit(2).notchHelp(note)
                } icon: {
                    Image(systemName: "star.fill").foregroundStyle(NotchPalette.warning)
                }
                .font(NotchType.callout)
                .foregroundStyle(NotchPalette.textPrimary)
            }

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

struct ClipboardFavoriteNoteSheet: View {
    @ViewState var draft: String
    let onSave: (String) -> Void
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: NotchSpace.sm) {
            Label("收藏备注", systemImage: "star.fill")
                .font(NotchType.headline)
                .foregroundStyle(NotchPalette.textPrimary)
            TextField("输入方便查找的备注", text: $draft)
                .textFieldStyle(.plain)
                .font(NotchType.reading)
                .foregroundStyle(NotchPalette.textPrimary)
                .padding(NotchSpace.xs)
                .background(NotchPalette.inset, in: RoundedRectangle(cornerRadius: NotchRadius.s))
                .notchFocusRing(focused)
                .focused($focused)
                .accessibilityLabel("收藏备注")
                .onSubmit(save)
            Text("备注可搜索，不会随原内容粘贴。留空保存即可清除备注。")
                .font(NotchType.caption)
                .foregroundStyle(NotchPalette.textSecondary)
            HStack(spacing: NotchSpace.xs) {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(NotchButtonStyle(role: .secondary))
                    .keyboardShortcut(.cancelAction)
                Button("保存", action: save)
                    .buttonStyle(NotchButtonStyle(role: .primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(NotchSpace.md)
        .frame(width: 360)
        .background(NotchPalette.canvas)
        .preferredColorScheme(.dark)
        .onAppear { focused = true }
    }

    private func save() {
        onSave(draft)
        dismiss()
    }
}
