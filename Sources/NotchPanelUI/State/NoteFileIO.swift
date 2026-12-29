import CryptoKit
import Darwin
import Foundation

/// 正文在编辑器中统一使用 LF。冲突检查只看磁盘原始字节，包含 BOM 与换行差异。
actor NoteFileIO {
    struct Snapshot: Sendable {
        let url: URL
        let text: String
        let digest: String
    }

    enum Failure: Error, Equatable {
        case unsupported, tooLarge, unreadable, invalidText, changed, writeFailed
    }

    // 目录变化时只核对文件元数据，避免每次输入后重新读取所有笔记。
    struct Stamp: Equatable {
        let inode: ino_t
        let time: timespec
        let size: off_t

        init?(_ url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            inode = info.st_ino
            time = info.st_mtimespec
            size = info.st_size
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.inode == rhs.inode && lhs.size == rhs.size &&
                lhs.time.tv_sec == rhs.time.tv_sec && lhs.time.tv_nsec == rhs.time.tv_nsec
        }
    }
    var stamps: [UUID: Stamp] = [:]
    var indexDirectory: URL?
    var fileOwners: [String: Set<UUID>] = [:]

    static func pathKey(_ filename: String) -> String {
        filename.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .decomposedStringWithCanonicalMapping
    }

    func isReserved(_ name: String, except id: UUID) -> Bool {
        fileOwners[Self.pathKey(name)]?.contains(where: { $0 != id }) ?? false
    }

    func modified(_ paths: [UUID: URL]) -> [UUID] {
        paths.compactMap { id, url in
            guard let stamp = Stamp(url) else { return stamps[id] != nil && errno == ENOENT ? id : nil }
            guard stamps[id] != stamp else { return nil }
            return id
        }
    }

    static let maximumSize = 16 * 1024 * 1024

    func read(_ url: URL) throws -> Snapshot {
        let path = try Self.canonical(url)
        var error: NSError?
        var result: Result<Snapshot, Error>?
        NSFileCoordinator().coordinate(readingItemAt: path, options: .withoutChanges, error: &error) { target in
            result = Result {
                guard let bytes = try Self.contents(target) else { throw Failure.unreadable }
                return try DiskText(bytes).snapshot(at: target, bytes: bytes)
            }
        }
        guard error == nil, let result else { throw Failure.unreadable }
        return try result.get()
    }

    /// 未提供旧版本时只允许新建。外部编辑器已保存相同内容时不重复覆盖文件。
    func save(_ text: String, to url: URL, expectedDigest: String?) throws -> Snapshot {
        try coordinatedSave(text, to: url, expectedDigest: expectedDigest, requireNew: false)
    }

    private func coordinatedSave(_ text: String, to url: URL, expectedDigest: String?, requireNew: Bool) throws -> Snapshot {
        let path = try Self.canonical(url)
        try Self.validate(text)
        var result: Result<Snapshot, Error>?
        var error: NSError?
        NSFileCoordinator().coordinate(writingItemAt: path, options: .forMerging, error: &error) { target in
            result = Result {
                guard target.standardizedFileURL.path == path.path else { throw Failure.changed }
                return try Self.write(text, at: target, expectedDigest: expectedDigest, requireNew: requireNew)
            }
        }
        guard error == nil, let result else {
            if expectedDigest != nil && !FileManager.default.fileExists(atPath: path.path) { throw Failure.changed }
            throw Failure.writeFailed
        }
        return try result.get()
    }

    /// 每篇笔记使用自己的文件。同名且内容相同也不得共用，之后会各自自动保存。
    func materialize(_ text: String, title: String, id: UUID, root: URL) throws -> Snapshot {
        let directory = try Self.directory(root: root)
        let stem = Self.safeTitle(title)
        for suffix in 1...100 {
            let name = suffix == 1 ? "\(stem).md" : "\(stem) (\(suffix)).md"
            let path = directory.appendingPathComponent(name, isDirectory: false)
            if isReserved(name, except: id) || FileManager.default.fileExists(atPath: path.path) { continue }
            do { return try coordinatedSave(text, to: path, expectedDigest: nil, requireNew: true) }
            catch Failure.changed { continue }
        }
        let fallback = directory.appendingPathComponent("\(stem) (\(id.uuidString)).md", isDirectory: false)
        guard !isReserved(fallback.lastPathComponent, except: id) else { throw Failure.changed }
        return try coordinatedSave(text, to: fallback, expectedDigest: nil, requireNew: true)
    }

    static func directory(root: URL) throws -> URL {
        guard isLocal(root) else { throw Failure.unsupported }
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        let directory = base.appendingPathComponent("NoteFiles", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        } catch { throw Failure.writeFailed }
        guard mkdir(directory.path, 0o700) == 0 || errno == EEXIST else { throw Failure.writeFailed }
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw Failure.writeFailed
        }
        return directory
    }

    static func safeTitle(_ title: String) -> String {
        var name = ""
        let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:\\"))
        for character in title {
            let safe = character.unicodeScalars.contains { $0.value != 0x200D && invalid.contains($0) } ? "-" : String(character)
            guard name.utf8.count + safe.utf8.count <= 160 else { break }
            name += safe
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".-")))
        return name.isEmpty ? "未命名笔记" : name
    }

    private static func isLocal(_ url: URL) -> Bool {
        url.isFileURL && ["", "localhost"].contains(url.host?.lowercased() ?? "")
            && url.path.hasPrefix("/") && !url.path.utf8.contains(0)
    }

    private static func canonical(_ url: URL) throws -> URL {
        guard isLocal(url), ["md", "markdown", "txt"].contains(url.pathExtension.lowercased()) else {
            throw Failure.unsupported
        }
        let parent = url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        return parent.appendingPathComponent(url.lastPathComponent, isDirectory: false)
    }

    /// 不跟随末级软链接，不阻塞在管道上。打开后再次检查类型与大小，并限制实际读取量。
    private static func contents(_ url: URL) throws -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw Failure.unreadable
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw Failure.unsupported
        }
        guard info.st_size <= maximumSize else { throw Failure.tooLarge }
        var data = Data()
        do {
            while data.count <= maximumSize,
                  let chunk = try file.read(upToCount: min(64 * 1024, maximumSize + 1 - data.count)), !chunk.isEmpty {
                data.append(chunk)
            }
        } catch { throw Failure.unreadable }
        guard data.count <= maximumSize else { throw Failure.tooLarge }
        return data
    }

    private static func write(_ text: String, at url: URL, expectedDigest: String?, requireNew: Bool) throws -> Snapshot {
        let old: Data?
        do { old = try contents(url) }
        catch Failure.unreadable { throw Failure.unreadable }
        catch { throw Failure.changed }
        let format: DiskText
        let body = text.replacingOccurrences(of: "\r\n", with: "\n")
        if let old {
            guard !requireNew else { throw Failure.changed }
            guard let current = try? DiskText(old) else { throw Failure.changed }
            let snapshot = current.snapshot(at: url, bytes: old)
            if snapshot.text.utf8.elementsEqual(body.utf8) { return snapshot }
            guard expectedDigest == snapshot.digest else { throw Failure.changed }
            guard FileManager.default.isWritableFile(atPath: url.path) else { throw Failure.writeFailed }
            format = current
        } else {
            guard expectedDigest == nil else { throw Failure.changed }
            format = DiskText(new: text)
        }

        let bytes = try format.bytes(for: body)
        let manager = FileManager.default
        do {
            // 同卷暂存。二次校验覆盖非协调编辑器在编码、写入临时文件期间的改动。
            let folder = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                         appropriateFor: url, create: true)
            defer { try? manager.removeItem(at: folder) }
            let staged = folder.appendingPathComponent(UUID().uuidString)
            try bytes.write(to: staged, options: .withoutOverwriting)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staged.path)
            if let old {
                guard let live = try? contents(url), live == old else { throw Failure.changed }
                // 默认使用旧文件的权限和元数据。
                _ = try manager.replaceItemAt(url, withItemAt: staged)
            } else if renamex_np(staged.path, url.path, UInt32(RENAME_EXCL)) != 0 {
                throw errno == EEXIST ? Failure.changed : Failure.writeFailed
            }
        } catch let error as Failure { throw error }
        catch { throw Failure.writeFailed }
        return Snapshot(url: url, text: body, digest: hash(bytes))
    }

    private static func validate(_ text: String) throws {
        guard text.utf16.count <= maximumSize else { throw Failure.tooLarge }
        guard !text.utf8.contains(where: { $0 < 32 && $0 != 9 && $0 != 10 && $0 != 13 }) else {
            throw Failure.invalidText
        }
    }

    private static func hash(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    private struct DiskText {
        let encoding: String.Encoding
        let bom: Data
        let original: String

        init(new text: String) {
            encoding = .utf8
            bom = Data()
            original = text
        }

        init(_ bytes: Data) throws {
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
                encoding = .utf8
                bom = bytes.prefix(3)
            } else if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
                encoding = bytes.first == 0xFF ? .utf16LittleEndian : .utf16BigEndian
                bom = bytes.prefix(2)
            } else {
                encoding = .utf8
                bom = Data()
            }
            let content = bytes.dropFirst(bom.count)
            guard let text = String(data: content, encoding: encoding),
                  text.data(using: encoding) == content else { throw Failure.invalidText }
            try NoteFileIO.validate(text)
            original = text
        }

        func snapshot(at url: URL, bytes: Data) -> Snapshot {
            Snapshot(url: url, text: original.replacingOccurrences(of: "\r\n", with: "\n"),
                     digest: NoteFileIO.hash(bytes))
        }

        func bytes(for body: String) throws -> Data {
            var output = body
            if original.contains("\r\n") {
                // 混合换行按原行序保留，新增行沿用第一行的换行风格。
                let endings = original.filter { $0 == "\n" || $0 == "\r\n" }
                var iterator = endings.makeIterator()
                output = ""
                for c in body {
                    if c == "\n" { output.append(iterator.next() ?? endings.first ?? "\n") }
                    else { output.append(c) }
                }
            }
            guard let bytes = output.data(using: encoding) else { throw Failure.invalidText }
            guard bytes.count + bom.count <= NoteFileIO.maximumSize else { throw Failure.tooLarge }
            return bom + bytes
        }
    }
}
