import Foundation

public enum AudioSourceMode: String, CaseIterable, Identifiable, Codable, Sendable, Hashable {
    case microphone
    case systemAudio
    case dual

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .microphone: return "仅麦克风"
        case .systemAudio: return "系统声音"
        case .dual: return "双音源"
        }
    }

    public var shortBadge: String {
        switch self {
        case .microphone: return "麦克风"
        case .systemAudio: return "系统"
        case .dual: return "双音源"
        }
    }
}

public struct AudioInputDevice: Identifiable, Codable, Sendable, Equatable {
    public var id: String { uid }
    public let uid: String
    public let name: String
    public let isBuiltIn: Bool
    public let isDefault: Bool

    public init(uid: String, name: String, isBuiltIn: Bool, isDefault: Bool) {
        self.uid = uid
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.isDefault = isDefault
    }
}

public enum RecordingProcessingStatus: Codable, Sendable, Equatable {
    case recording
    case saving
    case transcribing
    case naming
    case ready
    case failed(String)

    public var displayLabel: String {
        switch self {
        case .recording: return "录音中"
        case .saving: return "保存中"
        case .transcribing: return "转写收尾"
        case .naming: return "智能命名中"
        case .ready: return "已完成"
        case .failed: return "处理异常"
        }
    }
}

public enum ASRConnectionState: Codable, Sendable, Equatable {
    case idle
    case connecting
    case connected
    case reconnecting(attempt: Int)
    case failed(String)

    public var displayLabel: String {
        switch self {
        case .idle: return "未连接"
        case .connecting: return "连接转写中"
        case .connected: return "实时转写中"
        case .reconnecting(let attempt): return "转写重连中 (\(attempt)/5)"
        case .failed(let message): return message.isEmpty ? "转写中断" : message
        }
    }
}

/// 混音后的 16 kHz 单声道 Int16 数据。偏移相对于整条录音，WebSocket 重连时不清零。
public struct RecordingPCMChunk: Sendable {
    public let data: Data
    public let byteOffset: Int
    public let isPauseBoundary: Bool

    public init(data: Data, byteOffset: Int) {
        self.data = data
        self.byteOffset = byteOffset
        isPauseBoundary = false
    }

    /// 排在暂停前最后一个音频块之后，不计入录音时长。
    public init(pauseAt byteOffset: Int) {
        data = Data()
        self.byteOffset = byteOffset
        isPauseBoundary = true
    }
}

/// 以音频文件开头为零点。没有可靠起点的文字仍保留，只是不提供跳转。
public struct TranscriptSegment: Codable, Sendable, Equatable {
    public let text: String
    public let start: TimeInterval?
    public let end: TimeInterval?
    /// 仅在当前录音内有效的本地编号，不包含声纹信息。
    public let speakerID: String?

    public init(text: String, start: TimeInterval?, end: TimeInterval? = nil, speakerID: String? = nil) {
        self.text = text
        self.start = start
        self.end = end
        self.speakerID = speakerID
    }
}

public struct RecordingItem: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var title: String
    public var groupName: String
    public var relativeAudioPath: String
    public var durationSeconds: TimeInterval
    public var sourceMode: AudioSourceMode
    public var transcript: String
    public var transcriptSegments: [TranscriptSegment]?
    /// 用户对本条录音的命名。原始正文和各段定位始终保持原样。
    public var speakerNames: [String: String]?
    public var createdAt: Date
    public var processingStatus: RecordingProcessingStatus

    public init(
        id: UUID = UUID(),
        title: String,
        groupName: String = "录音",
        relativeAudioPath: String,
        durationSeconds: TimeInterval,
        sourceMode: AudioSourceMode,
        transcript: String = "",
        transcriptSegments: [TranscriptSegment]? = nil,
        speakerNames: [String: String]? = nil,
        createdAt: Date = Date(),
        processingStatus: RecordingProcessingStatus = .ready
    ) {
        self.id = id
        self.title = title
        self.groupName = groupName
        self.relativeAudioPath = relativeAudioPath
        self.durationSeconds = durationSeconds
        self.sourceMode = sourceMode
        self.transcript = transcript
        self.transcriptSegments = transcriptSegments
        self.speakerNames = speakerNames
        self.createdAt = createdAt
        self.processingStatus = processingStatus
    }
}

public struct CompletedRecordingFile: Sendable, Equatable {
    public let sessionID: UUID
    public let relativeAudioPath: String
    public let durationSeconds: TimeInterval
    public let sourceMode: AudioSourceMode
    public let createdAt: Date
    public let isPartial: Bool

    public init(
        sessionID: UUID,
        relativeAudioPath: String,
        durationSeconds: TimeInterval,
        sourceMode: AudioSourceMode,
        createdAt: Date = Date(),
        isPartial: Bool = false
    ) {
        self.sessionID = sessionID
        self.relativeAudioPath = relativeAudioPath
        self.durationSeconds = durationSeconds
        self.sourceMode = sourceMode
        self.createdAt = createdAt
        self.isPartial = isPartial
    }
}

public enum AudioRecorderEvent: Sendable, Equatable {
    case started(sessionID: UUID, sourceMode: AudioSourceMode)
    case paused(sessionID: UUID)
    case resumed(sessionID: UUID)
    case level(mic: Float, system: Float, mixed: Float, sessionID: UUID? = nil)
    case captureInterrupted(sessionID: UUID)
    case stopped(CompletedRecordingFile)
    case failed(String, sessionID: UUID? = nil)
}

public enum ASREvent: Sendable, Equatable {
    case status(ASRConnectionState)
    case transcript(finalText: String, interimText: String)
    case timedTranscript([TranscriptSegment], interimText: String)
    case audioGap
    case finished(finalText: String)
    case failed(String)
}

public enum SmartMetadataKind: String, Sendable, Equatable {
    case recording
    case note
}

public struct SmartMetadataResult: Codable, Sendable, Equatable {
    public let title: String
    public let groupName: String?

    public init(title: String, groupName: String? = nil) {
        self.title = title
        self.groupName = groupName
    }
}

public struct RecordingSummaryResult: Codable, Sendable, Equatable {
    public let title: String
    public let groupName: String
    public let markdownBody: String

    public init(title: String, groupName: String, markdownBody: String) {
        self.title = title
        self.groupName = groupName
        self.markdownBody = markdownBody
    }
}

public enum APIConnectionErrorCode: String, Codable, Sendable, Equatable {
    case auth
    case quota
    case model
    case denied
    case rate
    case timeout
    case notFound
    case endpoint
    case network
    case response
    case disabled
    case service

    public var localizedMessage: String {
        switch self {
        case .auth: return "密钥无效或鉴权失败"
        case .quota: return "账户余额不足或额度已耗尽"
        case .model: return "所选模型不可用或不存在"
        case .denied: return "无权访问该服务或工作空间"
        case .rate: return "请求触发限流，请稍后再试"
        case .timeout: return "连接超时，请检查网络"
        case .notFound: return "接口地址不存在"
        case .endpoint: return "服务地址格式无效或不被允许"
        case .network: return "网络连接失败"
        case .response: return "服务返回格式异常"
        case .disabled: return "请先开启该功能开关"
        case .service: return "远端服务返回错误"
        }
    }
}

public struct APIConnectionTestResult: Sendable, Equatable {
    public let ok: Bool
    public let errorCode: APIConnectionErrorCode?
    public let message: String

    public init(ok: Bool, errorCode: APIConnectionErrorCode? = nil, message: String) {
        self.ok = ok
        self.errorCode = errorCode
        self.message = message
    }

    public static func success(_ message: String = "连接正常") -> APIConnectionTestResult {
        APIConnectionTestResult(ok: true, errorCode: nil, message: message)
    }

    public static func failure(_ code: APIConnectionErrorCode, customMessage: String? = nil) -> APIConnectionTestResult {
        APIConnectionTestResult(ok: false, errorCode: code, message: customMessage ?? code.localizedMessage)
    }
}
