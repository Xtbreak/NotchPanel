import Foundation
@testable import NotchPanelUI
import Testing

@MainActor
struct NoteFileWatcherTests {
    @MainActor private final class Events {
        var count = 0
        var content: Data?

        func record(_ file: URL) {
            count += 1
            content = try? Data(contentsOf: file)
        }

        func wait(for expected: Data) async throws {
            let deadline = ContinuousClock.now + .seconds(12)
            while content != expected && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(15))
            }
            try #require(content == expected)
        }
    }

    @Test("同一路径原子替换后继续接收原地写入，停止后不再回调", arguments: [false, true])
    func replacementAndStop(watchAgain: Bool) async throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        let file = directory.appendingPathComponent("临时笔记.md")
        let watcher = NoteFileWatcher()
        let reference = NoteFileWatcher()
        defer {
            watcher.stop()
            reference.stop()
            try? files.removeItem(at: directory)
        }

        func append(_ string: String) throws {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(string.utf8))
        }

        try Data("初稿".utf8).write(to: file)
        let events = Events()
        watcher.watch(directory: directory, selected: file) { events.record(file) }
        try Data("新稿".utf8).write(to: file, options: .atomic)
        if watchAgain {
            watcher.watch(directory: directory, selected: file) { events.record(file) }
        }
        try await events.wait(for: Data("新稿".utf8))
        try append("修改")
        try await events.wait(for: Data("新稿修改".utf8))

        // 以同一文件上的另一个监听器为对照，等待两轮真实通知，避免固定延时导致假通过。
        let control = Events()
        reference.watch(directory: directory, selected: file) { control.record(file) }
        let count = events.count
        try append("一")
        watcher.stop()
        try await control.wait(for: Data("新稿修改一".utf8))
        try append("二")
        try await control.wait(for: Data("新稿修改一二".utf8))
        #expect(events.count == count)
    }
}
