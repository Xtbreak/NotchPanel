import AppKit
import NotchPanelCore
import SwiftUI

public struct ClipboardWorkspaceView: View {
    @Bindable public var store: AppStore

    @ViewState private var searchQuery = ""
    @ViewState private var filterKind: ClipboardFilter = .all
    @ViewState private var isSearchHovered = false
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
        VStack(spacing: 8) {
            toolbar

            if filteredItems.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(NotchTheme.textTertiary)
                    Text("复制文本或图片后会自动出现在这里，点击条目直接粘贴")
                        .font(.system(size: 12))
                        .foregroundStyle(NotchTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(filteredItems) { item in
                            ClipboardItemCard(
                                item: item,
                                imageURL: item.imageRelativePath.map {
                                    store.services.clipboardStore.imageFileURL(for: $0)
                                },
                                onPaste: { store.pasteClipboardItem(item) },
                                onCopyOnly: { copyOnly(item) },
                                onTogglePin: { store.togglePinClipboardItem(id: item.id) },
                                onDelete: { store.deleteClipboardItem(id: item.id) }
                            )
                        }
                    }
                    .padding(8)
                }
                .obsidianCard(cornerRadius: NotchTheme.cardCornerRadius)
            }
        }
        .padding(NotchTheme.outerPadding)
    }

    private var toolbar: some View {
        let searchChrome = isSearchFocused || isSearchHovered || !searchQuery.isEmpty
        return HStack(spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundStyle(searchChrome ? NotchTheme.textSecondary : NotchTheme.textTertiary)
                TextField("搜索剪贴板历史...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(NotchTheme.textPrimary)
                    .focused($isSearchFocused)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(width: 230)
            .background(
                Color.white.opacity(searchChrome ? 0.065 : 0.032),
                in: RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: NotchTheme.controlCornerRadius, style: .continuous)
                    .strokeBorder(NotchTheme.cardSpecularStroke(highlighted: isSearchFocused), lineWidth: 0.6)
            )
            .onHover { isSearchHovered = $0 }

            HStack(spacing: 2) {
                ForEach(ClipboardFilter.allCases) { f in
                    let active = filterKind == f
                    Button(f.rawValue) {
                        withAnimation(.easeOut(duration: 0.14)) { filterKind = f }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? NotchTheme.textPrimary : NotchTheme.textSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(active ? Color.white.opacity(0.11) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
            .padding(2.5)
            .obsidianCard(cornerRadius: NotchTheme.controlCornerRadius + 1)

            Spacer()

            Text("\(store.clipboardItems.count)/\(store.settings.clipboard.maxItems) · 点击直接粘贴")
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(NotchTheme.textTertiary)

            Button("清空") {
                store.clearUnpinnedClipboard()
            }
            .buttonStyle(NotchPillButtonStyle(prominent: false))
        }
    }

    private func copyOnly(_ item: ClipboardItem) {
        if item.kind == .text, let text = item.textContent {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            store.showNotice("已复制到剪贴板")
        } else if item.kind == .image,
                  let path = item.imageRelativePath,
                  let img = NSImage(contentsOf: store.services.clipboardStore.imageFileURL(for: path)) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([img])
            store.showNotice("已复制图片到剪贴板")
        }
    }
}

private struct ClipboardItemCard: View {
    let item: ClipboardItem
    let imageURL: URL?
    let onPaste: () -> Void
    let onCopyOnly: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void

    @ViewState private var isHovering = false
    @ViewState private var thumbnail: NSImage?

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if item.kind == .image {
                imageThumb
            } else {
                Image(systemName: "text.alignleft")
                    .font(.system(size: 11.5))
                    .foregroundStyle(NotchTheme.quotaNormal.opacity(0.9))
                    .frame(width: 28, height: 28)
                    .background(NotchTheme.quotaNormal.opacity(0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(item.previewTitle)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(NotchTheme.textPrimary)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    if item.isPinned {
                        Label("已置顶", systemImage: "pin.fill")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(NotchTheme.warningAmber)
                    }
                    if let source = item.sourceAppName, !source.isEmpty {
                        Text(source)
                            .font(.system(size: 10))
                            .foregroundStyle(NotchTheme.textTertiary)
                    }
                    Text(NotchFormatters.shortRelativeDate(item.createdAt))
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(NotchTheme.textTertiary)
                }
            }

            Spacer(minLength: 8)

            if isHovering {
                HStack(spacing: 6) {
                    Button(action: onTogglePin) {
                        Image(systemName: item.isPinned ? "pin.slash" : "pin")
                            .font(.system(size: 10.5))
                            .foregroundStyle(item.isPinned ? NotchTheme.warningAmber : NotchTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help(item.isPinned ? "取消置顶" : "置顶保留")

                    Button(action: onCopyOnly) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10.5))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("仅复制")

                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 10.5))
                            .foregroundStyle(NotchTheme.criticalCoral.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .help("删除")
                }
            } else {
                Text("粘贴")
                    .font(.system(size: 10))
                    .foregroundStyle(NotchTheme.textTertiary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .obsidianCard(
            cornerRadius: NotchTheme.controlCornerRadius,
            isHovered: isHovering,
            accentGlow: item.isPinned ? NotchTheme.warningAmber : nil
        )
        .contentShape(Rectangle())
        .onTapGesture { onPaste() }
        .onHover { isHovering = $0 }
        .task(id: imageURL) {
            guard item.kind == .image, let url = imageURL else { return }
            if FileManager.default.fileExists(atPath: url.path) {
                thumbnail = NSImage(contentsOf: url)
            }
        }
    }

    @ViewBuilder
    private var imageThumb: some View {
        if let thumbnail {
            Image(nsImage: thumbnail)
                .resizable()
                .scaledToFill()
                .frame(width: 44, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(NotchTheme.contextNormal.opacity(0.11))
                Image(systemName: "photo")
                    .font(.system(size: 12.5))
                    .foregroundStyle(NotchTheme.contextNormal.opacity(0.9))
            }
            .frame(width: 44, height: 34)
        }
    }
}
