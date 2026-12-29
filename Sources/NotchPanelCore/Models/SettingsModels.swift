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

public struct NotchClickSettings: Codable, Sendable, Equatable {
    /// 左键未指定时跟随默认页，右键未指定时显示原菜单。
    public var left: WorkspaceTab?
    public var right: WorkspaceTab?

    public init(left: WorkspaceTab?, right: WorkspaceTab?) {
        self.left = left
        self.right = right
    }

    fileprivate init(defaultTab: WorkspaceTab) {
        self.init(left: nil, right: defaultTab == .clipboard ? .todo : .clipboard)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        left = try? c.decode(WorkspaceTab.self, forKey: .left)
        right = try? c.decode(WorkspaceTab.self, forKey: .right)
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
    public var showDualBars: Bool
    public var leftBarSource: AgentSource
    public var rightBarSource: AgentSource
    public var codexPace: QuotaRefreshPace
    public var claudePace: QuotaRefreshPace
    public var antigravityPace: QuotaRefreshPace

    public init(
        enabled: Bool = true,
        hoverPopoverEnabled: Bool = true,
        codexEnabled: Bool = true,
        claudeEnabled: Bool = true,
        antigravityEnabled: Bool = false,
        barDisplayPreference: AgentBarDisplayPreference = .autoLatest,
        showDualBars: Bool = true,
        leftBarSource: AgentSource = .codex,
        rightBarSource: AgentSource = .claude,
        codexPace: QuotaRefreshPace = .defaultPace(for: .codex),
        claudePace: QuotaRefreshPace = .defaultPace(for: .claude),
        antigravityPace: QuotaRefreshPace = .defaultPace(for: .antigravity)
    ) {
        self.enabled = enabled
        self.hoverPopoverEnabled = hoverPopoverEnabled
        self.codexEnabled = codexEnabled
        self.claudeEnabled = claudeEnabled
        self.antigravityEnabled = antigravityEnabled
        self.barDisplayPreference = barDisplayPreference
        self.showDualBars = showDualBars
        let resolvedLeft = leftBarSource.supportsLocalQuota ? leftBarSource : .codex
        let resolvedRight: AgentSource = {
            if rightBarSource.supportsLocalQuota && rightBarSource != resolvedLeft {
                return rightBarSource
            }
            return resolvedLeft == .codex ? .claude : .codex
        }()
        self.leftBarSource = resolvedLeft
        self.rightBarSource = resolvedRight
        self.codexPace = codexPace
        self.claudePace = claudePace
        self.antigravityPace = antigravityPace
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.hoverPopoverEnabled = try c.decodeIfPresent(Bool.self, forKey: .hoverPopoverEnabled) ?? true
        self.codexEnabled = try c.decodeIfPresent(Bool.self, forKey: .codexEnabled) ?? true
        self.claudeEnabled = try c.decodeIfPresent(Bool.self, forKey: .claudeEnabled) ?? true
        self.antigravityEnabled = try c.decodeIfPresent(Bool.self, forKey: .antigravityEnabled) ?? false
        self.barDisplayPreference = try c.decodeIfPresent(AgentBarDisplayPreference.self, forKey: .barDisplayPreference) ?? .autoLatest
        self.showDualBars = try c.decodeIfPresent(Bool.self, forKey: .showDualBars) ?? true
        let decodedLeft = try c.decodeIfPresent(AgentSource.self, forKey: .leftBarSource) ?? .codex
        let decodedRight = try c.decodeIfPresent(AgentSource.self, forKey: .rightBarSource) ?? .claude
        self.leftBarSource = decodedLeft.supportsLocalQuota ? decodedLeft : .codex
        self.rightBarSource = (decodedRight.supportsLocalQuota && decodedRight != self.leftBarSource)
            ? decodedRight
            : (self.leftBarSource == .codex ? .claude : .codex)
        self.codexPace = try c.decodeIfPresent(QuotaRefreshPace.self, forKey: .codexPace) ?? .defaultPace(for: .codex)
        self.claudePace = try c.decodeIfPresent(QuotaRefreshPace.self, forKey: .claudePace) ?? .defaultPace(for: .claude)
        self.antigravityPace = try c.decodeIfPresent(QuotaRefreshPace.self, forKey: .antigravityPace) ?? .defaultPace(for: .antigravity)
    }

    public var enabledQuotaSources: [AgentSource] {
        guard enabled else { return [] }
        var sources: [AgentSource] = []
        if codexEnabled { sources.append(.codex) }
        if claudeEnabled { sources.append(.claude) }
        if antigravityEnabled { sources.append(.antigravity) }
        return sources
    }

    public func isSourceEnabled(_ source: AgentSource) -> Bool {
        guard enabled else { return false }
        switch source {
        case .codex: return codexEnabled
        case .claude: return claudeEnabled
        case .antigravity: return antigravityEnabled
        }
    }

    public func pace(for source: AgentSource) -> QuotaRefreshPace {
        switch source {
        case .codex: return codexPace
        case .claude: return claudePace
        case .antigravity: return antigravityPace
        }
    }

    public mutating func setPace(_ pace: QuotaRefreshPace, for source: AgentSource) {
        switch source {
        case .codex: codexPace = pace
        case .claude: claudePace = pace
        case .antigravity: antigravityPace = pace
        }
    }

    public var isPaceSpreadEnabled: Bool {
        codexPace.spread || claudePace.spread || antigravityPace.spread
    }

    public mutating func setAllPaceSpread(_ enabled: Bool) {
        codexPace.spread = enabled
        claudePace.spread = enabled
        antigravityPace.spread = enabled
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

public struct SummaryPromptPreset: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var summary: String
    public var systemPrompt: String
    public var isBuiltIn: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        summary: String,
        systemPrompt: String,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.systemPrompt = systemPrompt
        self.isBuiltIn = isBuiltIn
    }

    public static let builtInDefaults: [SummaryPromptPreset] = [
        SummaryPromptPreset(
            id: "meeting-minutes",
            name: "会议纪要",
            summary: "提炼背景、核心议题、结论决策与待办跟进",
            systemPrompt: """
            请将下面这段录音转写整理为清晰专业的中文 Markdown 会议纪要，去除口语废话与重复表达：
            1. 开头用一级标题（# 标题）拟定精炼准确的主题标题；
            2. 分节输出：## 核心结论、## 讨论要点、## 行动项（使用列表列出事项、负责人与时间点，未提及的标明待确认）；
            3. 忠实于原意，不编造录音中未出现的信息。
            """,
            isBuiltIn: true
        ),
        SummaryPromptPreset(
            id: "structured-notes",
            name: "结构化要点",
            summary: "按主题层次提炼观点、论据与待解问题",
            systemPrompt: """
            请将下面这段录音转写整理为结构化的中文 Markdown 笔记：
            1. 第一行使用一级标题（# 标题）概括主题；
            2. 按逻辑主题拆分为 2-4 个二级标题（##），每节用简明要点提炼核心观点、关键事实或数据；
            3. 如有未决疑问或风险，在末尾增加 ## 待进一步确认。
            """,
            isBuiltIn: true
        ),
        SummaryPromptPreset(
            id: "action-checklist",
            name: "行动清单",
            summary: "聚焦可执行任务、优先级与推进节奏",
            systemPrompt: """
            请从下面这段录音转写中提取所有可落地的行动项，输出为中文 Markdown 任务清单：
            1. 第一行使用一级标题（# 标题）说明任务主题；
            2. 使用 ## 立即跟进 与 ## 后续安排 分组，条目采用 `- [ ] 事项说明` 格式；
            3. 如存在依赖或截止要求，在对应条目后简要注明。
            """,
            isBuiltIn: true
        ),
        SummaryPromptPreset(
            id: "executive-brief",
            name: "精简摘要",
            summary: "三五句话快速回顾核心结论与下一步",
            systemPrompt: """
            请将下面这段录音转写压缩为一份高密度的中文 Markdown 精简摘要：
            1. 第一行使用一级标题（# 标题）点明主旨；
            2. 用一段 3-5 句的导语概括核心背景与结论；
            3. 用 ## 关键要点 列出不超过 4 条最核心的信息。
            """,
            isBuiltIn: true
        ),
    ]
}

public struct AppSettings: Codable, Sendable, Equatable {
    public var defaultTab: WorkspaceTab
    public var notchClicks: NotchClickSettings
    public var showInDock: Bool
    public var summonShortcut: HotkeyBinding?
    public var recordingShortcut: HotkeyBinding?
    public var audio: AudioSettings
    public var asr: ASRConfig
    public var naming: NamingAPIConfig
    public var agentMonitor: AgentMonitorSettings
    public var clipboard: ClipboardSettings
    public var summaryPresets: [SummaryPromptPreset]
    public var selectedSummaryPresetID: String
    public var categories: CategoryPreferences
    public var dataDirectoryPath: String

    public init(
        defaultTab: WorkspaceTab = .todo,
        notchClicks: NotchClickSettings? = nil,
        showInDock: Bool = false,
        summonShortcut: HotkeyBinding? = .combo(keyCode: 46, modifiers: 0x120000, displayLabel: "⌘⇧M"),
        recordingShortcut: HotkeyBinding? = .fnDouble,
        audio: AudioSettings = AudioSettings(),
        asr: ASRConfig = ASRConfig(),
        naming: NamingAPIConfig = NamingAPIConfig(),
        agentMonitor: AgentMonitorSettings = AgentMonitorSettings(),
        clipboard: ClipboardSettings = ClipboardSettings(),
        summaryPresets: [SummaryPromptPreset] = SummaryPromptPreset.builtInDefaults,
        selectedSummaryPresetID: String = SummaryPromptPreset.builtInDefaults[0].id,
        categories: CategoryPreferences = CategoryPreferences(),
        dataDirectoryPath: String = AppSettings.defaultDataDirectoryPath
    ) {
        self.defaultTab = defaultTab
        self.notchClicks = notchClicks ?? NotchClickSettings(defaultTab: defaultTab)
        self.showInDock = showInDock
        self.summonShortcut = summonShortcut
        self.recordingShortcut = recordingShortcut
        self.audio = audio
        self.asr = asr
        self.naming = naming
        self.agentMonitor = agentMonitor
        self.clipboard = clipboard
        self.summaryPresets = summaryPresets.isEmpty ? SummaryPromptPreset.builtInDefaults : summaryPresets
        self.selectedSummaryPresetID = selectedSummaryPresetID
        self.categories = categories
        self.dataDirectoryPath = dataDirectoryPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.defaultTab = (try? c.decode(WorkspaceTab.self, forKey: .defaultTab)) ?? .todo
        // 旧配置没有整个字段。已保存的空对象代表「跟随默认页 / 右键菜单」。
        self.notchClicks = (try? c.decode(NotchClickSettings.self, forKey: .notchClicks))
            ?? NotchClickSettings(defaultTab: self.defaultTab)
        self.showInDock = try c.decodeIfPresent(Bool.self, forKey: .showInDock) ?? false
        self.summonShortcut = try c.decodeIfPresent(HotkeyBinding.self, forKey: .summonShortcut)
        self.recordingShortcut = try c.decodeIfPresent(HotkeyBinding.self, forKey: .recordingShortcut)
        self.audio = try c.decodeIfPresent(AudioSettings.self, forKey: .audio) ?? AudioSettings()
        self.asr = try c.decodeIfPresent(ASRConfig.self, forKey: .asr) ?? ASRConfig()
        self.naming = try c.decodeIfPresent(NamingAPIConfig.self, forKey: .naming) ?? NamingAPIConfig()
        self.agentMonitor = try c.decodeIfPresent(AgentMonitorSettings.self, forKey: .agentMonitor) ?? AgentMonitorSettings()
        self.clipboard = try c.decodeIfPresent(ClipboardSettings.self, forKey: .clipboard) ?? ClipboardSettings()
        let loadedPresets = try c.decodeIfPresent([SummaryPromptPreset].self, forKey: .summaryPresets) ?? []
        self.summaryPresets = loadedPresets.isEmpty ? SummaryPromptPreset.builtInDefaults : loadedPresets
        self.selectedSummaryPresetID = try c.decodeIfPresent(String.self, forKey: .selectedSummaryPresetID)
            ?? self.summaryPresets[0].id
        self.categories = try c.decodeIfPresent(CategoryPreferences.self, forKey: .categories) ?? CategoryPreferences()
        self.dataDirectoryPath = try c.decodeIfPresent(String.self, forKey: .dataDirectoryPath)
            ?? AppSettings.defaultDataDirectoryPath
    }

    public static var defaultDataDirectoryPath: String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("NotchPanel", isDirectory: true).path
    }
}
