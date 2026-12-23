import Foundation

public enum WorkspaceTab: String, CaseIterable, Identifiable, Codable, Sendable, Hashable {
    case todo
    case recordings
    case notes
    case clipboard
    case settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .todo: return "待办"
        case .recordings: return "录音"
        case .notes: return "笔记"
        case .clipboard: return "剪贴板"
        case .settings: return "设置"
        }
    }

    public var symbolName: String {
        switch self {
        case .todo: return "checklist"
        case .recordings: return "waveform"
        case .notes: return "doc.text"
        case .clipboard: return "doc.on.clipboard"
        case .settings: return "gearshape"
        }
    }

    public static var defaultLandingCandidates: [WorkspaceTab] {
        [.todo, .recordings, .notes, .clipboard]
    }
}

public enum HotkeyBinding: Codable, Sendable, Equatable, Hashable {
    case fnSingle
    case fnDouble
    case combo(keyCode: UInt16, modifiers: UInt64, displayLabel: String)

    public var displayLabel: String {
        switch self {
        case .fnSingle: return "Fn 单击"
        case .fnDouble: return "Fn 双击"
        case .combo(_, _, let label): return label
        }
    }
}

public enum HotkeyAction: String, Codable, Sendable, Equatable {
    case summonPanel
    case toggleRecording
}

public enum HotkeyListenerStatus: Codable, Sendable, Equatable {
    case listening
    case missingPermission
    case disabled
    case error(String)

    public var displayLabel: String {
        switch self {
        case .listening: return "监听中"
        case .missingPermission: return "缺少辅助功能权限"
        case .disabled: return "未启用"
        case .error(let msg): return msg.isEmpty ? "监听异常" : msg
        }
    }
}

public enum HotkeyCaptureEvent: Sendable, Equatable {
    case captured(HotkeyBinding)
    case cancelled
}

public enum ASRRegion: String, CaseIterable, Identifiable, Codable, Sendable, Equatable {
    case chinaMainland
    case international

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .chinaMainland: return "中国内地（北京）"
        case .international: return "国际站（新加坡）"
        }
    }

    public var host: String {
        switch self {
        case .chinaMainland: return "dashscope.aliyuncs.com"
        case .international: return "dashscope-intl.aliyuncs.com"
        }
    }
}

public struct ASRConfig: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var region: ASRRegion
    public var workspaceID: String
    public var model: String

    public init(
        enabled: Bool = true,
        region: ASRRegion = .chinaMainland,
        workspaceID: String = "",
        model: String = "qwen3-asr-flash-realtime"
    ) {
        self.enabled = enabled
        self.region = region
        self.workspaceID = workspaceID
        self.model = model
    }
}

public struct NamingAPIConfig: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var baseURL: String
    public var model: String

    public init(
        enabled: Bool = true,
        baseURL: String = "https://api.deepseek.com/v1",
        model: String = "deepseek-chat"
    ) {
        self.enabled = enabled
        self.baseURL = baseURL
        self.model = model
    }
}

public enum AgentBarDisplayPreference: String, CaseIterable, Identifiable, Codable, Sendable, Equatable {
    case autoLatest
    case codex
    case claude
    case antigravity

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .autoLatest: return "跟随最近活跃会话"
        case .codex: return "优先 Codex"
        case .claude: return "优先 Claude Code"
        case .antigravity: return "优先 Antigravity"
        }
    }
}

public struct AgentMonitorSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var hoverPopoverEnabled: Bool
    public var codexEnabled: Bool
    public var claudeEnabled: Bool
    public var antigravityEnabled: Bool
    public var barDisplayPreference: AgentBarDisplayPreference

    public init(
        enabled: Bool = true,
        hoverPopoverEnabled: Bool = true,
        codexEnabled: Bool = true,
        claudeEnabled: Bool = true,
        antigravityEnabled: Bool = true,
        barDisplayPreference: AgentBarDisplayPreference = .autoLatest
    ) {
        self.enabled = enabled
        self.hoverPopoverEnabled = hoverPopoverEnabled
        self.codexEnabled = codexEnabled
        self.claudeEnabled = claudeEnabled
        self.antigravityEnabled = antigravityEnabled
        self.barDisplayPreference = barDisplayPreference
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.hoverPopoverEnabled = try c.decodeIfPresent(Bool.self, forKey: .hoverPopoverEnabled) ?? true
        self.codexEnabled = try c.decodeIfPresent(Bool.self, forKey: .codexEnabled) ?? true
        self.claudeEnabled = try c.decodeIfPresent(Bool.self, forKey: .claudeEnabled) ?? true
        self.antigravityEnabled = try c.decodeIfPresent(Bool.self, forKey: .antigravityEnabled) ?? true
        self.barDisplayPreference = try c.decodeIfPresent(AgentBarDisplayPreference.self, forKey: .barDisplayPreference) ?? .autoLatest
    }

    public func isSourceEnabled(_ source: AgentSource) -> Bool {
        guard enabled else { return false }
        switch source {
        case .codex: return codexEnabled
        case .claude: return claudeEnabled
        case .antigravity: return antigravityEnabled
        }
    }
}

public struct ClipboardSettings: Codable, Sendable, Equatable {
    public var maxItems: Int
    public var ignoreConcealedPasswords: Bool
    public var autoPasteOnSelect: Bool

    public init(
        maxItems: Int = 100,
        ignoreConcealedPasswords: Bool = true,
        autoPasteOnSelect: Bool = true
    ) {
        self.maxItems = maxItems
        self.ignoreConcealedPasswords = ignoreConcealedPasswords
        self.autoPasteOnSelect = autoPasteOnSelect
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.maxItems = try c.decodeIfPresent(Int.self, forKey: .maxItems) ?? 100
        self.ignoreConcealedPasswords = try c.decodeIfPresent(Bool.self, forKey: .ignoreConcealedPasswords) ?? true
        self.autoPasteOnSelect = try c.decodeIfPresent(Bool.self, forKey: .autoPasteOnSelect) ?? true
    }
}

public struct AudioSettings: Codable, Sendable, Equatable {
    public var defaultSourceMode: AudioSourceMode
    public var preferredInputDeviceUID: String?

    public init(defaultSourceMode: AudioSourceMode = .dual, preferredInputDeviceUID: String? = nil) {
        self.defaultSourceMode = defaultSourceMode
        self.preferredInputDeviceUID = preferredInputDeviceUID
    }
}

public enum SecretAccount: String, Codable, Sendable, Equatable {
    case asrAPIKey = "notchpanel.asr.apiKey"
    case namingAPIKey = "notchpanel.naming.apiKey"
}

public struct AppSettings: Codable, Sendable, Equatable {
    public var defaultTab: WorkspaceTab
    public var summonShortcut: HotkeyBinding?
    public var recordingShortcut: HotkeyBinding?
    public var audio: AudioSettings
    public var asr: ASRConfig
    public var naming: NamingAPIConfig
    public var agentMonitor: AgentMonitorSettings
    public var clipboard: ClipboardSettings
    public var dataDirectoryPath: String

    public init(
        defaultTab: WorkspaceTab = .todo,
        summonShortcut: HotkeyBinding? = .combo(keyCode: 46, modifiers: 0x120000, displayLabel: "⌘⇧M"),
        recordingShortcut: HotkeyBinding? = .fnDouble,
        audio: AudioSettings = AudioSettings(),
        asr: ASRConfig = ASRConfig(),
        naming: NamingAPIConfig = NamingAPIConfig(),
        agentMonitor: AgentMonitorSettings = AgentMonitorSettings(),
        clipboard: ClipboardSettings = ClipboardSettings(),
        dataDirectoryPath: String = AppSettings.defaultDataDirectoryPath
    ) {
        self.defaultTab = defaultTab
        self.summonShortcut = summonShortcut
        self.recordingShortcut = recordingShortcut
        self.audio = audio
        self.asr = asr
        self.naming = naming
        self.agentMonitor = agentMonitor
        self.clipboard = clipboard
        self.dataDirectoryPath = dataDirectoryPath
    }

    public static var defaultDataDirectoryPath: String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("NotchPanel", isDirectory: true).path
    }
}
