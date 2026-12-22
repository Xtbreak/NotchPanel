import AppKit
import NotchPanelCore
import SwiftUI

public struct ClipboardWorkspaceView: View {
    @Bindable public var store: AppStore

    @ViewState private var searchQuery = ""
    @ViewState private var filterKind: ClipboardFilter = .all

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
        VStack(spacing: 0) {
            toolbar
            Divider().overlay(NotchTheme.subtleBorder)

            if filteredItems.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 26))
                        .foregroundStyle(NotchTheme.textTertiary)
                    Text("复制文本或图片后会自动出现在这里，点击条目直接粘贴")
                        .font(.system(size: 12))
                        .foregroundStyle(NotchTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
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
                    .padding(12)
                }
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(NotchTheme.textTertiary)
                TextField("搜索剪贴板历史...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(width: 240)
            .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Picker("", selection: $filterKind) {
                ForEach(ClipboardFilter.allCases) { f in
                    Text(f.rawValue).tag(f)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 156)

            Spacer()

            Text("共 \(store.clipboardItems.count)/\(store.settings.clipboard.maxItems) 条 · 点击直接粘贴")
                .font(.system(size: 10.5))
                .foregroundStyle(NotchTheme.textTertiary)

            Button("清空") {
                store.clearUnpinnedClipboard()
            }
            .buttonStyle(NotchPillButtonStyle(prominent: false))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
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
                    .font(.system(size: 12))
                    .foregroundStyle(NotchTheme.quotaNormal)
                    .frame(width: 28, height: 28)
                    .background(NotchTheme.quotaNormal.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(item.previewTitle)
                    .font(.system(size: 12, weight: .medium))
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
                    Text(Self.formatTime(item.createdAt))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(NotchTheme.textTertiary)
                }
            }

            Spacer(minLength: 8)

            if isHovering {
                HStack(spacing: 6) {
                    Button(action: onTogglePin) {
                        Image(systemName: item.isPinned ? "pin.slash" : "pin")
                            .font(.system(size: 11))
                            .foregroundStyle(item.isPinned ? NotchTheme.warningAmber : NotchTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help(item.isPinned ? "取消置顶" : "置顶保留")

                    Button(action: onCopyOnly) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                            .foregroundStyle(NotchTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("仅复制")

                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(NotchTheme.criticalCoral)
                    }
                    .buttonStyle(.plain)
                    .help("删除")
                }
            } else {
                Text("点击粘贴")
                    .font(.system(size: 10))
                    .foregroundStyle(NotchTheme.textTertiary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            isHovering ? NotchTheme.cardSurfaceHover : NotchTheme.cardSurface,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(item.isPinned ? NotchTheme.warningAmber.opacity(0.32) : NotchTheme.subtleBorder, lineWidth: 1)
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
                    .fill(NotchTheme.contextNormal.opacity(0.14))
                Image(systemName: "photo")
                    .font(.system(size: 13))
                    .foregroundStyle(NotchTheme.contextNormal)
            }
            .frame(width: 44, height: 34)
        }
    }

    private static func formatTime(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        return fmt.string(from: date)
    }
}
