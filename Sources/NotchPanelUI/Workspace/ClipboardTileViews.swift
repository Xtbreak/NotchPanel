import AppKit
import NotchPanelCore
import SwiftUI

/// 剪贴板紧凑网格卡片：
/// - 统一 12pt 圆角与无阴影 surface1 描边分层，支持键盘焦点环
/// - 图片卡移除分辨率噪声，底部压暗梯度保护可读性；悬停呈现预览、置顶与删除
struct ClipboardGridTile: View {
    let item: ClipboardItem
    let imageURL: URL?
    let isKeyboardFocused: Bool
    let onSelect: () -> Void
    let onPreview: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isHovering = false
    @ViewState private var thumbnail: NSImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.m, style: .continuous)
        ZStack(alignment: .bottom) {
            if item.kind == .image {
                imageTileBody
            } else {
                textTileBody
            }

            footerOverlay
        }
        .frame(height: 112)
        .clipShape(shape)
        .overlay {
            if isKeyboardFocused {
                shape.strokeBorder(NotchPalette.accent, lineWidth: 1.5)
            } else if item.isPinned {
                shape.strokeBorder(NotchPalette.warning.opacity(isHovering ? 0.46 : 0.26), lineWidth: 0.75)
            } else {
                shape.strokeBorder(
                    NotchPalette.borderColor(for: contrast, strong: isHovering),
                    lineWidth: contrast == .increased ? 1.0 : 0.75
                )
            }
        }
        .notchFocusRing(isKeyboardFocused, cornerRadius: NotchRadius.m)
        .contentShape(shape)
        .onTapGesture { onSelect() }
        .onHover { hovering in
            withAnimation(NotchMotion.resolve(NotchMotion.fast, reduceMotion: reduceMotion)) {
                isHovering = hovering
            }
        }
        .task(id: imageURL) {
            guard item.kind == .image, let url = imageURL else { return }
            if FileManager.default.fileExists(atPath: url.path) {
                thumbnail = NSImage(contentsOf: url)
            }
        }
    }

    private var textTileBody: some View {
        let raw = item.textContent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? item.previewTitle
        return ZStack {
            NotchPalette.surface1
            if isHovering {
                NotchPalette.hoverOverlay
            }
            Text(Self.readablePreviewText(raw))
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

    /// 仅在路径分隔符与驼峰边界插入零宽软断点，避免打散短横线/下划线命令参数
    private static func readablePreviewText(_ text: String) -> String {
        guard text.count > 22 else { return text }
        var out = ""
        out.reserveCapacity(text.count + 12)
        var prev: Character?
        for ch in text {
            if let p = prev {
                if p == "/" || p == "." {
                    out.append("\u{200B}")
                } else if p.isLowercase && ch.isUppercase {
                    out.append("\u{200B}")
                }
            }
            out.append(ch)
            prev = ch
        }
        return out
    }

    @ViewBuilder
    private var imageTileBody: some View {
        GeometryReader { geo in
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            } else {
                mockImageArtwork
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }

    private var mockImageArtwork: some View {
        let isSecond = (item.imageRelativePath ?? "").contains("2")
        let tint = isSecond ? NotchPalette.success : NotchPalette.accent
        return ZStack {
            NotchPalette.surface1
            LinearGradient(
                colors: [tint.opacity(0.16), NotchPalette.canvas],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                .fill(NotchPalette.surface2.opacity(0.75))
                .overlay(
                    RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                        .strokeBorder(NotchPalette.borderStrong, lineWidth: 0.75)
                )
                .frame(width: 88, height: 50)
                .overlay {
                    Image(systemName: isSecond ? "waveform.path.ecg" : "photo.on.rectangle.angled")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(NotchPalette.textSecondary)
                }
        }
    }

    private var footerOverlay: some View {
        let isImage = item.kind == .image
        return HStack(spacing: 5) {
            if isHovering {
                tileIconButton("eye", help: "查看完整内容", action: onPreview)
                tileIconButton(
                    item.isPinned ? "pin.slash" : "pin",
                    tint: item.isPinned ? NotchPalette.warning : nil,
                    help: item.isPinned ? "取消置顶" : "置顶",
                    action: onTogglePin
                )
                Spacer()
                tileIconButton("trash", tint: NotchPalette.danger, help: "删除", action: onDelete)
            } else {
                if item.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(NotchPalette.warning)
                }
                if let appName = item.sourceAppName, !appName.isEmpty {
                    Text(appName)
                        .font(NotchType.caption)
                        .foregroundStyle(isImage ? NotchPalette.textPrimary.opacity(0.92) : NotchPalette.textTertiary)
                        .lineLimit(1)
                } else if isImage {
                    Text("图片")
                        .font(NotchType.caption)
                        .foregroundStyle(NotchPalette.textPrimary.opacity(0.90))
                }
                Spacer()
                Text(NotchFormatters.timeOnly(item.createdAt))
                    .font(NotchType.caption)
                    .monospacedDigit()
                    .foregroundStyle(isImage ? NotchPalette.textPrimary.opacity(0.88) : NotchPalette.textTertiary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, isImage ? 18 : 4)
        .padding(.bottom, isImage ? 8 : 7)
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

    private func tileIconButton(_ symbol: String, tint: Color? = nil, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint ?? NotchPalette.textPrimary)
                .frame(width: 22, height: 22)
                .background(NotchPalette.surface3.opacity(0.86), in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
                        .strokeBorder(NotchPalette.borderStrong, lineWidth: 0.6)
                )
        }
        .buttonStyle(.plain)
        .help(help)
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
            HStack {
                Text(item.kind == .image ? "图片完整预览" : "剪贴板全文")
                    .font(NotchType.headline)
                    .foregroundStyle(NotchPalette.textPrimary)
                Spacer()
                Text(NotchFormatters.shortRelativeDate(item.createdAt))
                    .font(NotchType.caption)
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.textTertiary)
            }

            if item.kind == .image, let url = imageURL, let img = NSImage(contentsOf: url) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 280)
                    .clipShape(RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous))
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    Text(item.textContent ?? item.previewTitle)
                        .font(NotchType.body)
                        .lineSpacing(4)
                        .foregroundStyle(NotchPalette.textPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(NotchSpace.sm)
                }
                .obsidianCard(cornerRadius: NotchRadius.m)
            }

            HStack(spacing: NotchSpace.xs) {
                Button("关闭") { dismiss() }
                    .buttonStyle(NotchButtonStyle(role: .secondary))
                Spacer()
                Button("仅复制") { onCopy() }
                    .buttonStyle(NotchButtonStyle(role: .secondary))
                Button("快捷粘贴") { onPaste() }
                    .buttonStyle(NotchButtonStyle(role: .primary))
            }
        }
        .padding(NotchSpace.md)
        .frame(width: 440, height: 344)
        .background(NotchPalette.canvas)
        .preferredColorScheme(.dark)
    }
}
