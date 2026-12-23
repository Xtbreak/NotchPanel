import AppKit
import NotchPanelCore
import SwiftUI

/// 自适应紧凑网格剪贴板：文字格直接铺满正文，图片格直接全幅预览；元信息与操作低权并悬停呈现
public struct ClipboardWorkspaceView: View {
    @Bindable public var store: AppStore

    @ViewState private var searchQuery = ""
    @ViewState private var filterKind: ClipboardFilter = .all
    @ViewState private var isSearchHovered = false
    @ViewState private var previewingItem: ClipboardItem?
    @FocusState private var isSearchFocused: Bool

    public init(store: AppStore) {
        self.store = store
    }

    private enum ClipboardFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case text = "文本"
        case image = "图片"
        var id: String { rawValue }
    }

    private var filteredItems: [ClipboardItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.clipboardItems.filter { item in
            switch filterKind {
            case .all: break
            case .text: if item.kind != .text { return false }
            case .image: if item.kind != .image { return false }
            }
            guard !q.isEmpty else { return true }
            return item.previewTitle.lowercased().contains(q)
                || (item.sourceAppName?.lowercased().contains(q) ?? false)
        }
    }

    public var body: some View {
        VStack(spacing: 10) {
            toolbar

            if filteredItems.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(NotchTheme.textTertiary)
                    Text(store.settings.clipboard.autoPasteOnSelect
                        ? "复制文本或图片后会自动出现在这里，点击卡片直接粘贴"
                        : "复制文本或图片后会自动出现在这里，点击卡片复制到剪贴板")
                        .font(.system(size: 12))
                        .foregroundStyle(NotchTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    let columns = [
                        GridItem(.adaptive(minimum: 150, maximum: 204), spacing: 8),
                    ]
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(filteredItems) { item in
                            ClipboardGridTile(
                                item: item,
                                imageURL: item.imageRelativePath.map {
                                    store.services.clipboardStore.imageFileURL(for: $0)
                                },
                                onSelect: { store.handleClipboardTileSelection(item) },
                                onPreview: { previewingItem = item },
                                onTogglePin: { store.togglePinClipboardItem(id: item.id) },
                                onDelete: { store.deleteClipboardItem(id: item.id) }
                            )
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .sheet(item: $previewingItem) { item in
            ClipboardFullPreviewSheet(
                item: item,
                imageURL: item.imageRelativePath.map { store.services.clipboardStore.imageFileURL(for: $0) },
                onCopy: { store.copyClipboardItemOnly(item) },
                onPaste: {
                    previewingItem = nil
                    store.pasteClipboardItem(item)
                }
            )
        }
    }

    private var toolbar: some View {
        let searchChrome = isSearchFocused || isSearchHovered || !searchQuery.isEmpty
        return HStack(spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundStyle(searchChrome ? NotchTheme.textSecondary : NotchTheme.textTertiary)
                TextField("搜索剪贴板...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(NotchTheme.textPrimary)
                    .focused($isSearchFocused)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(width: 210)
            .background(
                searchChrome ? NotchTheme.surfaceHover : NotchTheme.surfaceGraphite.opacity(0.72),
                in: RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                    .strokeBorder(NotchTheme.cardSpecularStroke(highlighted: isSearchFocused), lineWidth: 0.65)
            )
            .onHover { isSearchHovered = $0 }
            .iBeamCursor()

            HStack(spacing: 2) {
                ForEach(ClipboardFilter.allCases) { f in
                    let active = filterKind == f
                    Button(f.rawValue) {
                        filterKind = f
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? NotchTheme.textPrimary : NotchTheme.textSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        active ? NotchTheme.surfaceSelected : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    )
                }
            }
            .padding(2.5)
            .background(NotchTheme.surfaceGraphite.opacity(0.75), in: RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                    .strokeBorder(NotchTheme.subtleBorder, lineWidth: 0.6)
            )

            Spacer()

            HStack(spacing: 6) {
                Text("直接粘贴")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(store.settings.clipboard.autoPasteOnSelect ? NotchTheme.textPrimary : NotchTheme.textSecondary)
                Toggle("", isOn: Binding(
                    get: { store.settings.clipboard.autoPasteOnSelect },
                    set: { enabled in
                        var next = store.settings
                        next.clipboard.autoPasteOnSelect = enabled
                        store.saveSettings(next)
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(NotchTheme.contextNormal)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(NotchTheme.surfaceGraphite.opacity(0.75), in: RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                    .strokeBorder(NotchTheme.subtleBorder, lineWidth: 0.6)
            )
            .help("开启：点击卡片自动粘贴到原应用；关闭：点击仅复制到剪贴板")

            Text("\(store.clipboardItems.count)/\(store.settings.clipboard.maxItems)")
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(NotchTheme.textTertiary)

            Button("清空") {
                store.clearUnpinnedClipboard()
            }
            .buttonStyle(NotchPillButtonStyle(prominent: false))
        }
    }
}

private struct ClipboardGridTile: View {
    let item: ClipboardItem
    let imageURL: URL?
    let onSelect: () -> Void
    let onPreview: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void

    @ViewState private var isHovering = false
    @ViewState private var thumbnail: NSImage?

    var body: some View {
        ZStack(alignment: .bottom) {
            if item.kind == .image {
                imageTileBody
            } else {
                textTileBody
            }

            // 底部元信息 / 悬停浮层操作栏
            footerOverlay
        }
        .frame(height: 112)
        .clipShape(RoundedRectangle(cornerRadius: NotchTheme.cardCornerRadius, style: .continuous))
        .overlay {
            if item.isPinned {
                RoundedRectangle(cornerRadius: NotchTheme.cardCornerRadius, style: .continuous)
                    .strokeBorder(NotchTheme.warningAmber.opacity(isHovering ? 0.45 : 0.28), lineWidth: 0.75)
            } else {
                RoundedRectangle(cornerRadius: NotchTheme.cardCornerRadius, style: .continuous)
                    .strokeBorder(NotchTheme.cardSpecularStroke(highlighted: isHovering), lineWidth: 0.75)
            }
        }
        .shadow(color: Color.black.opacity(0.24), radius: 5, x: 0, y: 2)
        .contentShape(RoundedRectangle(cornerRadius: NotchTheme.cardCornerRadius, style: .continuous))
        .onTapGesture { onSelect() }
        .onHover { isHovering = $0 }
        .task(id: imageURL) {
            guard item.kind == .image, let url = imageURL else { return }
            if FileManager.default.fileExists(atPath: url.path) {
                thumbnail = NSImage(contentsOf: url)
            }
        }
    }

    private var textTileBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(item.textContent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? item.previewTitle)
                .font(.system(size: 11.5, weight: .regular))
                .lineSpacing(3)
                .foregroundStyle(NotchTheme.textPrimary.opacity(0.90))
                .lineLimit(4)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 10)
                .padding(.top, 9)
                .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(isHovering ? NotchTheme.surfaceHover : NotchTheme.surfaceGraphite)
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
                // Mock 模式下无磁盘图片时展示铺满整格的深色视觉示例图
                mockImageArtwork
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }

    private var mockImageArtwork: some View {
        let isSecond = (item.imageRelativePath ?? "").contains("2")
        return ZStack {
            LinearGradient(
                colors: isSecond
                    ? [Color(red: 0.09, green: 0.14, blue: 0.19), Color(red: 0.06, green: 0.08, blue: 0.11)]
                    : [Color(red: 0.13, green: 0.11, blue: 0.18), Color(red: 0.07, green: 0.08, blue: 0.10)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill((isSecond ? NotchTheme.contextNormal : NotchTheme.quotaNormal).opacity(0.24))
                .frame(width: 96, height: 96)
                .blur(radius: 18)
                .offset(x: isSecond ? -26 : 28, y: -14)
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
                .frame(width: 92, height: 52)
                .overlay {
                    Image(systemName: isSecond ? "waveform.path.ecg" : "photo.on.rectangle.angled")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(Color.white.opacity(0.55))
                }
        }
    }

    private var footerOverlay: some View {
        HStack(spacing: 5) {
            if isHovering {
                tileIconButton("eye", help: "查看完整内容", action: onPreview)
                tileIconButton(item.isPinned ? "pin.slash" : "pin", tint: item.isPinned ? NotchTheme.warningAmber : nil, help: item.isPinned ? "取消置顶" : "置顶", action: onTogglePin)
                Spacer()
                tileIconButton("trash", tint: NotchTheme.criticalCoral, help: "删除", action: onDelete)
            } else {
                if item.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 8.5))
                        .foregroundStyle(NotchTheme.warningAmber)
                }
                Text(item.kind == .image ? (item.imagePixelWidth.map { "\($0)×\(item.imagePixelHeight ?? 0)" } ?? "图片") : (item.sourceAppName ?? ""))
                    .font(.system(size: 9.5))
                    .monospacedDigit()
                    .foregroundStyle(item.kind == .image ? Color.white.opacity(0.75) : NotchTheme.textTertiary)
                    .lineLimit(1)
                Spacer()
                Text(NotchFormatters.timeOnly(item.createdAt))
                    .font(.system(size: 9.5))
                    .monospacedDigit()
                    .foregroundStyle(item.kind == .image ? Color.white.opacity(0.70) : NotchTheme.textTertiary.opacity(0.85))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background {
            if isHovering || item.kind == .image {
                LinearGradient(
                    colors: [Color.black.opacity(0.0), Color.black.opacity(isHovering ? 0.78 : 0.56)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .animation(.easeOut(duration: 0.12), value: isHovering)
    }

    private func tileIconButton(_ symbol: String, tint: Color? = nil, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(tint ?? NotchTheme.textPrimary.opacity(0.88))
                .frame(width: 20, height: 20)
                .background(Color.white.opacity(0.10), in: Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct ClipboardFullPreviewSheet: View {
    let item: ClipboardItem
    let imageURL: URL?
    let onCopy: () -> Void
    let onPaste: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(item.kind == .image ? "图片完整预览" : "剪贴板全文")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Text(NotchFormatters.shortRelativeDate(item.createdAt))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(NotchTheme.textTertiary)
            }

            if item.kind == .image, let url = imageURL, let img = NSImage(contentsOf: url) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    Text(item.textContent ?? item.previewTitle)
                        .font(.system(size: 12.5))
                        .lineSpacing(4)
                        .foregroundStyle(NotchTheme.textPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .obsidianCard(cornerRadius: 8)
            }

            HStack {
                Button("关闭") { dismiss() }
                    .buttonStyle(NotchPillButtonStyle(prominent: false))
                Spacer()
                Button("仅复制") { onCopy() }
                    .buttonStyle(NotchPillButtonStyle(prominent: false))
                Button("直接粘贴") { onPaste() }
                    .buttonStyle(NotchPillButtonStyle(prominent: true))
            }
        }
        .padding(16)
        .frame(width: 440, height: 340)
        .background(NotchTheme.canvasGraphite)
        .preferredColorScheme(.dark)
    }
}
