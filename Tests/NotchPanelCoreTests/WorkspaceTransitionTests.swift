import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import Observation
import SwiftUI
import Testing

@MainActor
@Suite("WorkspaceTransitionTests")
struct WorkspaceTransitionTests {
    @Observable
    fileprivate final class Page {
        var index = 0
    }

    private struct PageMarker: View {
        let page: Page
        let axis: Axis

        var body: some View {
            VStack(spacing: 0) {
                Color.clear.frame(height: CGFloat(page.index) * 24 + 4)
                Color.white.frame(height: 16)
                Spacer(minLength: 0)
            }
            .notchPageChange(id: page.index, index: page.index, axis: axis)
            .background(Color.black)
        }
    }

    @Test("连续换页时，旧页与新页不能同时显示", arguments: [Axis.horizontal, .vertical])
    func pageHandoff(axis: Axis) throws {
        // 每一页在不同高度显示白条。读取离屏宿主当前帧，无须截屏权限、窗口上屏或固定帧率。
        let page = Page()
        let host = NSHostingView(rootView: PageMarker(page: page, axis: axis))
        host.sizingOptions = []
        host.frame = NSRect(x: 0, y: 0, width: 100, height: 72)
        let panel = NSPanel(contentRect: host.bounds, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.contentView = host

        for target in [0, 2, 1, 0, 1, 2, 0] {
            page.index = target
            host.layoutSubtreeIfNeeded()
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            var visible: [Int] = []
            for row in 0..<3 {
                let y = (2 * row + 1) * image.pixelsHigh / 6
                let color = try #require(image.colorAt(x: image.pixelsWide / 2, y: y)?.usingColorSpace(.sRGB))
                if color.greenComponent > 0.3 { visible.append(row) }
            }
            #expect(visible == [target])
        }
    }

    private func descendants(of view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { descendants(of: $0) }
    }

    private func root(_ store: AppStore, width: Int, height: Int) -> WorkspaceRootView {
        let geometry = NotchGeometrySnapshot.calculate(
            screenFrame: CGRect(x: 0, y: 0, width: width + 24, height: height + 12),
            auxiliaryTopLeft: nil, auxiliaryTopRight: nil
        )
        let frame = geometry.workspacePanelFrame(width: 840, height: 468)
        return WorkspaceRootView(store: store, geometry: geometry, panelFrame: frame)
    }

    private func mount(_ store: AppStore, width: Int = 840, height: Int = 468)
        -> (NSPanel, NSHostingView<WorkspaceRootView>) {
        let host = NSHostingView(rootView: root(store, width: width, height: height))
        host.sizingOptions = []
        let panel = NSPanel(contentRect: host.rootView.panelFrame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        return (panel, host)
    }

    @Test("剪贴板只接管空闲窗口的网格键，搜索框仅允许未组词时下移")
    func clipboardGridKeys() throws {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 100),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let segment = NSSegmentedControl(labels: ["全部", "文本"], trackingMode: .selectOne, target: nil, action: nil)
        let search = NSTextField(frame: NSRect(x: 0, y: 40, width: 240, height: 24))
        panel.contentView?.addSubview(segment)
        panel.contentView?.addSubview(search)
        let keys: [UInt16] = [123, 124, 125, 126, 36, 76, 49]
        func accepted(searching: Bool) -> [UInt16] {
            keys.filter { ClipboardWorkspaceView.acceptsGridKey($0, in: panel, searching: searching) }
        }
        #expect(accepted(searching: false) == keys)
        try #require(panel.makeFirstResponder(segment))
        try #require(panel.firstResponder === segment)
        #expect(accepted(searching: false).isEmpty)
        #expect(accepted(searching: true).isEmpty)
        try #require(panel.makeFirstResponder(search))
        let editor = try #require(search.currentEditor() as? NSTextView)
        #expect(accepted(searching: false).isEmpty)
        #expect(accepted(searching: true) == [125])
        editor.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0),
                             replacementRange: NSRange(location: 0, length: 0))
        try #require(editor.hasMarkedText())
        #expect(accepted(searching: true).isEmpty)
        editor.unmarkText()
        try #require(panel.makeFirstResponder(nil))
        #expect(accepted(searching: false) == keys)
    }

    @Test("跨屏时纵向找回 API 模型名、横向找回右侧待办，文字和光标不变",
          arguments: [WorkspaceTab.settings, .todo])
    func revealEditingField(tab: WorkspaceTab) throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        store.settings.naming.enabled = true
        store.settings.naming.model = "sample-model"
        store.namingExpanded = tab == .settings
        store.selectedTab = tab
        store.isWorkspaceExpanded = true
        store.openAudioSettings = tab == .settings
        let (panel, host) = mount(store)
        defer { panel.close() }
        let fields = descendants(of: host).compactMap { $0 as? NSTextField }
        let field: NSTextField
        if tab == .settings {
            field = try #require(fields.first { $0.isEditable && $0.stringValue == "sample-model" })
        } else {
            field = try #require(fields.filter(\.isEditable).max {
                $0.convert($0.bounds, to: host).midX < $1.convert($1.bounds, to: host).midX
            })
        }
        try #require(panel.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("test-", replacementRange: NSRange(location: 0, length: 0))
        let caret = editor.selectedRange()
        for (width, height) in [(540, 365), (420, 468), (610, 350), (840, 468)] {
            host.rootView = root(store, width: width, height: height)
            panel.setContentSize(host.rootView.panelFrame.size)
            host.layoutSubtreeIfNeeded()
            WorkspacePanelController.revealFocusedField(in: panel)
            host.layoutSubtreeIfNeeded()
            #expect(panel.firstResponder === editor)
            #expect(field.currentEditor() === editor)
            #expect(field.stringValue == (tab == .settings ? "test-sample-model" : "test-"))
            #expect(editor.selectedRange() == caret)
            #expect(!editor.bounds.isEmpty)
            #expect(editor.visibleRect.contains(editor.bounds.insetBy(dx: 0.5, dy: 0.5)))
            #expect(field.visibleRect.contains(field.bounds.insetBy(dx: 0.5, dy: 0.5)))
        }
    }

    @Test("切页后四个待办输入框各自保留草稿，未提交的内容不落入待办列表")
    func switchWithDrafts() throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        store.selectedTab = .todo
        store.isWorkspaceExpanded = true
        let (panel, host) = mount(store)
        defer { panel.close() }
        func composers() -> [NSTextField] {
            descendants(of: host).compactMap { $0 as? NSTextField }.filter(\.isEditable)
        }

        let fields = composers()
        try #require(fields.count == 4)
        let expected = fields.indices.map { "未提交的草稿 \($0)" }
        let original = store.todoBoard.items
        for (field, draft) in zip(fields, expected) {
            try #require(panel.makeFirstResponder(field))
            let editor = try #require(field.currentEditor() as? NSTextView)
            editor.insertText(draft, replacementRange: NSRange(location: 0, length: 0))
        }
        try #require(composers().map(\.stringValue) == expected)
        for tab in [WorkspaceTab.recordings, .notes, .clipboard, .settings] {
            store.selectedTab = tab
            host.layoutSubtreeIfNeeded()
            store.selectedTab = .todo
            host.layoutSubtreeIfNeeded()
            #expect(composers().map(\.stringValue) == expected)
            #expect(store.todoBoard.items == original)
        }
    }

    @Test("默认截止跟随日期，手选时间和无截止保留到主动提交，草稿不跨实例")
    func draftDeadline() throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let first = try #require(store.todoDrafts[.p0])
        let second = try #require(store.todoDrafts[.p1])
        let next = try #require(Calendar.current.date(byAdding: .day, value: 2, to: Date()))
        let manual = next.addingTimeInterval(60)
        let expected = TodoItem.defaultDeadline(from: next)
        first.refreshDefault(at: next)
        #expect(first.deadline == expected)
        first.chooseDeadline(nil)
        second.chooseDeadline(manual)
        for draft in [first, second] { draft.refreshDefault(at: next) }
        #expect(first.deadline == nil && second.deadline == manual)

        var added: [String] = []
        first.text = "  "
        first.submit(at: next) { _, _ in Issue.record("空白草稿不应创建待办") }
        #expect(first.hasCustomDeadline && first.deadline == nil)
        first.text = " 待确认 "
        second.text = "保留另一格"
        first.submit(at: next) { text, deadline in
            added.append(text)
            #expect(deadline == nil)
        }
        #expect(added == ["待确认"])
        #expect(first.text.isEmpty && !first.hasCustomDeadline && first.deadline == expected)
        #expect(second.text == "保留另一格" && second.deadline == manual)
        let fresh = AppStore(services: MockServiceContainer.makeDefault())
        defer { fresh.shutdown() }
        #expect(fresh.todoDrafts[.p1]?.text == "")
    }

    @Test("工作台跨屏往返经过宽高阈值，未提交的待办草稿和编辑光标不丢失")
    func moveTodoDraft() throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        store.selectedTab = .todo
        store.isWorkspaceExpanded = true
        let (panel, host) = mount(store)
        defer { panel.close() }
        func draftField() -> NSTextField? {
            descendants(of: host).compactMap { $0 as? NSTextField }.first { $0.isEditable }
        }

        let items = store.todoBoard.items
        let sizes = [(720, 400), (610, 350), (609, 350), (610, 350),
                     (610, 340), (610, 339), (610, 340),
                     (610, 298), (610, 297), (610, 298), (840, 468)]
        for (width, height) in sizes {
            let field = try #require(draftField())
            try #require(panel.makeFirstResponder(field))
            let editor = try #require(field.currentEditor() as? NSTextView)
            let draft = "待办草稿 \(width)×\(height)"
            editor.insertText(draft, replacementRange: NSRange(location: 0, length: editor.textStorage?.length ?? 0))
            let caret = NSRange(location: 2, length: 0)
            editor.setSelectedRange(caret)
            try #require(field.stringValue == draft)

            host.rootView = root(store, width: width, height: height)
            panel.setContentSize(host.rootView.panelFrame.size)
            host.layoutSubtreeIfNeeded()
            #expect(host.bounds.size == host.rootView.panelFrame.size)
            #expect(draftField() === field, "\(draft)")
            #expect(draftField()?.stringValue == draft)
            #expect(panel.firstResponder === editor, "\(draft)")
            #expect(editor.selectedRange() == caret, "\(draft)")
        }
        #expect(store.todoBoard.items == items)
    }

    @Test("总结弹窗覆盖笔记时提交原组字、阻止误改，关闭后正文仍可编辑",
          arguments: [true, false])
    func protectUnderlyingEditor(composing: Bool) async throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let note = NoteItem(title: "测试笔记", content: "ABCD")
        let item = RecordingItem(title: "测试录音", relativeAudioPath: "sample.m4a", durationSeconds: 30,
                                 sourceMode: .microphone, transcript: "测试内容")
        store.notes = [note]
        store.selectedNoteID = note.id
        store.recordings = [item]
        store.selectedTab = .notes
        store.isWorkspaceExpanded = true
        let (panel, host) = mount(store)
        defer { panel.close() }
        let editor = try #require(descendants(of: host).compactMap { $0 as? LiveMarkdownNSTextView }.first)
        try #require(panel.makeFirstResponder(editor))
        let range = NSRange(location: 2, length: 0)
        if composing {
            editor.setMarkedText("语", selectedRange: NSRange(location: 1, length: 0), replacementRange: range)
            try #require(editor.hasMarkedText())
        } else {
            editor.insertText("语", replacementRange: range)
        }
        let expected = "AB语CD"
        try #require(editor.string == expected)
        let caret = editor.selectedRange()
        store.openRecordingSummarySheet(for: item.id)
        host.layoutSubtreeIfNeeded()
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        #expect(!editor.isEditable && !editor.hasMarkedText())
        #expect(panel.firstResponder !== editor)
        editor.insertText("不应写入", replacementRange: range)
        #expect(editor.string == expected)
        #expect(store.notes.first?.content == expected)

        store.closeRecordingSummarySheet()
        host.layoutSubtreeIfNeeded()
        #expect(editor.selectedRange() == caret)
        try #require(editor.isEditable && panel.makeFirstResponder(editor))
        editor.insertText("可用", replacementRange: NSRange(location: 5, length: 0))
        #expect(store.notes.first?.content == expected + "可用")
    }

    @Test("内嵌提醒显示与隐藏保留焦点和输入，关闭弹窗时立即释放编辑器",
          arguments: [WorkspaceTab.recordings, .settings, .clipboard], [610, 680, 720, 840])
    func editorLifetime(tab: WorkspaceTab, width: Int) throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let item = RecordingItem(title: "焦点测试", relativeAudioPath: "sample.m4a", durationSeconds: 20,
                                 sourceMode: .microphone, transcript: "检查关闭弹窗后的输入焦点。")
        store.recordings = [item]
        store.selectedRecordingID = item.id
        store.selectedTab = tab
        store.isWorkspaceExpanded = true
        store.openAudioSettings = tab == .settings
        let (panel, host) = mount(store, width: width, height: width == 840 ? 468 : 400)
        defer { panel.close() }

        let configuring = tab == .settings
        if configuring { store.namingExpanded = true }
        if tab == .recordings {
            store.openRecordingSummarySheet(for: item.id)
        }
        host.layoutSubtreeIfNeeded()
        let views = descendants(of: host)
        let editor: NSTextView
        if tab != .recordings {
            let fields = views.compactMap { $0 as? NSTextField }
            let field = try #require(fields.first { $0.isEditable && !($0 is NSSecureTextField) })
            try #require(panel.makeFirstResponder(field))
            editor = try #require(field.currentEditor() as? NSTextView)
        } else {
            let prompts = views.compactMap { $0 as? NSTextView }
            editor = try #require(prompts.first { !$0.isFieldEditor })
            try #require(panel.makeFirstResponder(editor))
        }
        try #require(panel.firstResponder === editor)
        editor.insertText("Q", replacementRange: NSRange(location: 0, length: 0))
        let text = editor.string
        let caret = editor.selectedRange()
        try #require(text.hasPrefix("Q"))

        // 只改变模拟界面状态，无需启动录音、访问剪贴板或请求网络。
        func checkEditor(aboveReminder: Bool) throws {
            try #require(panel.firstResponder === editor)
            try #require(editor.window === panel)
            #expect(editor.string == text)
            #expect(editor.selectedRange() == caret)
            let rect = editor.convert(editor.visibleRect, to: nil)
            #expect(!rect.isEmpty)
            if aboveReminder { #expect(rect.minY >= TodoReminderToastView.inlineHeight) }
        }
        for paused in [false, true] {
            store.isRecording = true
            store.isRecordingPaused = paused
            store.recordingElapsed = paused ? 360_000 : 59
            store.triggerPreviewReminder()
            let reminder = try #require(store.activeReminder)
            store.inlineReminderID = reminder.id
            host.layoutSubtreeIfNeeded()
            if configuring { WorkspacePanelController.revealFocusedField(in: panel) }
            try checkEditor(aboveReminder: true)
        }
        store.dismissActiveReminder()
        store.inlineReminderID = nil
        store.isRecording = false
        store.isRecordingPaused = false
        host.layoutSubtreeIfNeeded()
        try checkEditor(aboveReminder: false)

        if tab == .clipboard || configuring {
            store.selectedTab = .todo
        } else {
            store.closeRecordingSummarySheet()
        }
        host.layoutSubtreeIfNeeded()
        #expect(panel.firstResponder !== editor)
        #expect(editor.window == nil)
    }

    @Test("转写与命名配置直接在同一设置页，三种形态的输入框均在内容宽度内",
          arguments: ["qwen", "doubao", "custom"], [610, 840])
    func inlineCloudFields(service: String, width: Int) async throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        store.openAudioSettings = true
        store.selectedTab = .settings
        store.isWorkspaceExpanded = true
        if service == "doubao" { store.settings.asr.provider = .doubao }
        if service == "custom" {
            let profile = ASRProfile(name: "团队转写", endpoint: "wss://audio.example.com/realtime", model: "asr-team")
            store.settings.asr.profiles = [profile]
            store.settings.asr.profileID = profile.id
        }
        store.configuredASRAccounts.insert(store.settings.asr.keyAccount)
        store.hasNamingKey = true
        let (panel, host) = mount(store, width: width, height: 468)
        defer { panel.close() }
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        func capture(_ prefix: String) throws {
            guard let dir = ProcessInfo.processInfo.environment["NOTCH_PANEL_MOCK_LAYOUT_DIR"] else { return }
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            try image.representation(using: .png, properties: [:])?.write(
                to: URL(fileURLWithPath: dir).appendingPathComponent("\(prefix)\(service)-\(width).png"))
        }
        let initial = descendants(of: host).compactMap { $0 as? NSTextField }.filter(\.isEditable)
        #expect(initial.isEmpty)
        try capture("compact-")
        store.transcriptionExpanded = true
        store.namingExpanded = true
        host.layoutSubtreeIfNeeded()
        let fields = descendants(of: host).compactMap { $0 as? NSTextField }.filter(\.isEditable)
        let secrets = fields.compactMap { $0 as? NSSecureTextField }
        #expect(secrets.count == 2)
        #expect(secrets.allSatisfy { $0.stringValue.isEmpty })
        #expect(Set(secrets.map { $0.convert($0.bounds, to: host).minX }).count == 1)
        #expect(fields.contains { $0.stringValue == "deepseek-chat" })
        for field in fields {
            let rect = field.convert(field.bounds, to: host)
            #expect(rect.minX > 160 && rect.maxX <= host.bounds.maxX)
            #expect(rect.width >= 100)
        }
        try capture("")
        store.transcriptionExpanded = false
        host.layoutSubtreeIfNeeded()
        let remaining = descendants(of: host).compactMap { $0 as? NSSecureTextField }
        #expect(remaining.count == 1)
        #expect(remaining.first === secrets.min { $0.convert($0.bounds, to: nil).midY < $1.convert($1.bounds, to: nil).midY })
    }

    @Test("工作台未展开时停止观察，控制器无需等待下一次状态变化即可释放")
    func releaseWithoutAnotherChange() async {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let bars = NotchWindowController(store: store)
        var panel: WorkspacePanelController? = WorkspacePanelController(store: store, notchController: bars)
        let wasReleased = { [weak panel] in panel == nil }
        #expect(!wasReleased())
        panel?.start()
        await Task.yield()
        panel?.stop()
        panel = nil
        #expect(wasReleased())
    }
}
