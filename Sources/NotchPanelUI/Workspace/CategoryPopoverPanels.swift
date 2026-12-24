import AppKit
import NotchPanelCore
import SwiftUI

struct CategoryAnchorFinder: NSViewRepresentable {
    let onResolve: (NSView) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onResolve(view) }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { onResolve(nsView) }
    }
}

/// 类别选择与管理专用无边框深色浮窗控制器：支持可聚焦输入框（新建/重命名类别），兼容非激活主面板。
@MainActor
final class CategoryFloatingPanelController {
    private let anchorScreenRect: CGRect
    private let panelWidth: CGFloat
    private let maxHeight: CGFloat
    private let alignTrailing: Bool
    private let rootView: AnyView
    private let onDismiss: () -> Void
    private var panel: NonActivatingPanel?
    private var localKeyMonitor: Any?
    private var localClickMonitor: Any?
    private var globalClickMonitor: Any?

    init(
        anchorScreenRect: CGRect,
        panelWidth: CGFloat,
        maxHeight: CGFloat,
        alignTrailing: Bool,
        rootView: AnyView,
        onDismiss: @escaping () -> Void
    ) {
        self.anchorScreenRect = anchorScreenRect
        self.panelWidth = panelWidth
        self.maxHeight = maxHeight
        self.alignTrailing = alignTrailing
        self.rootView = rootView
        self.onDismiss = onDismiss
    }

    func show() {
        let host = NSHostingView(rootView: rootView)
        host.frame = CGRect(x: 0, y: 0, width: panelWidth, height: maxHeight)
        let size = CGSize(width: panelWidth, height: min(max(host.fittingSize.height, 84), maxHeight))
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchorScreenRect) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1512, height: 940)

        var originX = alignTrailing ? (anchorScreenRect.maxX - size.width) : anchorScreenRect.minX
        originX = min(visible.maxX - size.width - 8, max(visible.minX + 8, originX))
        let belowY = anchorScreenRect.minY - 4 - size.height
        let originY = belowY >= visible.minY + 8 ? belowY : (anchorScreenRect.maxY + 4)

        let frame = CGRect(x: round(originX), y: round(originY), width: ceil(size.width), height: ceil(size.height))
        let popup = NonActivatingPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        popup.allowsKeyWindow = true
        popup.isOpaque = false
        popup.backgroundColor = .clear
        popup.hasShadow = true
        popup.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 4)
        popup.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        popup.hidesOnDeactivate = false

        host.frame = CGRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        popup.contentView = host

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            popup.alphaValue = 1
            popup.makeKeyAndOrderFront(nil)
        } else {
            popup.alphaValue = 0
            popup.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = NotchMotion.fastDuration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                popup.animator().alphaValue = 1
            }
        }
        self.panel = popup
        NotchDropdownRegistry.activePanelCount += 1
        installMonitors()
    }

    func close() {
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
        if let m = localClickMonitor { NSEvent.removeMonitor(m); localClickMonitor = nil }
        if let m = globalClickMonitor { NSEvent.removeMonitor(m); globalClickMonitor = nil }
        if let popup = panel {
            popup.makeFirstResponder(nil)
            popup.orderOut(nil)
            panel = nil
            NotchDropdownRegistry.activePanelCount = max(0, NotchDropdownRegistry.activePanelCount - 1)
        }
    }

    private func installMonitors() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.onDismiss(); return nil }
            return event
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let popup = self.panel else { return event }
            if event.window !== popup && !self.anchorScreenRect.contains(NSEvent.mouseLocation) { self.onDismiss() }
            return event
        }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let popup = self.panel else { return }
                if !popup.frame.contains(NSEvent.mouseLocation) { self.onDismiss() }
            }
        }
    }
}

private struct CategoryPopoverChrome: ViewModifier {
    let width: CGFloat
    let padding: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.m, style: .continuous)
        content
            .padding(padding)
            .frame(width: width)
            .background {
                ZStack {
                    if !reduceTransparency {
                        VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                    }
                    NotchPalette.surface3.opacity(reduceTransparency ? 1.0 : 0.96)
                }
                .clipShape(shape)
            }
            .overlay(shape.strokeBorder(NotchPalette.borderColor(for: contrast, strong: true), lineWidth: 0.75))
            .preferredColorScheme(.dark)
    }
}

private struct CategoryInlineCreatorField: View {
    let placeholder: String
    @Binding var text: String
    let onSubmit: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
        HStack(spacing: 6) {
            Image(systemName: "plus")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(NotchPalette.accent)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(NotchType.calloutRegular)
                .foregroundStyle(NotchPalette.textPrimary)
                .focused($isFocused)
                .iBeamCursor()
                .onSubmit(onSubmit)
        }
        .padding(.horizontal, NotchSpace.xs)
        .frame(height: 26)
        .background(NotchPalette.inset, in: shape)
        .overlay(
            shape.strokeBorder(isFocused ? NotchPalette.accent.opacity(0.60) : NotchPalette.borderHairline, lineWidth: 0.75)
        )
    }
}

/// 详情页类别下拉浮层：支持点选未分类、已有类别，或底部直接输入新建并立即应用。
struct CategoryPickerPopoverView: View {
    @Bindable var store: AppStore
    let scope: ContentCategoryScope
    let selectedCategory: String?
    let onChoose: (String?) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var newName = ""
    @ViewState private var hoveredID: String?

    var body: some View {
        let categories = store.categories(for: scope)
        VStack(alignment: .leading, spacing: NotchSpace.xxs) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    optionRow(id: "__none__", title: "未分类", isSelected: selectedCategory == nil) { onChoose(nil) }
                    if !categories.isEmpty {
                        Rectangle().fill(NotchPalette.separatorColor(for: contrast)).frame(height: 0.5)
                            .padding(.vertical, 2).padding(.horizontal, NotchSpace.xxs)
                    }
                    ForEach(categories, id: \.self) { name in
                        optionRow(id: name, title: name, isSelected: selectedCategory == name) { onChoose(name) }
                    }
                }
            }
            .frame(maxHeight: 196)

            Rectangle().fill(NotchPalette.separatorColor(for: contrast)).frame(height: 0.5)

            CategoryInlineCreatorField(placeholder: "新建类别并应用...", text: $newName) {
                guard let created = store.addCategory(newName, scope: scope) else { return }
                newName = ""
                onChoose(created)
            }
        }
        .modifier(CategoryPopoverChrome(width: 196, padding: 6))
    }

    private func optionRow(id: String, title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        let hovered = hoveredID == id
        return Button(action: action) {
            HStack(spacing: NotchSpace.xs) {
                Text(title)
                    .font(isSelected ? NotchType.calloutSemibold : NotchType.calloutRegular)
                    .foregroundStyle(isSelected ? NotchPalette.textPrimary : NotchPalette.textPrimary.opacity(0.88))
                    .lineLimit(1)
                Spacer(minLength: NotchSpace.xxs)
                Image(systemName: "checkmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(NotchPalette.accent)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(.horizontal, NotchSpace.xs)
            .frame(height: 26)
            .background(hovered ? NotchPalette.hoverOverlay : Color.clear, in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredID = $0 ? id : (hoveredID == id ? nil : hoveredID) }
    }
}

/// 侧栏类别管理浮层：一览条数、一键切换筛选、内联重命名、安全删除、底部创建空类别。
struct CategoryManagerPopoverView: View {
    @Bindable var store: AppStore
    let scope: ContentCategoryScope
    @Binding var selection: CategoryFilterSelection
    let onDismiss: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var newCategoryName = ""
    @ViewState private var editingCategory: String?
    @ViewState private var renameDraft = ""
    @ViewState private var hoveredName: String?
    @FocusState private var isRenameFocused: Bool

    var body: some View {
        let categories = store.categories(for: scope)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(scope == .recording ? "录音类别" : "笔记类别")
                    .font(NotchType.captionSemibold)
                    .foregroundStyle(NotchPalette.textSecondary)
                Spacer()
                Text("\(categories.count) 个")
                    .font(NotchType.captionMono)
                    .foregroundStyle(NotchPalette.textTertiary)
            }
            .padding(.horizontal, NotchSpace.xxs)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    summaryRow(title: "全部", count: store.itemCount(inCategory: nil, scope: scope), isSelected: selection == .all) {
                        selection = .all
                        onDismiss()
                    }
                    ForEach(categories, id: \.self) { managedCategoryRow($0) }
                    summaryRow(title: "未分类", count: store.itemCount(inCategory: "", scope: scope), isSelected: selection == .unassigned) {
                        selection = .unassigned
                        onDismiss()
                    }
                }
            }
            .frame(maxHeight: 204)

            Rectangle().fill(NotchPalette.separatorColor(for: contrast)).frame(height: 0.5)

            CategoryInlineCreatorField(placeholder: "新建类别，回车添加...", text: $newCategoryName) {
                if store.addCategory(newCategoryName, scope: scope) != nil { newCategoryName = "" }
            }
        }
        .modifier(CategoryPopoverChrome(width: 236, padding: NotchSpace.xs))
    }

    private func summaryRow(title: String, count: Int, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: NotchSpace.xs) {
                Text(title)
                    .font(isSelected ? NotchType.calloutSemibold : NotchType.calloutRegular)
                    .foregroundStyle(isSelected ? NotchPalette.accent : NotchPalette.textPrimary)
                Spacer()
                Text("\(count)")
                    .font(NotchType.captionMono)
                    .foregroundStyle(NotchPalette.textTertiary)
            }
            .padding(.horizontal, NotchSpace.xs)
            .frame(height: 26)
            .background(isSelected ? NotchPalette.selectedTint : Color.clear, in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func managedCategoryRow(_ category: String) -> some View {
        let isSelected = selection == .named(category)
        let hovered = hoveredName == category
        let count = store.itemCount(inCategory: category, scope: scope)

        if editingCategory == category {
            HStack(spacing: 4) {
                TextField("类别名称", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(NotchType.callout)
                    .foregroundStyle(NotchPalette.textPrimary)
                    .focused($isRenameFocused)
                    .iBeamCursor()
                    .onSubmit { commitRename(oldName: category) }
                    .onExitCommand { editingCategory = nil }
                Button("确定") { commitRename(oldName: category) }
                    .buttonStyle(.plain)
                    .font(NotchType.captionSemibold)
                    .foregroundStyle(NotchPalette.accent)
            }
            .padding(.horizontal, NotchSpace.xs)
            .frame(height: 28)
            .background(NotchPalette.inset, in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous).strokeBorder(NotchPalette.accent.opacity(0.60), lineWidth: 0.75))
        } else {
            HStack(spacing: 6) {
                Button {
                    selection = .named(category)
                    onDismiss()
                } label: {
                    HStack(spacing: 6) {
                        Text(category)
                            .font(isSelected ? NotchType.calloutSemibold : NotchType.calloutRegular)
                            .foregroundStyle(isSelected ? NotchPalette.accent : NotchPalette.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if hovered {
                    Button {
                        renameDraft = category
                        editingCategory = category
                        DispatchQueue.main.async { isRenameFocused = true }
                    } label: {
                        Image(systemName: "pencil").font(.system(size: 10.5)).foregroundStyle(NotchPalette.textSecondary).frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help("重命名")

                    Button {
                        if selection == .named(category) { selection = .all }
                        store.deleteCategory(category, scope: scope)
                    } label: {
                        Image(systemName: "trash").font(.system(size: 10.5)).foregroundStyle(NotchPalette.danger).frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help("删除类别（不删除内容）")
                } else {
                    Text("\(count)").font(NotchType.captionMono).foregroundStyle(NotchPalette.textTertiary)
                }
            }
            .padding(.horizontal, NotchSpace.xs)
            .frame(height: 26)
            .background(
                isSelected ? NotchPalette.selectedTint : (hovered ? NotchPalette.hoverOverlay : Color.clear),
                in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous)
            )
            .contentShape(Rectangle())
            .onHover { hoveredName = $0 ? category : (hoveredName == category ? nil : hoveredName) }
        }
    }

    private func commitRename(oldName: String) {
        if let renamed = store.renameCategory(from: oldName, to: renameDraft, scope: scope),
           selection == .named(oldName) {
            selection = .named(renamed)
        }
        editingCategory = nil
    }
}
