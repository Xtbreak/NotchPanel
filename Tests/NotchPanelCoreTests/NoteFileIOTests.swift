import CryptoKit
import Foundation
@testable import NotchPanelUI
import Testing

@Suite("本地笔记文件")
struct NoteFileIOTests {
    private func makeRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url.resolvingSymlinksInPath()
    }

    @Test("正文含表格、组合字符和表情，原始编码、BOM 和 CRLF 在保存后保留", arguments: [0, 1, 2, 3])
    func roundTrip(_ format: Int) async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("会议纪要.MARKDOWN")
        let io = NoteFileIO()
        let encoding: String.Encoding = [.utf8, .utf8, .utf16LittleEndian, .utf16BigEndian][format]
        let bom: Data = [Data(), Data([239, 187, 191]), Data([255, 254]), Data([254, 255])][format]
        let input = "| 事项 | 负责人 |\r\n|---|---|\r\n| e\u{301}☕️ | 👩‍💻 |\r\n"
        let bytes = try bom + #require(input.data(using: encoding))
        try bytes.write(to: path)
        let initial = try await io.read(path)
        #expect(initial.text == input.replacingOccurrences(of: "\r\n", with: "\n"))
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        #expect(initial.digest == digest)
        let edited = initial.text + "| 确认 | 小张 |\n"
        let saved = try await io.save(edited, to: path, expectedDigest: digest)
        #expect(saved.text == edited)
        #expect(saved.digest != digest)
        let expected = try bom + #require((input + "| 确认 | 小张 |\r\n").data(using: encoding))
        #expect(try Data(contentsOf: path) == expected)
        let reopened = try await io.read(saved.url)
        #expect(reopened.digest == saved.digest)
    }

    @Test("只能显式新建，不覆盖同名不同内容，不复活已移走的文件")
    func newAndDeleted() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let io = NoteFileIO()
        let path = root.appendingPathComponent("空白.txt")
        let empty = try await io.save("", to: path, expectedDigest: nil)
        #expect(try Data(contentsOf: path).isEmpty)
        let first = try await io.save("第一段", to: path, expectedDigest: empty.digest)
        await #expect(throws: NoteFileIO.Failure.changed) {
            _ = try await io.save("不同内容", to: path, expectedDigest: nil)
        }
        #expect(try Data(contentsOf: path) == Data("第一段".utf8))
        try FileManager.default.removeItem(at: path)
        await #expect(throws: NoteFileIO.Failure.changed) {
            _ = try await io.save("第二段", to: path, expectedDigest: first.digest)
        }
        #expect(!FileManager.default.fileExists(atPath: path.path))
    }

    @Test("即使外部程序只改了换行或同长度文本，也不能用旧摘要覆盖")
    func externalConflict() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let io = NoteFileIO()
        let path = root.appendingPathComponent("conflicts.md")
        let first = try await io.save("甲\n乙", to: path, expectedDigest: nil)
        for edit in ["丙\n丁", "甲\r\n乙", "\u{feff}甲\n乙"] {
            try Data(edit.utf8).write(to: path, options: .atomic)
            await #expect(throws: NoteFileIO.Failure.changed) {
                _ = try await io.save("从面板保存", to: path, expectedDigest: first.digest)
            }
            #expect(try Data(contentsOf: path) == Data(edit.utf8))
        }
        let noOp = try await io.save("甲\n乙", to: path, expectedDigest: first.digest)
        #expect(noOp.digest != first.digest)
        #expect(try Data(contentsOf: path) == Data("\u{feff}甲\n乙".utf8))
    }

    @Test("拒绝网络 URL、无关扩展名、二进制和超限内容")
    func invalidInputs() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let io = NoteFileIO()
        let remote = try #require(URL(string: "https://example.org/never-read.md"))
        for url in [remote, root.appendingPathComponent("image.png"), root.appendingPathComponent("file.pdf")] {
            await #expect(throws: NoteFileIO.Failure.unsupported) { _ = try await io.read(url) }
            await #expect(throws: NoteFileIO.Failure.unsupported) {
                _ = try await io.save("内容", to: url, expectedDigest: nil)
            }
        }
        let path = root.appendingPathComponent("invalid.md")
        for bytes in [Data([65, 0, 66]), Data([255, 255]), Data([255, 254, 32])] {
            try bytes.write(to: path)
            await #expect(throws: NoteFileIO.Failure.invalidText) { _ = try await io.read(path) }
        }
        let tooLarge = Data(repeating: 65, count: NoteFileIO.maximumSize + 1)
        try tooLarge.write(to: path)
        await #expect(throws: NoteFileIO.Failure.tooLarge) { _ = try await io.read(path) }
        await #expect(throws: NoteFileIO.Failure.tooLarge) {
            _ = try await io.save(String(decoding: tooLarge, as: UTF8.self), to: path, expectedDigest: nil)
        }
        #expect(try Data(contentsOf: path) == tooLarge)
    }

    @Test("生成笔记文件限制在独立目录，文件名不能穿越路径，同名外部改动保留")
    func materialize() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let io = NoteFileIO()
        let id = UUID()
        let title = "../../:开会\\\n" + String(repeating: "👨‍👩‍👧‍👦", count: 90)
        let original = try await io.materialize("初稿", title: title, id: id, root: root)
        let folder = root.appendingPathComponent("NoteFiles")
        #expect(original.url.deletingLastPathComponent().path == folder.path)
        #expect(original.url.pathExtension == "md")
        #expect(!original.url.lastPathComponent.hasPrefix("."))
        #expect(original.url.lastPathComponent.utf8.count <= 255)
        let again = try await io.materialize("初稿", title: title, id: UUID(), root: root)
        #expect(again.url.lastPathComponent == "\(NoteFileIO.safeTitle(title)) (2).md")
        #expect(again.url != original.url)
        try Data("外部改动".utf8).write(to: original.url)
        let second = try await io.materialize("修订稿", title: title, id: id, root: root)
        #expect(second.url != original.url && second.url != again.url)
        #expect(try Data(contentsOf: original.url) == Data("外部改动".utf8))
        #expect(try Data(contentsOf: second.url) == Data("修订稿".utf8))
    }

    @Test("所有笔记放入同一目录，同名空笔记也有独立文件，支持超过 2 MiB 的正文")
    func noteFolder() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let io = NoteFileIO()
        let first = try await io.materialize("", title: "", id: UUID(), root: root)
        let next = try await io.materialize("", title: "", id: UUID(), root: root)
        #expect(first.url.lastPathComponent == "未命名笔记.md")
        #expect(next.url.lastPathComponent == "未命名笔记 (2).md")
        #expect(first.url.deletingLastPathComponent().path == next.url.deletingLastPathComponent().path)
        #expect(first.url.deletingLastPathComponent().path == root.appendingPathComponent("NoteFiles").path)
        let long = String(repeating: "记录一段笔记。", count: 120_000)
        let saved = try await io.save(long, to: first.url, expectedDigest: first.digest)
        #expect(saved.text == long)
        #expect(try Data(contentsOf: first.url) == Data(long.utf8))
        #expect(try Data(contentsOf: next.url).isEmpty)
    }

    @Test("不跟随被换成软链接的文件，也不在软链接指向的导出目录写入")
    func rejectSymlinks() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FileManager.default
        let io = NoteFileIO()
        let target = root.appendingPathComponent("原件.md")
        let link = root.appendingPathComponent("链接.md")
        let original = try await io.save("原件", to: target, expectedDigest: nil)
        try files.createSymbolicLink(at: link, withDestinationURL: target)
        await #expect(throws: NoteFileIO.Failure.self) { _ = try await io.read(link) }
        await #expect(throws: NoteFileIO.Failure.self) {
            _ = try await io.save("更改", to: link, expectedDigest: original.digest)
        }
        #expect(try Data(contentsOf: target) == Data("原件".utf8))
        let destination = root.appendingPathComponent("其他目录")
        try files.createDirectory(at: destination, withIntermediateDirectories: false)
        try files.createSymbolicLink(at: root.appendingPathComponent("NoteFiles"), withDestinationURL: destination)
        await #expect(throws: NoteFileIO.Failure.writeFailed) {
            _ = try await io.materialize("内容", title: "标题", id: UUID(), root: root)
        }
        #expect(try files.contentsOfDirectory(atPath: destination.path).isEmpty)
    }
}
