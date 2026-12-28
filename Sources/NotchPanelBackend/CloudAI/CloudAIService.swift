import Foundation
import NotchPanelCore

public struct CloudFailure: LocalizedError, Sendable {
    public let code: APIConnectionErrorCode
    public var errorDescription: String? { code.localizedMessage }

    init(_ code: APIConnectionErrorCode) { self.code = code }

    static func classify(_ error: Error) -> APIConnectionErrorCode {
        if let failure = error as? CloudFailure { return failure.code }
        return (error as? URLError)?.code == .timedOut ? .timeout : .network
    }

    static func remote(_ status: Int, _ body: String = "") -> CloudFailure {
        var s = body.lowercased()
        var status = status
        if let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any] {
            let error = json["error"] as? [String: Any] ?? json
            let code = error["code"].map { String(describing: $0) } ?? ""
            if status == 0 || status == 200 {
                status = error["status"] as? Int ?? json["status"] as? Int ?? Int(code) ?? status
            }
            s = [code, error["message"] as? String, error["type"] as? String, json["error"] as? String]
                .compactMap { $0 }.joined(separator: " ").lowercased()
        }
        func has(_ terms: String...) -> Bool { terms.contains { s.contains($0) } }
        if status == 401 { return CloudFailure(.auth) }
        if status == 402 || has("insufficient_quota", "insufficient balance", "insufficient_balance",
                                "余额不足", "额度不足", "arrearage", "insufficientquota", "quota exhausted", "quota exceeded", "quota_exceeded", "payment required") {
            return CloudFailure(.quota)
        }
        if has("model_not_found", "modelnotfound", "invalidmodel", "invalid_model", "模型不存在") ||
            (has("model", "模型") && has("not found", "does not exist", "不存在", "unavailable")) {
            return CloudFailure(.model)
        }
        switch status {
        case 403: return CloudFailure(.denied)
        case 429: return CloudFailure(.rate)
        case 408, 504: return CloudFailure(.timeout)
        case 404: return CloudFailure(.notFound)
        case 300..<400: return CloudFailure(.endpoint)
        default: break
        }
        if has("invalid_api_key", "invalidapikey", "invalid api key", "unauthorized", "authentication", "invalid api-key", "invalid_api-key") {
            return CloudFailure(.auth)
        }
        if has("authorization_error", "forbidden", "accessdenied", "permission", "access_denied") { return CloudFailure(.denied) }
        if has("rate_limit", "rate limit", "throttling", "ratelimit") { return CloudFailure(.rate) }
        if has("timeout", "timed out", "超时") { return CloudFailure(.timeout) }
        if has("invalid_request_error") && !has("session_expired", "session_closed", "session_conflict") {
            return CloudFailure(.response)
        }
        return CloudFailure(.service)
    }
}

public final class LiveCloudAIService: CloudAIServiceProtocol, @unchecked Sendable {
    typealias Reader = @Sendable (SecretAccount) async -> String?
    private let readSecret: Reader
    private let settings: KeychainAndSettingsStore?
    private let asr: RealtimeASRClient
    private let naming: SmartNamingClient

    public convenience init(readSecret: @escaping @Sendable (SecretAccount) async -> String?) {
        self.init(readSecret: readSecret, asr: .init(), naming: .init())
    }

    convenience init(settings: KeychainAndSettingsStore, naming: SmartNamingClient = .init()) {
        self.init(readSecret: { _ in nil }, asr: .init(), naming: naming, settings: settings)
    }

    init(readSecret: @escaping Reader, asr: RealtimeASRClient, naming: SmartNamingClient,
         settings: KeychainAndSettingsStore? = nil) {
        self.settings = settings
        self.readSecret = readSecret
        self.asr = asr
        self.naming = naming
    }

    private func key(_ request: KeychainAndSettingsStore.Request, _ override: String? = nil, probe: Bool = false) async throws -> String {
        var value = override?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if value.isEmpty {
            let token: String?
            if let settings { token = try await settings.credential(for: request, probe: probe) }
            else { token = await readSecret(request.account) }
            value = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        try Task.checkCancellation()
        guard !value.isEmpty, value.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw CloudFailure(.auth)
        }
        return value
    }

    public func startRealtimeASR(sessionID: UUID, pcmStream: AsyncStream<RecordingPCMChunk>,
                                 config: ASRConfig) -> AsyncStream<ASREvent> {
        AsyncStream { output in
            let worker = Task {
                defer { output.finish() }
                do {
                    guard config.enabled else { throw CloudFailure(.disabled) }
                    let token = try await key(.asr(config))
                    try await asr.run(pcmStream, config: config, key: token, output: output)
                } catch {
                    guard !Task.isCancelled else { return }
                    let message = CloudFailure.classify(error).localizedMessage
                    output.yield(.status(.failed(message)))
                    output.yield(.failed(message))
                }
            }
            output.onTermination = { _ in worker.cancel() }
        }
    }

    public func generateSmartMetadata(text: String, kind: SmartMetadataKind,
                                      config: NamingAPIConfig) async throws -> SmartMetadataResult {
        try await generateSmartMetadata(text: text, kind: kind, existingCategories: [], config: config)
    }

    public func generateSmartMetadata(text: String, kind: SmartMetadataKind, existingCategories: [String],
                                      config: NamingAPIConfig) async throws -> SmartMetadataResult {
        guard config.enabled else { throw CloudFailure(.disabled) }
        return try await naming.request(text: text, kind: kind, existingCategories: existingCategories,
                                        config: config, key: key(.naming(config)))
    }

    public func summarizeRecordingToNote(transcript: String, recordingTitle: String,
                                         prompt: SummaryPromptPreset, config: NamingAPIConfig) async throws -> RecordingSummaryResult {
        guard config.enabled else { throw CloudFailure(.disabled) }
        guard !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CloudFailure(.response)
        }
        return try await naming.summarize(transcript: transcript, recordingTitle: recordingTitle,
                                          prompt: prompt, config: config, key: key(.naming(config)))
    }

    public func testASRConnection(overrideKey: String?, config: ASRConfig) async -> APIConnectionTestResult {
        guard config.enabled else { return .failure(.disabled) }
        do {
            try await asr.probe(config: config, key: key(.asr(config), overrideKey, probe: true))
            return .success()
        } catch { return .failure(CloudFailure.classify(error)) }
    }

    public func testNamingConnection(overrideKey: String?, config: NamingAPIConfig) async -> APIConnectionTestResult {
        guard config.enabled else { return .failure(.disabled) }
        do {
            _ = try await naming.request(text: nil, kind: .note, config: config, key: key(.naming(config), overrideKey, probe: true))
            return .success()
        } catch { return .failure(CloudFailure.classify(error)) }
    }
}
