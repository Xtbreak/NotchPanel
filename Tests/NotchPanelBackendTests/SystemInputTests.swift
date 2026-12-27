import AppKit
import NotchPanelCore
@testable import NotchPanelBackend
import Testing

private extension FnGestureRecognizer {
    mutating func down(_ time: Double) {
        _ = flagsChanged(keyCode: 63, flags: 0x800000, time: time, keyCount: 0)
    }

    mutating func up(_ time: Double, count: Int = 0) -> Bool {
        flagsChanged(keyCode: 63, flags: 0, time: time, keyCount: count)
    }

    mutating func click(_ start: Double, _ end: Double) -> Bool {
        down(start)
        return up(end)
    }
}

@MainActor private final class Board: PasteboardReading, PasteSynthesizing {
    var changeCount = 0
    var types = Set<String>()
    var sourceAppName: String? = "测试来源"
    var content: PasteContent?
    var reads = 0
    var calls: [String] = []

    func readContent() -> PasteContent? {
        reads += 1
        return content
    }

    func copy(_ value: PasteContent) {
        changeCount += 1
        content = value
    }

    func write(_ content: PasteContent) -> Int {
        calls.append("write")
        copy(content)
        return changeCount
    }

    func activate(_ pid: pid_t) { calls.append("activate \(pid)") }
    func sendCommandV(target: pid_t, changeCount: Int) {
        calls.append("paste \(target) \(changeCount)")
    }
}

private actor DelayedClipboardStore: ClipboardStoreProtocol {
    nonisolated let entered = AsyncStream<Void>.makeStream()
    private(set) var completed = false

    func save(_ item: ClipboardItem, maxItems: Int) async throws {
        entered.continuation.yield(())
        try await Task.sleep(for: .milliseconds(120))
        completed = true
    }

    func loadRecent(limit: Int) -> [ClipboardItem] { [] }
    func delete(id: UUID) {}
    func clearAll() {}
    nonisolated func imageFileURL(for relativePath: String) -> URL { FileManager.default.temporaryDirectory }
}

@Suite("SystemInputTests")
struct SystemInputTests {
    @Test func singleTimingAndReset() {
        var fn = FnGestureRecognizer(mode: .single)
        #expect(fn.flagsChanged(keyCode: 62, flags: 0x800000, time: 0, keyCount: 0) == false)
        #expect(fn.up(0.05) == false)
        #expect(fn.click(0.1, 0.09) == false)
        #expect(fn.click(1, 1.351) == false)
        #expect(fn.click(2, 2.35) == true)
        #expect(fn.click(2.849, 2.9) == false)
        #expect(fn.click(3, 3) == true)
        fn.reset()
        #expect(fn.click(3.1, 3.2) == true)
    }

    @Test func doubleReleaseWindow() {
        var fn = FnGestureRecognizer(mode: .double)
        #expect(fn.click(0, 0.05) == false)
        #expect(fn.click(0.4, 0.5) == true)
        fn.reset()
        #expect(fn.click(0, 0.05) == false)
        #expect(fn.click(0.4, 0.501) == false)
        #expect(fn.click(0.6, 0.65) == true)
    }

    @Test func cooldownAndEarlyPress() {
        var fn = FnGestureRecognizer(mode: .double)
        #expect(fn.click(0, 0.1) == false)
        #expect(fn.click(0.15, 0.2) == true)
        #expect(fn.click(0.499, 0.51) == false)
        #expect(fn.click(0.5, 0.55) == false)
        #expect(fn.click(0.6, 0.7) == true)
        #expect(fn.click(1, 1.05) == false)
        #expect(fn.click(1.1, 1.199) == false)
    }

    @Test func interruptions() {
        var fn = FnGestureRecognizer(mode: .single)
        for modifier: UInt64 in [0x20000, 0x40000, 0x80000, 0x100000] {
            fn.down(0)
            #expect(fn.flagsChanged(keyCode: 56, flags: modifier | 0x800000, time: 0.1, keyCount: 0) == false)
            #expect(fn.up(0.2) == false)
        }
        fn.down(1)
        #expect(fn.up(1.2, count: 1) == false)
        fn.down(2)
        fn.systemDefined(subtype: 8)
        #expect(fn.up(2.1) == false)
        fn.down(3)
        fn.systemDefined(subtype: 7)
        #expect(fn.up(3.1) == true)
    }

    @Test func comboMatching() {
        let binding = HotkeyBinding.combo(keyCode: 46, modifiers: 0x120000, displayLabel: "⌘⇧M")
        #expect(CGEventTapHotkeyService.matches(binding, code: 46, flags: 0x930008))
        #expect(!CGEventTapHotkeyService.matches(binding, code: 45, flags: 0x120000))
        #expect(!CGEventTapHotkeyService.matches(binding, code: 46, flags: 0x160000))
    }

    @Test func conflictsUsePhysicalBindingAndPreferSummon() {
        let resolve = CGEventTapHotkeyService.resolvedBindings
        let summon = HotkeyBinding.combo(keyCode: 46, modifiers: 0x120000, displayLabel: "⌘⇧M")
        let alias = HotkeyBinding.combo(keyCode: 46, modifiers: 0x930008, displayLabel: "other label")
        let different = HotkeyBinding.combo(keyCode: 46, modifiers: 0x160000, displayLabel: "⌘⇧M")
        #expect(resolve(summon, alias).map(\.1) == [.summonPanel])
        #expect(resolve(summon, different).map(\.1) == [.summonPanel, .toggleRecording])
        #expect(resolve(.fnDouble, .fnDouble).map(\.1) == [.summonPanel])
        #expect(resolve(.fnSingle, .fnSingle).map(\.1) == [.summonPanel])
        #expect(resolve(.fnSingle, .fnDouble).map(\.1) == [.summonPanel, .toggleRecording])
        #expect(resolve(nil, .fnSingle).map(\.1) == [.toggleRecording])
        #expect(resolve(nil, nil).isEmpty)
    }

    @MainActor private func fixture(
        _ body: @MainActor (Board, PasteboardMonitorService, SQLiteClipboardStore, URL) async throws -> Void
    ) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let board = Board()
        let store = SQLiteClipboardStore(database: try SQLiteDatabase(baseDir: root))
        let monitor = PasteboardMonitorService(store: store, baseDir: root, reader: board,
                                              executor: .init(synthesizer: board))
        try await body(board, monitor, store, root)
    }

    @MainActor @Test func privacyBeforeReadAndTextDeduplication() async throws {
        try await fixture { board, monitor, store, _ in
            for type in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                         "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"] {
                board.types = [type, "public.utf8-plain-text"]
                board.copy(.text("忽略"))
                await monitor.poll()
            }
            #expect(board.reads == 0)
            board.types = []
            board.copy(.text("正文"))
            await monitor.poll()
            await monitor.poll()
            #expect(board.reads == 1)
            board.copy(.text("正文"))
            await monitor.poll()
            let saved = try await store.loadRecent(limit: 10)
            #expect(saved.count == 1)
            let item = try #require(saved.first)
            #expect(item.sourceAppName == "测试来源")
            #expect(item.textContent == "正文")
            var stream = monitor.newItemStream.makeAsyncIterator()
            #expect(await stream.next() == item)
        }
    }

    @MainActor @Test(arguments: [false, true]) func copyAfterRemoval(clearAll: Bool) async throws {
        try await fixture { board, monitor, store, _ in
            board.copy(.text("重复复制"))
            await monitor.poll()
            let old = try #require(try await store.loadRecent(limit: 10).first)
            if clearAll {
                try await store.clearAll()
            } else {
                try await store.delete(id: old.id)
            }
            try await monitor.pasteItem(old, targetAppPID: nil)
            await monitor.poll()
            #expect(try await store.loadRecent(limit: 10).isEmpty)
            for _ in 0..<2 {
                board.copy(.text("重复复制"))
                await monitor.poll()
            }
            let current = try await store.loadRecent(limit: 10)
            #expect(current.map(\.textContent) == ["重复复制"])
            #expect(current.first?.id != old.id)
        }
    }

    @MainActor @Test func pasteOrderAndNoLoop() async throws {
        try await fixture { board, monitor, store, _ in
            let item = ClipboardItem(kind: .text, textContent: "历史")
            try await monitor.pasteItem(item, targetAppPID: 42)
            #expect(board.calls == ["write", "activate 42", "paste 42 1"])
            #expect(board.content == .text("历史"))
            await monitor.poll()
            #expect(try await store.loadRecent(limit: 10).isEmpty)
            board.copy(.text("历史"))
            await monitor.poll()
            #expect(try await store.loadRecent(limit: 10).count == 1)
            try await monitor.pasteItem(item, targetAppPID: nil)
            #expect(board.calls.last == "write")
        }
    }

    @MainActor @Test func stopWaitsForActiveSave() async {
        let board = Board()
        let store = DelayedClipboardStore()
        let monitor = PasteboardMonitorService(store: store, baseDir: FileManager.default.temporaryDirectory,
                                              reader: board, executor: .init(synthesizer: board))
        board.copy(.text("迁移前写入"))
        let pending = Task { await monitor.poll() }
        var entered = store.entered.stream.makeAsyncIterator()
        _ = await entered.next()
        await monitor.stop()
        #expect(await store.completed)
        await pending.value
    }

    @MainActor @Test func monitorLifecycle() async throws {
        try await fixture { board, monitor, store, _ in
            board.copy(.text("启动前"))
            await monitor.start(maxItems: 1)
            board.copy(.text("监听中"))
            for _ in 0..<40 {
                if try await !store.loadRecent(limit: 1).isEmpty { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            await monitor.stop()
            board.copy(.text("停止后"))
            try await Task.sleep(for: .milliseconds(600))
            #expect(board.reads == 1)
            let saved = try await store.loadRecent(limit: 2)
            #expect(saved.map(\.textContent) == ["监听中"])
        }
    }

    @MainActor @Test func imageRoundTrip() async throws {
        try await fixture { board, monitor, store, root in
            let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 2,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32))
            board.copy(.image(try #require(bitmap.tiffRepresentation)))
            await monitor.poll()
            let saved = try await store.loadRecent(limit: 10)
            let item = try #require(saved.first)
            #expect(item.kind == .image)
            #expect(item.imagePixelWidth == 3)
            #expect(item.imagePixelHeight == 2)
            #expect(item.sourceAppName == "测试来源")
            let path = "clipboard-images/\(item.id.uuidString).png"
            #expect(item.imageRelativePath == path)
            let data = try Data(contentsOf: root.appendingPathComponent(path))
            #expect(data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]))
            try await monitor.pasteItem(item, targetAppPID: 9)
            #expect(board.content == .image(data))
            await monitor.poll()
            #expect(try await store.loadRecent(limit: 10).count == 1)
        }
    }
}
