import Darwin
import Dispatch
import Foundation

/// 目录负责增删、改名及原子保存，当前笔记另外监听原地写入。只读访问不会触发同步。
@MainActor
final class NoteFileWatcher {
    private enum Target { case directory, selected, parent }

    private struct Observation {
        let id: UUID
        let source: DispatchSourceFileSystemObject
        let url: URL
        let device: dev_t
        let inode: ino_t

        func stillMatches(_ path: URL) -> Bool {
            var info = stat()
            return path == url && lstat(path.path, &info) == 0
                && info.st_dev == device && info.st_ino == inode
        }
    }

    private var observations: [Target: Observation] = [:]
    private var directory: URL?
    private var selected: URL?
    private var changed: (@MainActor () -> Void)?
    private var pending: Task<Void, Never>?

    func watch(directory: URL, selected: URL?, changed: @escaping @MainActor () -> Void) {
        guard directory.isFileURL else { stop(); return }
        if self.directory != directory { stop() }
        self.directory = directory
        self.selected = selected
        self.changed = changed
        // 同一路径在外部编辑器原子保存后可能指向新文件，不能仅凭 URL 跳过挂载。
        refresh()
    }

    func stop() {
        pending?.cancel()
        pending = nil
        for observation in observations.values { observation.source.cancel() }
        observations.removeAll()
        changed = nil
        directory = nil
        selected = nil
    }

    isolated deinit { stop() }

    private func refresh() {
        guard let directory else { return }
        observe(.directory, at: directory)
        // 目录被移走时只临时监听上一级，避免常态下数据库等无关写入触发回调。
        observe(.parent, at: observations[.directory] == nil ? directory.deletingLastPathComponent() : nil)
        observe(.selected, at: selected)
    }

    private func observe(_ target: Target, at url: URL?) {
        if let url, observations[target]?.stillMatches(url) == true { return }
        observations.removeValue(forKey: target)?.source.cancel()
        guard let url, url.isFileURL else { return }
        let fd = open(url.path, O_EVTONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return }
        var info = stat()
        let kind = target == .selected ? mode_t(S_IFREG) : mode_t(S_IFDIR)
        guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == kind else {
            close(fd)
            return
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .rename, .delete, .revoke], queue: .main)
        let id = UUID()
        observations[target] = Observation(id: id, source: source, url: url,
                                           device: info.st_dev, inode: info.st_ino)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                // 已取消的源仍可能有排队中的事件，不能打断新目录的任务。
                guard let self, self.observations[target]?.id == id else { return }
                if target == .parent {
                    self.refresh()
                    guard self.observations[.directory] != nil else { return }
                }
                self.scheduleChange()
            }
        }
        source.activate()
    }

    private func scheduleChange() {
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.pending = nil
            self.refresh()
            self.changed?()
        }
    }
}
