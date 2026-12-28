import AppKit
import NotchPanelCore
import SwiftUI

struct EditorPanelAnchor: NSViewRepresentable {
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

/// 类别和日期浮窗共用同一套边缘避让、键盘焦点与收起逻辑。
@MainActor
final class AnchoredEditorPanelController {
    private let anchorScreenRect: CGRect
    private let panelWidth: CGFloat
    private let maxHeight: CGFloat
    private weak var owner: NSWindow?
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
        owner: NSWindow,
        rootView: AnyView,
        onDismiss: @escaping () -> Void
    ) {
        self.anchorScreenRect = anchorScreenRect
        self.panelWidth = panelWidth
        self.maxHeight = maxHeight
        self.owner = owner
        self.rootView = rootView
        self.onDismiss = onDismiss
    }

    func show() {
        let host = NSHostingView(rootView: rootView)
        host.frame = CGRect(x: 0, y: 0, width: panelWidth, height: maxHeight)
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchorScreenRect) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1512, height: 940)

        let height = min(maxHeight, max(84, ceil(host.fittingSize.height)), visible.height - 16)
        let originX = min(visible.maxX - panelWidth - 8, max(visible.minX + 8, anchorScreenRect.maxX - panelWidth))
        let belowY = anchorScreenRect.minY - 4 - height
        let preferredY = belowY >= visible.minY + 8 ? belowY : anchorScreenRect.maxY + 4
        let originY = min(visible.maxY - height - 8, max(visible.minY + 8, preferredY))
        let frame = CGRect(x: round(originX), y: round(originY), width: panelWidth, height: height)
        host.sizingOptions = []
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
            let restoreKey = popup.isKeyWindow
            popup.makeFirstResponder(nil)
            popup.orderOut(nil)
            if restoreKey, let owner, owner.isVisible, owner.canBecomeKey { owner.makeKey() }
            panel = nil
            NotchDropdownRegistry.activePanelCount = max(0, NotchDropdownRegistry.activePanelCount - 1)
        }
    }

    private func installMonitors() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel, event.keyCode == 53 else { return event }
            if let editor = event.window?.firstResponder as? NSTextView, editor.hasMarkedText() { return event }
            self.onDismiss()
            return nil
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let popup = self.panel else { return event }
            if event.window !== popup && !self.anchorScreenRect.contains(NSEvent.mouseLocation) { self.onDismiss() }
            return event
        }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let popup = self.panel else { return }
                guard popup.isVisible else { return }
                self.onDismiss()
            }
        }
    }
}

struct EditorPopoverChrome: ViewModifier {
    let width: CGFloat
    let padding: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: NotchRadius.l, style: .continuous)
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
    @Environment(\.colorSchemeContrast) private var contrast
    let placeholder: String
    @Binding var text: String
    let onSubmit: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        let length = text.trimmingCharacters(in: .whitespacesAndNewlines).count
        let overLimit = length > 16
        let shape = RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
        HStack(spacing: 6) {
            Image(systemName: "plus")
                .font(NotchType.captionSemibold)
                .foregroundStyle(NotchPalette.accent)
                .accessibilityHidden(true)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(NotchType.calloutRegular)
                .foregroundStyle(NotchPalette.textPrimary)
                .focused($isFocused)
                .iBeamCursor()
                .notchHelp("类别名称最多 16 字")
                .onSubmit { if !overLimit { onSubmit() } }
            if length > 12 {
                Text("\(length)/16")
                    .font(NotchType.captionMono)
                    .foregroundStyle(overLimit ? NotchPalette.danger : NotchPalette.textSecondary)
                    .fixedSize()
                    .accessibilityLabel(overLimit ? "类别名称超过 16 字" : "已输入 \(length) 字")
            }
        }
        .padding(.horizontal, NotchSpace.xs)
        .frame(height: NotchTheme.controlHeight)
        .background(NotchPalette.inset, in: shape)
        .overlay(
            shape.strokeBorder(overLimit ? NotchPalette.danger : isFocused ? NotchPalette.focusColor(for: contrast) : NotchPalette.borderHairline, lineWidth: 1)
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
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 2) {
                        optionRow(id: "__none__", title: "未分类", isSelected: selectedCategory == nil) { onChoose(nil) }
                        if !categories.isEmpty {
                            Rectangle().fill(NotchPalette.separatorColor(for: contrast)).frame(height: 0.5)
                                .padding(.vertical, 2).padding(.horizontal, NotchSpace.xxs)
                        }
                        ForEach(categories, id: \.self) { name in
                            optionRow(id: name, title: name, isSelected: selectedCategory == name) { onChoose(name) }
                                .id(name)
                        }
                    }
                }
                .notchScroll()
                .onAppear {
                    if let selectedCategory { proxy.scrollTo(selectedCategory) }
                }
            }
            .frame(maxHeight: 196)

            Rectangle().fill(NotchPalette.separatorColor(for: contrast)).frame(height: 0.5)

            CategoryInlineCreatorField(placeholder: "新建类别并应用", text: $newName) {
                guard let created = store.addCategory(newName, scope: scope) else { return }
                newName = ""
                onChoose(created)
            }
        }
        .modifier(EditorPopoverChrome(width: 234, padding: NotchSpace.xs))
    }

    private func optionRow(id: String, title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        let hovered = hoveredID == id
        return Button(action: action) {
            HStack(spacing: NotchSpace.xs) {
                Text(title)
                    .font(isSelected ? NotchType.calloutSemibold : NotchType.calloutRegular)
                    .foregroundStyle(isSelected ? NotchPalette.actionText : NotchPalette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: NotchSpace.xxs)
                Image(systemName: "checkmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(NotchPalette.accent)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(.horizontal, NotchSpace.xs)
            .frame(height: NotchTheme.controlHeight)
            .notchSelectionRow(selected: isSelected, hovered: hovered)
        }
        .buttonStyle(.plain)
        .notchFocusRing(radius: 14)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .notchHelp(title)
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
    @ViewState private var hoveredSummary: String?
    @FocusState private var isRenameFocused: Bool

    var body: some View {
        let categories = store.categories(for: scope)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(scope == .recording ? "录音类别" : "笔记类别")
                    .font(NotchType.calloutSemibold)
                    .foregroundStyle(NotchPalette.textPrimary)
                Spacer()
                Text("\(categories.count) 个")
                    .font(NotchType.captionMono)
                    .foregroundStyle(NotchPalette.popoverMetadata)
            }
            .padding(.horizontal, NotchSpace.xxs)

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 2) {
                        summaryRow(title: "全部", count: store.itemCount(inCategory: nil, scope: scope), isSelected: selection == .all) {
                            selection = .all
                            onDismiss()
                        }
                        .id(CategoryFilterSelection.all)
                        ForEach(categories, id: \.self) { name in
                            managedCategoryRow(name).id(CategoryFilterSelection.named(name))
                        }
                        summaryRow(title: "未分类", count: store.itemCount(inCategory: "", scope: scope), isSelected: selection == .unassigned) {
                            selection = .unassigned
                            onDismiss()
                        }
                        .id(CategoryFilterSelection.unassigned)
                    }
                }
                .notchScroll()
                .onAppear { proxy.scrollTo(selection) }
                .onChange(of: categories) { previous, current in
                    guard current.count > previous.count else { return }
                    let known = Set(previous)
                    if let added = current.first(where: { !known.contains($0) }) {
                        proxy.scrollTo(CategoryFilterSelection.named(added))
                    }
                }
            }
            .frame(maxHeight: 204)

            Rectangle().fill(NotchPalette.separatorColor(for: contrast)).frame(height: 0.5)

            CategoryInlineCreatorField(placeholder: "新建类别，回车添加", text: $newCategoryName) {
                if store.addCategory(newCategoryName, scope: scope) != nil { newCategoryName = "" }
            }
        }
        .modifier(EditorPopoverChrome(width: 268, padding: NotchSpace.xs))
    }

    private func summaryRow(title: String, count: Int, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: NotchSpace.xs) {
                Text(title)
                    .font(isSelected ? NotchType.calloutSemibold : NotchType.calloutRegular)
                    .foregroundStyle(isSelected ? NotchPalette.actionText : NotchPalette.textPrimary)
                Spacer()
                Text("\(count)")
                    .font(NotchType.captionMono)
                    .foregroundStyle(NotchPalette.popoverMetadata)
                    .padding(.trailing, 60)
            }
            .padding(.horizontal, NotchSpace.xs)
            .frame(height: NotchTheme.controlHeight)
            .notchSelectionRow(selected: isSelected, hovered: hoveredSummary == title)
        }
        .buttonStyle(.plain)
        .notchFocusRing(radius: 14)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hoveredSummary = $0 ? title : (hoveredSummary == title ? nil : hoveredSummary) }
    }

    @ViewBuilder
    private func managedCategoryRow(_ category: String) -> some View {
        let isSelected = selection == .named(category)
        let hovered = hoveredName == category
        let count = store.itemCount(inCategory: category, scope: scope)

        if editingCategory == category {
            let issue = renameIssue(for: category)
            HStack(spacing: 4) {
                TextField("类别名称", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(NotchType.callout)
                    .foregroundStyle(NotchPalette.textPrimary)
                    .focused($isRenameFocused)
                    .iBeamCursor()
                    .onSubmit { commitRename(oldName: category) }
                    .onExitCommand { editingCategory = nil }
                if let issue {
                    Text(issue).font(NotchType.caption).foregroundStyle(NotchPalette.destructiveText).fixedSize()
                } else {
                    Button("确定") { commitRename(oldName: category) }
                        .buttonStyle(.plain)
                        .notchFocusRing(radius: NotchRadius.xs)
                        .font(NotchType.captionSemibold)
                        .foregroundStyle(NotchPalette.actionText)
                }
                NotchIconButton(systemName: "xmark", size: 22, helpText: "取消重命名") {
                    editingCategory = nil
                }
            }
            .padding(.horizontal, NotchSpace.xs)
            .frame(height: NotchTheme.controlHeight)
            .background(NotchPalette.inset, in: RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous).strokeBorder(issue == nil ? NotchPalette.focusColor(for: contrast) : NotchPalette.danger, lineWidth: 1))
        } else {
            HStack(spacing: 6) {
                Button {
                    selection = .named(category)
                    onDismiss()
                } label: {
                    HStack(spacing: 6) {
                        Text(category)
                            .font(isSelected ? NotchType.calloutSemibold : NotchType.calloutRegular)
                            .foregroundStyle(isSelected ? NotchPalette.actionText : NotchPalette.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .notchFocusRing(radius: NotchRadius.xs)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .notchHelp(category)

                Text("\(count)").font(NotchType.captionMono).foregroundStyle(NotchPalette.popoverMetadata)
                NotchIconButton(systemName: "pencil", size: 24, helpText: "重命名「\(category)」") {
                    renameDraft = category
                    editingCategory = category
                    DispatchQueue.main.async { isRenameFocused = true }
                }
                NotchIconButton(systemName: "trash", tint: hovered ? NotchPalette.danger : NotchPalette.popoverMetadata,
                                size: 24, helpText: "删除「\(category)」，保留内容") {
                    if selection == .named(category) { selection = .all }
                    store.deleteCategory(category, scope: scope)
                }
            }
            .padding(.horizontal, NotchSpace.xs)
            .frame(height: NotchTheme.controlHeight)
            .notchSelectionRow(selected: isSelected, hovered: hovered)
            .onHover { hoveredName = $0 ? category : (hoveredName == category ? nil : hoveredName) }
        }
    }

    private func renameIssue(for oldName: String) -> String? {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "请输入名称" }
        if trimmed.count > 16 { return "最多 16 字" }
        guard let name = ContentCategoryScope.normalizedCategoryName(trimmed) else { return "系统保留名称" }
        if oldName != name && store.categories(for: scope).contains(name) { return "名称已存在" }
        return nil
    }

    private func commitRename(oldName: String) {
        guard renameIssue(for: oldName) == nil else {
            isRenameFocused = true
            return
        }
        guard let renamed = store.renameCategory(from: oldName, to: renameDraft, scope: scope) else {
            isRenameFocused = true
            return
        }
        if selection == .named(oldName) { selection = .named(renamed) }
        editingCategory = nil
    }
}
