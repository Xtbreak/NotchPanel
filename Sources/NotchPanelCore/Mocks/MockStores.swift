import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public actor MockTodoStore: TodoStoreProtocol {
    private var snapshot: TodoBoardSnapshot

    public init(initial: TodoBoardSnapshot = MockTodoStore.sampleBoard()) {
        self.snapshot = initial
    }

    public func loadAll() async throws -> TodoBoardSnapshot {
        snapshot
    }

    public func save(_ snapshot: TodoBoardSnapshot) async throws {
        self.snapshot = snapshot
    }

    public static func sampleBoard() -> TodoBoardSnapshot {
        let now = Date()
        return TodoBoardSnapshot(
            categoryNames: [
                .p0: "课程",
                .p1: "自媒体",
                .p2: "Vibe coding",
                .p3: "随手备忘",
            ],
            items: [
                TodoItem(
                    priority: .p0,
                    text: "确认 NotchPanel Phase 1 前端刘海与暗色毛玻璃视觉",
                    deadline: now.addingTimeInterval(3600)
                ),
                TodoItem(
                    priority: .p0,
                    text: "测试双音源录音是否压低外放音量"
                ),
                TodoItem(
                    priority: .p1,
                    text: "整理纯原生重构性能对比素材",
                    deadline: now.addingTimeInterval(7200)
                ),
                TodoItem(
                    priority: .p2,
                    text: "派单 Codex CLI 完成 B1–B5 原生后端模块"
                ),
                TodoItem(
                    priority: .p3,
                    text: "迁移历史录音与配置到新数据库",
                    isDone: true
                ),
            ]
        )
    }
}

public actor MockNoteStore: NoteStoreProtocol {
    private var notes: [NoteItem]

    public init(initial: [NoteItem] = MockNoteStore.sampleNotes()) {
        self.notes = initial
    }

    public func loadAll() async throws -> [NoteItem] {
        notes.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func upsert(_ note: NoteItem) async throws {
        if let idx = notes.firstIndex(where: { $0.id == note.id }) {
            notes[idx] = note
        } else {
            notes.insert(note, at: 0)
        }
    }

    public func delete(id: UUID) async throws {
        notes.removeAll { $0.id == id }
    }

    public static func sampleNotes() -> [NoteItem] {
        let now = Date()
        return [
            NoteItem(
                title: "NotchPanel 架构速记",
                groupName: "工程",
                content: """
                # 纯原生零 WebView 原则

                仿「浮引」采用 **Swift + AppKit + SwiftUI** 单进程架构：

                - 刘海右侧严格 `0pt`，左侧固定 `22pt` 黑底
                - 录音采用 *CoreAudio Process Tap* + 无闪避双轨软混音
                - 静置活跃内存目标 **≤ 60 MB**

                > 笔记编辑与预览完全原生渲染，不拉起任何 WebKit 进程。

                ```swift
                let totalWidth = physicalNotchWidth + 22
                ```
                """,
                createdAt: now.addingTimeInterval(-3600),
                updatedAt: now.addingTimeInterval(-600)
            ),
            NoteItem(
                title: "下周例会讨论要点",
                groupName: "工作",
                content: """
                ## 议题清单

                1. 确认实时转写断线 30 秒缓存策略
                2. 核对 Antigravity 本地日志上下文估算精度
                3. 评估是否保留原有历史数据导入脚本
                """,
                createdAt: now.addingTimeInterval(-86400),
                updatedAt: now.addingTimeInterval(-7200)
            ),
        ]
    }
}

public actor MockRecordingStore: RecordingStoreProtocol {
    private var items: [RecordingItem]
    private let baseDirectory: URL

    public init(
        initial: [RecordingItem] = MockRecordingStore.sampleRecordings(),
        baseDirectory: URL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("NotchPanelMockAudio", isDirectory: true)
    ) {
        self.items = initial
        self.baseDirectory = baseDirectory
    }

    public func loadAll() async throws -> [RecordingItem] {
        items.sorted { $0.createdAt > $1.createdAt }
    }

    public func upsert(_ item: RecordingItem) async throws {
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            items[idx] = item
        } else {
            items.insert(item, at: 0)
        }
    }

    public func delete(id: UUID) async throws {
        items.removeAll { $0.id == id }
    }

    public nonisolated func audioFileURL(for relativePath: String) -> URL {
        baseDirectory.appendingPathComponent(relativePath)
    }

    public static func sampleRecordings() -> [RecordingItem] {
        let now = Date()
        return [
            RecordingItem(
                title: "双音源录音防降音设计评审",
                groupName: "技术评审",
                relativeAudioPath: "recordings/mock-dual-review.m4a",
                durationSeconds: 184,
                sourceMode: .dual,
                transcript: "今天重点确认了双音源录音架构：系统声音走 CoreAudio Process Tap，麦克风禁用 VoiceProcessing 避免系统自动闪避压低外放音量，两条音轨独立采样后在软件混音器做平滑限幅输出 M4A。",
                createdAt: now.addingTimeInterval(-2400),
                processingStatus: .ready
            ),
            RecordingItem(
                title: "产品交互细节灵感",
                groupName: "产品",
                relativeAudioPath: "recordings/mock-ux-idea.m4a",
                durationSeconds: 62,
                sourceMode: .microphone,
                transcript: "刘海左侧固定 22pt 区域里同时放录音呼吸黄灯和两根竖条，AI 消息回复完成时走快速脉冲闪烁，和缓慢的录音呼吸灯一眼就能区分开。",
                createdAt: now.addingTimeInterval(-9800),
                processingStatus: .ready
            ),
        ]
    }
}

public actor MockClipboardStore: ClipboardStoreProtocol {
    private var items: [ClipboardItem]
    private let baseDirectory: URL

    public init(
        initial: [ClipboardItem] = MockClipboardStore.sampleItems(),
        baseDirectory: URL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("NotchPanelMockClipboard", isDirectory: true)
    ) {
        self.items = initial
        self.baseDirectory = baseDirectory
        Self.ensureSamplePNGs(in: baseDirectory)
    }

    private static func ensureSamplePNGs(in dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        writeGradientSamplePNG(
            to: dir.appendingPathComponent("mock-preview-1.png"),
            topRGB: (0.14, 0.26, 0.42),
            bottomRGB: (0.06, 0.08, 0.14),
            accentRGB: (0.36, 0.74, 0.92),
            accentCenter: (0.72, 0.65)
        )
        writeGradientSamplePNG(
            to: dir.appendingPathComponent("mock-preview-2.png"),
            topRGB: (0.10, 0.28, 0.25),
            bottomRGB: (0.05, 0.09, 0.11),
            accentRGB: (0.32, 0.78, 0.63),
            accentCenter: (0.30, 0.58)
        )
    }

    private static func writeGradientSamplePNG(
        to url: URL,
        topRGB: (CGFloat, CGFloat, CGFloat),
        bottomRGB: (CGFloat, CGFloat, CGFloat),
        accentRGB: (CGFloat, CGFloat, CGFloat),
        accentCenter: (CGFloat, CGFloat)
    ) {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        let width = 480
        let height = 300
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0, space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }

        let bgColors = [
            CGColor(red: topRGB.0, green: topRGB.1, blue: topRGB.2, alpha: 1),
            CGColor(red: bottomRGB.0, green: bottomRGB.1, blue: bottomRGB.2, alpha: 1),
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: height), end: CGPoint(x: width, y: 0), options: [])
        }

        let glowColors = [
            CGColor(red: accentRGB.0, green: accentRGB.1, blue: accentRGB.2, alpha: 0.65),
            CGColor(red: accentRGB.0, green: accentRGB.1, blue: accentRGB.2, alpha: 0.0),
        ] as CFArray
        if let radial = CGGradient(colorsSpace: cs, colors: glowColors, locations: [0, 1]) {
            let center = CGPoint(x: CGFloat(width) * accentCenter.0, y: CGFloat(height) * accentCenter.1)
            ctx.drawRadialGradient(radial, startCenter: center, startRadius: 8, endCenter: center, endRadius: 170, options: [])
        }

        // 模拟深色 UI 窗口截图几何层次，让网格图片预览更真实饱满
        ctx.setFillColor(CGColor(red: 0.09, green: 0.10, blue: 0.12, alpha: 0.78))
        let cardPath = CGPath(roundedRect: CGRect(x: 42, y: 44, width: 396, height: 212), cornerWidth: 16, cornerHeight: 16, transform: nil)
        ctx.addPath(cardPath)
        ctx.fillPath()
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
        ctx.setLineWidth(1.5)
        ctx.addPath(cardPath)
        ctx.strokePath()

        ctx.setFillColor(CGColor(red: accentRGB.0, green: accentRGB.1, blue: accentRGB.2, alpha: 0.75))
        ctx.fill(CGRect(x: 70, y: 196, width: 120, height: 10))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
        ctx.fill(CGRect(x: 70, y: 166, width: 280, height: 8))
        ctx.fill(CGRect(x: 70, y: 146, width: 220, height: 8))
        ctx.fill(CGRect(x: 70, y: 92, width: 155, height: 34))
        ctx.fill(CGRect(x: 242, y: 92, width: 155, height: 34))

        guard let cgImage = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, cgImage, nil)
        CGImageDestinationFinalize(dest)
    }

    public func loadRecent(limit: Int) async throws -> [ClipboardItem] {
        ClipboardItem.recent(items, limit: limit)
    }

    public func save(_ item: ClipboardItem, maxItems: Int) async throws {
        items.removeAll { $0.id == item.id }
        items.insert(item, at: 0)
        items = try await loadRecent(limit: maxItems)
    }

    public func setPinned(_ pinned: Bool, id: UUID) async throws {
        guard let index = items.firstIndex(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        items[index].isPinned = pinned
    }

    public func setFavoriteNote(_ note: String?, id: UUID) async throws {
        guard let index = items.firstIndex(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        items[index].favoriteNote = note
    }

    public func delete(id: UUID) async throws {
        items.removeAll { $0.id == id }
    }

    public func clearUnpinned(through cutoff: Date) async throws {
        items.removeAll { !$0.isProtected && $0.createdAt <= cutoff }
    }

    public func clearAll() async throws {
        items.removeAll { !$0.isProtected }
    }

    public nonisolated func imageFileURL(for relativePath: String) -> URL {
        baseDirectory.appendingPathComponent(relativePath)
    }

    public static func sampleItems() -> [ClipboardItem] {
        let now = Date()
        return [
            ClipboardItem(
                kind: .text,
                textContent: "codex exec -m gpt-6.3-astra -c model_reasoning_effort=\"medium\" -o docs/tasks/b1-summary.md",
                sourceAppName: "Terminal",
                createdAt: now.addingTimeInterval(-120),
                isPinned: true
            ),
            ClipboardItem(
                kind: .text,
                textContent: "右侧严格 0pt 贴合物理刘海，左侧固定 22pt 纯黑区域永不伸缩。展开与收起工作台时保持坐标绝对稳定。",
                sourceAppName: "Antigravity",
                createdAt: now.addingTimeInterval(-540)
            ),
            ClipboardItem(
                kind: .image,
                imageRelativePath: "mock-preview-1.png",
                imagePixelWidth: 1440,
                imagePixelHeight: 900,
                sourceAppName: "Preview",
                createdAt: now.addingTimeInterval(-1800)
            ),
            ClipboardItem(
                kind: .text,
                textContent: "AudioHardwareCreateProcessTap 采集系统混音，AVAudioEngine 禁用 VoiceProcessing 避免蓝牙降质和外放被压低。",
                sourceAppName: "Notes",
                createdAt: now.addingTimeInterval(-3200)
            ),
            ClipboardItem(
                kind: .text,
                textContent: "https://developer.apple.com/documentation/coreaudio/audiohardwarecreateprocesstap",
                sourceAppName: "Safari",
                createdAt: now.addingTimeInterval(-5400)
            ),
            ClipboardItem(
                kind: .image,
                imageRelativePath: "mock-preview-2.png",
                imagePixelWidth: 1280,
                imagePixelHeight: 800,
                sourceAppName: "CleanShot",
                createdAt: now.addingTimeInterval(-7200)
            ),
        ]
    }
}

public actor MockSettingsStore: SettingsStoreProtocol {
    private var settings: AppSettings
    private var secrets: [SecretAccount: String] = [
        .asrAPIKey: "mock-configured",
        .namingAPIKey: "mock-configured",
    ]
    private var launchAtLogin: Bool = false

    public init(initial: AppSettings = AppSettings()) {
        self.settings = initial
    }

    public func load() async -> AppSettings {
        settings
    }

    public func save(_ settings: AppSettings) async throws {
        self.settings = settings
    }

    public func saveSecret(_ value: String, for account: SecretAccount) async throws {
        secrets[account] = value
    }

    public func hasSecret(for account: SecretAccount) async -> Bool {
        !(secrets[account] ?? "").isEmpty
    }

    public func deleteSecret(for account: SecretAccount) async throws {
        secrets.removeValue(forKey: account)
    }

    public func setLaunchAtLogin(_ enabled: Bool) async throws {
        launchAtLogin = enabled
    }

    public nonisolated func isLaunchAtLoginEnabled() -> Bool {
        false
    }
}
