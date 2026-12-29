import AppKit
import SwiftUI

/// 工具栏属于编辑器，所有操作仍交回原 NSTextView 处理选区和撤销。
@MainActor
final class MarkdownTableToolbar: NSView {
    private let action: (MarkdownTableAction) -> Void
    private let grid = TableToolButton("tablecells", title: "行列操作", hint: "表格操作  ⇧⌘T")
    private let alignments: [(NSTextAlignment, TableToolButton)] = [
        (.left, TableToolButton("text.alignleft", title: "当前列左对齐")),
        (.center, TableToolButton("text.aligncenter", title: "当前列居中")),
        (.right, TableToolButton("text.alignright", title: "当前列右对齐")),
    ]
    private let trash = TableToolButton("trash", title: "删除表格", hint: "删除整张表格，需确认", destructive: true)
    private var isHeader = false
    private var columnCount = 1

    init(action: @escaping (MarkdownTableAction) -> Void) {
        self.action = action
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel("表格工具")
        for button in [grid] + alignments.map({ $0.1 }) + [trash] {
            button.target = self
            button.action = #selector(activate(_:))
            addSubview(button)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func update(alignment: NSTextAlignment, isHeader: Bool, columnCount: Int) {
        self.isHeader = isHeader
        self.columnCount = columnCount
        for (value, button) in alignments {
            button.current = value == alignment
        }
    }

    override func layout() {
        super.layout()
        let height = max(0, bounds.height - 2)
        grid.frame = CGRect(x: 2, y: 1, width: 26, height: height)
        for (index, pair) in alignments.enumerated() {
            pair.1.frame = CGRect(x: 36 + 26 * CGFloat(index), y: 1, width: 25, height: height)
        }
        trash.frame = CGRect(x: bounds.maxX - 28, y: 1, width: 26, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        NSColor(NotchPalette.surface2).setFill()
        shape.fill()
        NSColor(NotchPalette.borderStrong).setStroke()
        shape.stroke()
        NSColor(NotchPalette.borderStrong).setFill()
        NSBezierPath(rect: CGRect(x: 31, y: 6, width: 1, height: 12)).fill()
    }

    // 空白区域的点击不应穿透到表格正文并移动插入点。
    override func mouseDown(with event: NSEvent) {}

    private var canEdit: Bool {
        guard !isHiddenOrHasHiddenAncestor, let host = superview as? LiveMarkdownNSTextView,
              let editor = host.tableEditor?.field, host.isEditable else { return false }
        return editor.isEditable && !editor.hasMarkedText() && window?.firstResponder === editor
    }

    /// 不把原生按钮加入 Tab 循环，编辑器继续接收表格中的 Tab 和输入法事件。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard canEdit, event.modifierFlags.intersection([.command, .shift, .option, .control]) == [.command, .shift],
              event.charactersIgnoringModifiers?.lowercased() == "t" else {
            return super.performKeyEquivalent(with: event)
        }
        showMenu(from: grid, keyboard: true)
        return true
    }

    @objc private func activate(_ sender: TableToolButton) {
        guard canEdit else { return }
        if let (value, _) = alignments.first(where: { $0.1 === sender }) {
            action(.align(value))
        } else {
            showMenu(from: sender)
        }
    }

    private func showMenu(from button: TableToolButton, keyboard: Bool = false) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        @MainActor func add(_ title: String, _ command: MarkdownTableAction, enabled: Bool = true,
                            checked: Bool = false, to submenu: NSMenu? = nil) {
            let item = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = command
            item.isEnabled = enabled
            item.state = checked ? .on : .off
            (submenu ?? menu).addItem(item)
        }
        if button === trash {
            add("确认删除整张表格", .deleteTable)
        } else {
            add("在下方插入行", .insertRow)
            add("删除当前行", .deleteRow, enabled: !isHeader)
            menu.addItem(.separator())
            add("在右侧插入列", .insertColumn, enabled: columnCount < MarkdownTableLayout.columnLimit(for: bounds.width))
            add("删除当前列", .deleteColumn, enabled: columnCount > 1)
            if keyboard {
                menu.addItem(.separator())
                for (value, tool) in alignments {
                    add(tool.title, .align(value), checked: tool.current)
                }
                menu.addItem(.separator())
                let remove = NSMenuItem(title: "删除表格", action: nil, keyEquivalent: "")
                let confirm = NSMenu()
                add("确认删除整张表格", .deleteTable, to: confirm)
                remove.submenu = confirm
                menu.addItem(remove)
            }
        }
        // 让弹出菜单独占 Esc 和外点，离开菜单后立即恢复工作台的收起逻辑。
        NotchDropdownRegistry.activePanelCount += 1
        defer {
            NotchDropdownRegistry.activePanelCount -= 1
            button.refreshHover()
        }
        menu.popUp(positioning: nil, at: NSPoint(x: button.frame.minX, y: bounds.maxY + 2), in: self)
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard canEdit, let command = sender.representedObject as? MarkdownTableAction else { return }
        action(command)
    }
}

@MainActor
private final class TableToolButton: NSButton {
    private let destructive: Bool
    private var hovering = false { didSet { refresh() } }
    var current = false {
        didSet {
            guard current != oldValue else { return }
            setAccessibilitySelected(current)
            refresh()
        }
    }

    init(_ symbol: String, title: String, hint: String? = nil, destructive: Bool = false) {
        self.destructive = destructive
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        refusesFirstResponder = true
        imagePosition = .imageOnly
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11.5, weight: .medium))
        toolTip = hint ?? title
        setAccessibilityLabel(title)
        setAccessibilityHelp(hint)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func viewDidHide() {
        super.viewDidHide()
        hovering = false
    }

    func refreshHover() {
        guard let window, !isHiddenOrHasHiddenAncestor else { hovering = false; return }
        hovering = visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    private func refresh() {
        if current {
            contentTintColor = NSColor(NotchPalette.accent)
        } else if hovering {
            contentTintColor = NSColor(destructive ? NotchPalette.danger : NotchPalette.textPrimary)
        } else {
            contentTintColor = NSColor(NotchPalette.textSecondary)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if current || hovering || isHighlighted {
            let fill = current ? (hovering ? NotchPalette.selectedTintHover : NotchPalette.selectedTint)
                : (isHighlighted ? NotchPalette.pressedOverlay : NotchPalette.hoverOverlay)
            NSColor(fill).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1), xRadius: 4, yRadius: 4).fill()
        }
        super.draw(dirtyRect)
    }
}
