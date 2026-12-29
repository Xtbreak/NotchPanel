import AppKit
import NotchPanelCore
import Observation

@MainActor
@Observable
final class NoteFileSession {
    let root: URL
    let io = NoteFileIO()
    let watcher = NoteFileWatcher()
    var failed = Set<UUID>()
    @ObservationIgnored var urls: [UUID: URL] = [:]
    @ObservationIgnored var started = false

    init(root: URL) { self.root = root }
}

extension AppStore {
    /// 现有笔记和以后生成的录音总结使用同一条保存路径。模拟服务不接触真实数据目录。
    func startNoteFiles() {
        guard let files = noteFiles, !files.started, acceptsEdits else { return }
        files.started = true
        for note in notes { enqueueFileSync(note.id) }
        watchNoteFiles()
    }

    func stopNoteFiles() {
        noteFiles?.started = false
        noteFiles?.watcher.stop()
    }

    func selectedNoteFileChanged() {
        guard noteFiles?.started == true, acceptsEdits else { return }
        watchNoteFiles()
        if let id = selectedNoteID { enqueueFileSync(id) }
    }

    private func watchNoteFiles() {
        guard let files = noteFiles, files.started, acceptsEdits else { return }
        let directory = files.root.appendingPathComponent("NoteFiles", isDirectory: true)
        let selected = selectedNoteID.flatMap { files.urls[$0] }
        files.watcher.watch(directory: directory, selected: selected) { [weak self] in
            guard let self, self.acceptsEdits, let files = self.noteFiles, files.started else { return }
            let known = files.urls
            Task { @MainActor [weak self] in
                let modified = await files.io.modified(known)
                guard let self, self.acceptsEdits, files.started else { return }
                for id in modified where files.urls[id] == known[id] { self.enqueueFileSync(id) }
            }
        }
    }

    /// 文件系统通知与用户输入共用数据库写入队列，旧快照不能盖掉正在编辑的新草稿。
    @discardableResult
    private func enqueueFileSync(_ id: UUID) -> Task<Bool, Never> {
        writes.enqueue { [self] in
            guard let note = notes.first(where: { $0.id == id }),
                  noteSaveTasks[id] == nil else { return false }
            return await syncNoteFile(note)
        }
    }

    @discardableResult
    func syncNoteFile(_ item: NoteItem) async -> Bool {
        guard let files = noteFiles else { return true }
        guard notes.contains(item) else { return false }
        do {
            let sync = try await files.io.synchronize(item, root: files.root)
            files.urls[item.id] = sync.url
            if item.id == selectedNoteID { watchNoteFiles() }
            if let external = sync.incoming {
                guard acceptsEdits, let index = notes.firstIndex(of: item), noteSaveTasks[item.id] == nil else {
                    return false
                }
                // 输入法候选仍在原生视图内，等提交或取消后再合并。
                if item.id == selectedNoteID, let editor = NSApp?.keyWindow?.firstResponder as? NSTextView,
                   editor.hasMarkedText() {
                    return false
                }
                notes[index].content = external
                notes[index].updatedAt = Date()
                persistNote(notes[index])
            }
            if sync.keptBoth { showNotice("两边都有修改，原文件已保留，当前笔记已另存") }
            files.failed.remove(item.id)
            return true
        } catch {
            if files.failed.insert(item.id).inserted {
                showNotice("Markdown 同步失败，笔记仍保留在本地库中")
            }
            return false
        }
    }

    func finishNoteFileDeletion(_ id: UUID) async {
        guard let files = noteFiles else { return }
        files.urls[id] = nil
        files.failed.remove(id)
        do { try await files.io.removeManagedFile(id: id, root: files.root) }
        catch { showNotice("笔记已移除，原 Markdown 文件仍保留") }
    }

    /// 先排空该笔记的延迟写入，再定位到最终文件名。绝不调用默认编辑器。
    func noteURLForFinder(id: UUID) async -> URL? {
        guard acceptsEdits, let files = noteFiles, notes.contains(where: { $0.id == id }) else { return nil }
        flushPendingNoteSaves()
        guard await enqueueFileSync(id).value else { return nil }
        await writes.drain()
        guard acceptsEdits, notes.contains(where: { $0.id == id }), !files.failed.contains(id) else { return nil }
        return files.urls[id]
    }

    func revealNoteInFinder(id: UUID) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let url = await self.noteURLForFinder(id: id) else {
                self.showNotice("无法定位笔记文件，请检查文件夹权限后重试")
                return
            }
            guard self.selectedNoteID == id, self.selectedTab == .notes else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
