import Foundation
import NotchPanelCore
@testable import NotchPanelUI
import Testing

@MainActor
@Suite("CategoryTests")
struct CategoryTests {
    @Test("录音与笔记维护各自独立预设类别，并兼容合并历史条目的已有类别")
    func independentPresetsAndLegacyMerge() async {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        await store.bootstrap()

        #expect(store.recordingCategories.contains("会议"))
        #expect(store.recordingCategories.contains("评审"))
        #expect(store.noteCategories.contains("工作"))
        #expect(store.noteCategories.contains("产品"))
        // 录音默认列表不应混入笔记专属预设「学习」
        #expect(!store.settings.categories.recordingCategories.contains("学习"))
        #expect(!store.settings.categories.noteCategories.contains("灵感"))

        // Mock 数据中历史录音的「技术评审」自动并入录音展示清单
        #expect(store.recordingCategories.contains("技术评审"))
        store.shutdown()
    }

    @Test("支持新建并持久化空类别，重命名同步条目，删除类别保留内容回落未分类")
    func emptyCategoryLifecycleRenameAndSafeDelete() async throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        await store.bootstrap()

        let created = store.addCategory("客户访谈", scope: .recording)
        #expect(created == "客户访谈")
        #expect(store.recordingCategories.contains("客户访谈"))
        #expect(store.itemCount(inCategory: "客户访谈", scope: .recording) == 0)

        let rec = try #require(store.recordings.first)
        store.assignRecordingCategory(id: rec.id, category: "客户访谈")
        #expect(store.itemCount(inCategory: "客户访谈", scope: .recording) == 1)

        let renamed = store.renameCategory(from: "客户访谈", to: "深度访谈", scope: .recording)
        #expect(renamed == "深度访谈")
        #expect(!store.recordingCategories.contains("客户访谈"))
        #expect(store.recordings.first(where: { $0.id == rec.id })?.groupName == "深度访谈")

        store.deleteCategory("深度访谈", scope: .recording)
        #expect(!store.recordingCategories.contains("深度访谈"))
        let remaining = try #require(store.recordings.first(where: { $0.id == rec.id }))
        #expect(ContentCategoryScope.isUnassigned(remaining.groupName))

        // 选中类别下新建笔记自动归入该类
        store.createNote(inCategory: "产品")
        let newestNote = try #require(store.notes.first)
        #expect(newestNote.groupName == "产品")

        store.shutdown()
    }

    @Test("旧版 settings.json 无 categories 字段时平滑向后兼容解码")
    func backwardCompatibleSettingsDecoding() throws {
        let legacyJSON = #"{"defaultTab":"todo","dataDirectoryPath":"/tmp/np"}"#
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.categories.recordingCategories == ContentCategoryScope.recording.presetCategories)
        #expect(decoded.categories.noteCategories == ContentCategoryScope.note.presetCategories)
    }
}
