import Foundation
import NotchPanelCore

public enum LiveServiceContainer {
    public static func makeDefault(baseDirectory: URL? = nil) throws -> ServiceContainer {
        let targetDir = baseDirectory ?? URL(fileURLWithPath: AppSettings.defaultDataDirectoryPath, isDirectory: true)
        return try make(baseDirectory: targetDir, secretBackend: nil, launchAtLoginBackend: nil,
                        agentRoots: nil, claudeStatuslinePort: nil)
    }

    static func make(
        baseDirectory: URL,
        secretBackend: (any SecretBackend)?,
        launchAtLoginBackend: (any LaunchAtLoginBackend)?,
        agentRoots: (codex: URL, claude: URL, antigravity: URL)?,
        claudeStatuslinePort: UInt16?
    ) throws -> ServiceContainer {
        let database = try SQLiteDatabase(baseDir: baseDirectory)
        let root = database.baseDir
        let clipboard = SQLiteClipboardStore(database: database)
        let settings = KeychainAndSettingsStore(baseDir: root, secretBackend: secretBackend,
                                                launchAtLoginBackend: launchAtLoginBackend)
        let data = try? Data(contentsOf: root.appendingPathComponent("settings.json"))
        let initial = data.flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) }
        let monitor = agentRoots.map { roots in
            LiveAgentMonitorService(codexRoot: roots.codex, claudeRoot: roots.claude,
                                    antigravityRoot: roots.antigravity, claudeStatuslinePort: claudeStatuslinePort)
        } ?? LiveAgentMonitorService()

        return ServiceContainer(
            todoStore: SQLiteTodoStore(database: database),
            noteStore: SQLiteNoteStore(database: database),
            recordingStore: SQLiteRecordingStore(database: database),
            clipboardStore: clipboard,
            settingsStore: settings,
            hotkeyService: CGEventTapHotkeyService(),
            audioService: LiveAudioRecordingService(baseDir: root),
            cloudAIService: LiveCloudAIService(readSecret: { account in await settings.readSecret(for: account) }),
            clipboardMonitor: PasteboardMonitorService(
                store: clipboard, baseDir: root,
                ignoreConcealedPasswords: initial?.clipboard.ignoreConcealedPasswords ?? true
            ),
            agentMonitor: monitor,
            simulationDriver: nil,
            isMockMode: false
        )
    }
}
