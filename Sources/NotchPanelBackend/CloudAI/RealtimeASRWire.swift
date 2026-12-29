import Foundation
import NotchPanelCore

/// 两端共用音频流、重连和时间映射，仅协议、鉴权和事件名不同。
struct RealtimeASRWire: Sendable {
    let config: ASRConfig

    var isDoubao: Bool { config.dialect == .doubao }
    var separatesSpeakers: Bool { isDoubao && config.profileID == nil && config.doubaoSpeakerDiarization }
    var readyEvent: String { isDoubao ? "session.created" : "session.updated" }
    var closeEvent: String { isDoubao ? "session.close" : "session.finish" }
    var closedEvent: String { isDoubao ? "session.closed" : "session.finished" }

    func validateProfile() throws {
        guard config.profileID != nil else { return }
        guard let profile = config.profile, profile.isValid,
              let url = profile.socketURL, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { throw CloudFailure(.endpoint) }
        parts.scheme = "https"
        _ = try PublicURLValidator.validate(parts.string ?? "")
    }

    func request(key: String) throws -> URLRequest {
        try validateProfile()
        var parts = URLComponents()
        if let url = config.profile?.socketURL, let custom = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts = custom
        } else {
            parts.scheme = "wss"
            parts.host = config.host
            parts.path = isDoubao ? "/api/v3/speech-to-text/realtime" : "/api-ws/v1/realtime"
        }
        if !isDoubao {
            parts.queryItems = [.init(name: "model", value: config.activeModel), .init(name: "heartbeat", value: "true")]
        }
        guard let url = parts.url else { throw CloudFailure(.endpoint) }
        var request = URLRequest(url: url, timeoutInterval: 10)
        if isDoubao {
            request.setValue(key, forHTTPHeaderField: "X-Api-Key")
        } else {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            request.setValue("realtime=v1", forHTTPHeaderField: "OpenAI-Beta")
            let workspace = config.profileID == nil ? config.workspaceID.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            guard workspace.rangeOfCharacter(from: .controlCharacters) == nil else { throw CloudFailure(.endpoint) }
            if !workspace.isEmpty { request.setValue(workspace, forHTTPHeaderField: "X-DashScope-WorkSpace") }
        }
        return request
    }

    func startMessage() throws -> String {
        if isDoubao {
            let input: [String: Any] = [
                "format": ["type": "pcm", "rate": 16_000],
                "transcription": ["model": config.activeModel, "delay": "high"],
                "turn_detection": ["type": "server_vad", "silence_duration_ms": 800]
            ]
            // 仅内置豆包实时接口启用分离。兼容协议服务未必接受此字段。
            var options = ["enable_ddc": config.profile?.smoothing ?? config.doubaoSmoothing,
                           "show_words_timestamps": true]
            if separatesSpeakers { options["enable_speaker_info"] = true }
            // 火山引擎实时协议中 extension 与 session 同级。
            return try Self.message("session.create", [
                "session": ["type": "transcription", "audio": ["input": input]],
                "extension": ["request": options]
            ])
        }
        let session: [String: Any] = [
            "modalities": ["text"], "input_audio_format": "pcm", "sample_rate": 16_000,
            "turn_detection": ["type": "server_vad"]
        ]
        return try Self.message("session.update", ["session": session])
    }

    static func message(_ type: String, _ fields: [String: Any] = [:]) throws -> String {
        var object = fields
        object["event_id"] = "event_" + UUID().uuidString
        object["type"] = type
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }
}

// 词时间可能包含小数。异常时间只降级对应的定位，不应丢弃识别正文。
struct ASRMilliseconds: Decodable {
    let value: Int?
    init(from decoder: Decoder) throws {
        let number = try? decoder.singleValueContainer().decode(Double.self)
        value = number.flatMap { $0 >= 0 ? Int(exactly: $0.rounded()) : nil }
    }
}

struct ASRServerEvent: Decodable {
    struct Word: Decodable {
        let start_ms: ASRMilliseconds?
        let end_ms: ASRMilliseconds?
    }
    let audio_start_ms: ASRMilliseconds?
    let audio_end_ms: ASRMilliseconds?
    let type: String
    let item_id: String?
    let text: String?
    let stash: String?
    let transcript: String?
    let partial_transcript: String?
    let words: [Word]?
    let `extension`: DoubaoSpeakerInfo?

    static func read(_ socket: any ASRSocket) async throws -> Self {
        let raw = try await socket.receive()
        guard let event = try? JSONDecoder().decode(Self.self, from: Data(raw.utf8)) else {
            throw CloudFailure(.response)
        }
        if event.type == "error" || event.type == "failed" || event.type.hasSuffix(".failed") {
            throw CloudFailure.remote(0, raw)
        }
        return event
    }
}
