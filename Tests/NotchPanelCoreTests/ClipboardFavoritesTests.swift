import Foundation
import NotchPanelCore
@testable import NotchPanelUI
import Testing

@Suite("剪贴板收藏") @MainActor
struct ClipboardFavoritesTests {
    @Test("旧数据未收藏，备注独立可搜，不会拼入原文")
    func legacyAndSearch() throws {
        let old = ClipboardItem(kind: .text, textContent: "hello\nWorld", sourceAppName: "Safari", isPinned: true)
        let data = try JSONEncoder().encode(old)
        #expect(!String(decoding: data, as: UTF8.self).contains("favoriteNote"))
        var item = try JSONDecoder().decode(ClipboardItem.self, from: data)
        #expect(!item.isFavorite && item.isPinned)
        item.favoriteNote = "测试 Brand A"
        #expect(item.matchesClipboardSearch("brand"))
        #expect(item.matchesClipboardSearch("测试"))
        #expect(item.matchesClipboardSearch("safari"))
        #expect(item.matchesClipboardSearch("world"))
        #expect(item.textContent == old.textContent)
        #expect(item.previewTitle == old.previewTitle)
        #expect(try JSONDecoder().decode(ClipboardItem.self, from: JSONEncoder().encode(item)) == item)
    }

    @Test("收藏与置顶不重复计数，普通历史仍能保留设置的数量")
    func limits() {
        let both = ClipboardItem(kind: .text, createdAt: .distantPast, isPinned: true, favoriteNote: "双重")
        let favorite = ClipboardItem(kind: .image, createdAt: .distantPast, favoriteNote: "图片")
        let history = (0...200).map { ClipboardItem(kind: .text, textContent: "\($0)", createdAt: Date(timeIntervalSince1970: Double($0))) }
        let visible = ClipboardItem.recent(history + [favorite, both], limit: 200)
        #expect(visible.count == 202)
        #expect(visible.first == both)
        #expect(visible.last == favorite)
        #expect(visible.filter { !$0.isProtected }.count == 200)
        #expect(!visible.contains(history[0]))
    }

    @Test("添加、修改、清空备注、取消收藏、重新加载互不影响置顶和内容")
    func editAndClear() async throws {
        let app = AppStore(services: MockServiceContainer.makeDefault())
        defer { app.shutdown() }
        let original = ClipboardItem(kind: .text, textContent: "原文\n第二行")
        try await app.services.clipboardStore.save(original, maxItems: 100)
        await app.reloadClipboard()
        let id = original.id
        app.setClipboardFavorite(id: id, note: "")
        app.setClipboardFavorite(id: id, note: " 第一次 ")
        app.togglePinClipboardItem(id: id)
        app.setClipboardFavorite(id: id, note: "  第二次 🍀  ")
        app.togglePinClipboardItem(id: id)
        app.clearUnpinnedClipboard()
        await app.writes.drain()
        await app.reloadClipboard()
        let saved = try #require(app.clipboardItems.first { $0.id == id })
        #expect(saved.favoriteNote == "第二次 🍀")
        #expect(!saved.isPinned)
        #expect(saved.textContent == original.textContent)
        app.setClipboardFavorite(id: id, note: "   ")
        await app.writes.drain()
        await app.reloadClipboard()
        #expect(app.clipboardItems.first { $0.id == id }?.favoriteNote == "")
        app.setClipboardFavorite(id: id, note: nil)
        await app.writes.drain()
        await app.reloadClipboard()
        #expect(app.clipboardItems.first { $0.id == id } == original)
    }
}
