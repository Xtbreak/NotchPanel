import CryptoKit
import Darwin
import Foundation
import NotchPanelCore

/// Markdown 文件里只有原文。关联、上次同步的版本及文件名放在同目录的隐藏索引中。
extension NoteFileIO {
    struct Sync: Sendable {
        let url: URL
        var incoming: String?
        var keptBoth = false
    }

    private struct Entry: Codable, Equatable {
        let filename: String
        let title: String
        let digest: String
        let textDigest: String

        init(file: Snapshot, title: String) {
            filename = file.url.lastPathComponent
            self.title = title
            digest = file.digest
            textDigest = Self.hash(file.text)
        }

        static func hash(_ text: String) -> String {
            Data(SHA256.hash(data: Data(text.utf8))).base64EncodedString()
        }
    }

    private func indexURL(_ id: UUID, directory: URL) throws -> URL {
        let folder = directory.appendingPathComponent(".index", isDirectory: true)
        guard mkdir(folder.path, 0o700) == 0 || errno == EEXIST else { throw Failure.writeFailed }
        var info = stat()
        guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { throw Failure.writeFailed }
        // 即使用户刚移走一份文件，索引尚在的同名路径仍属于原笔记。
        if indexDirectory != folder {
            let records = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            fileOwners.removeAll()
            for record in records where record.pathExtension == "json" {
                guard let owner = UUID(uuidString: record.deletingPathExtension().lastPathComponent),
                      let prior = try? entry(record) else { continue }
                fileOwners[Self.pathKey(prior.filename), default: []].insert(owner)
            }
            indexDirectory = folder
        }
        return folder.appendingPathComponent(id.uuidString + ".json")
    }

    private func entry(_ index: URL) throws -> Entry? {
        var info = stat()
        guard lstat(index.path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw Failure.unreadable
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size < 65536,
              let item = try? JSONDecoder().decode(Entry.self, from: Data(contentsOf: index)),
              !item.filename.contains("/"), !item.filename.utf8.contains(0),
              !item.filename.hasPrefix("."), item.filename.hasSuffix(".md") else { throw Failure.invalidText }
        return item
    }

    /// 文件名与标题一起更新。不使用覆盖式重命名，其他同名文件保持原样。
    private func rename(_ file: Snapshot, title: String, id: UUID) throws -> Snapshot {
        let directory = file.url.deletingLastPathComponent()
        for number in 1...1000 {
            let name = number == 1 ? title + ".md" : "\(title) (\(number)).md"
            if isReserved(name, except: id) { continue }
            let next = directory.appendingPathComponent(name)
            if file.url.lastPathComponent == name { return file }
            if renamex_np(file.url.path, next.path, UInt32(RENAME_EXCL)) == 0 {
                return Snapshot(url: next, text: file.text, digest: file.digest)
            }
            if errno != EEXIST { throw Failure.writeFailed }
        }
        throw Failure.writeFailed
    }

    // 同一目录里的访达重命名保留文件标识。移出目录或找不到原件则用数据库内容补齐。
    private func currentFile(_ prior: Entry, id: UUID, directory: URL) throws -> URL? {
        let url = directory.appendingPathComponent(prior.filename)
        if Stamp(url) != nil { return url }
        guard errno == ENOENT else { throw Failure.unreadable }
        guard let stamp = stamps[id] else { return nil }
        let children = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return children.first { candidate in
            let name = candidate.lastPathComponent
            return name.hasSuffix(".md") && !name.hasPrefix(".") && !isReserved(name, except: id)
                && Stamp(candidate) == stamp
        }
    }

    /// 三方比较：库内正文、上次同步内容、磁盘文件。两边都编辑过时保留原文件和新稿。
    func synchronize(_ note: NoteItem, root: URL) throws -> Sync {
        let directory = try Self.directory(root: root)
        let index = try indexURL(note.id, directory: directory)
        let prior = try entry(index)
        let title = Self.safeTitle(note.title)
        let body = note.content.replacingOccurrences(of: "\r\n", with: "\n")
        var keptBoth = false
        let file: Snapshot
        if let prior, !isReserved(prior.filename, except: note.id),
           let path = try currentFile(prior, id: note.id, directory: directory) {
            let existing = try read(path)
            guard existing.url.standardizedFileURL == path.standardizedFileURL else { throw Failure.changed }
            let current: Snapshot
            if existing.text.utf8.elementsEqual(body.utf8) {
                current = existing
            } else if existing.digest == prior.digest {
                current = try save(body, to: path, expectedDigest: prior.digest)
            } else if Entry.hash(body) == prior.textDigest {
                // 只有磁盘改了。先等库内写入成功，下一次同步才推进索引。
                return Sync(url: path, incoming: existing.text)
            } else {
                keptBoth = true
                current = try materialize(body, title: title, id: note.id, root: root)
            }
            file = prior.title == title || keptBoth ? current : try rename(current, title: title, id: note.id)
        } else {
            file = try materialize(body, title: title, id: note.id, root: root)
        }
        let next = Entry(file: file, title: title)
        if prior != next {
            try JSONEncoder().encode(next).write(to: index, options: .atomic)
            if let prior { fileOwners[Self.pathKey(prior.filename)]?.remove(note.id) }
            fileOwners[Self.pathKey(next.filename), default: []].insert(note.id)
        }
        stamps[note.id] = Stamp(file.url)
        return Sync(url: file.url, keptBoth: keptBoth)
    }

    /// 只有面板的 6 秒撤销期结束且数据库删除成功，才把仍匹配的托管文件移入废纸篓。
    func removeManagedFile(id: UUID, root: URL) throws {
        let directory = try Self.directory(root: root)
        stamps[id] = nil
        let index = try indexURL(id, directory: directory)
        guard let prior = try entry(index) else { return }
        let path = directory.appendingPathComponent(prior.filename)
        if !isReserved(prior.filename, except: id), FileManager.default.fileExists(atPath: path.path) {
            let file = try read(path)
            if file.digest == prior.digest && file.url.standardizedFileURL == path.standardizedFileURL {
                try FileManager.default.trashItem(at: path, resultingItemURL: nil)
            }
        }
        try FileManager.default.removeItem(at: index)
        fileOwners[Self.pathKey(prior.filename)]?.remove(id)
    }
}
