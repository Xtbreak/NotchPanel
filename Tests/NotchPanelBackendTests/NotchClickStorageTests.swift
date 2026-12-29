import Foundation
import NotchPanelCore
@testable import NotchPanelBackend
import Testing

@Suite
struct NotchClickStorageTests {
    @Test("左右键预设兼容旧设置，重开保留菜单选择，异常字段单独回退")
    func notchClickPresetsSurviveRestart() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            .resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("settings.json")
        let login = LoginSpy()
        let secrets = MemorySecrets()
        func reopen() -> KeychainAndSettingsStore {
            KeychainAndSettingsStore(baseDir: root, secretBackend: secrets, launchAtLoginBackend: login)
        }

        #expect(await reopen().load().notchClicks == NotchClickSettings(left: nil, right: .clipboard))
        for tab in WorkspaceTab.defaultLandingCandidates {
            let legacy = #"{"defaultTab":"\#(tab.rawValue)","showInDock":true}"#
            try Data(legacy.utf8).write(to: file)
            var settings = await reopen().load()
            let expected = NotchClickSettings(left: nil, right: tab == .clipboard ? .todo : .clipboard)
            #expect(AppSettings(defaultTab: tab).notchClicks == expected)
            #expect(settings.notchClicks == expected)
            #expect(settings.defaultTab == tab)
            #expect(settings.showInDock)
            for pair in [NotchClickSettings(left: .notes, right: .recordings),
                         NotchClickSettings(left: .todo, right: nil),
                         NotchClickSettings(left: nil, right: nil)] {
                settings.notchClicks = pair
                try await reopen().save(settings)
                #expect(await reopen().load() == settings)
            }
        }

        let invalid: [(String, NotchClickSettings)] = [
            (#"{"left":"future","right":"notes"}"#, .init(left: nil, right: .notes)),
            (#"{"left":"recordings","right":42}"#, .init(left: .recordings, right: nil)),
            (#"{"left":null,"right":null}"#, .init(left: nil, right: nil)),
            ("false", .init(left: nil, right: .todo))
        ]
        for (raw, expected) in invalid {
            let json = #"{"defaultTab":"clipboard","showInDock":true,"notchClicks":\#(raw)}"#
            try Data(json.utf8).write(to: file)
            let loaded = await reopen().load()
            #expect(loaded.defaultTab == .clipboard)
            #expect(loaded.showInDock)
            #expect(loaded.notchClicks == expected)
            try await reopen().save(loaded)
            #expect(await reopen().load() == loaded)
        }
        #expect(login.history.isEmpty)
    }
}
