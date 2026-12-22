import Foundation
import NotchPanelCore

protocol ASRSocket: Sendable {
    func send(_ text: String) async throws
    func receive() async throws -> String
    func close()
}

private final class LiveSocket: ASRSocket {
    private let session: URLSession
    private let task: URLSessionWebSocketTask

    init(_ request: URLRequest) {
        session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        task = session.webSocketTask(with: request)
        task.resume()
    }

    func send(_ text: String) async throws {
        do { try await task.send(.string(text)) }
        catch { throw mapped(error) }
    }

    func receive() async throws -> String {
        do {
            switch try await task.receive() {
            case .string(let text): return text
            case .data(let data): return String(decoding: data, as: UTF8.self)
            @unknown default: throw CloudFailure(.response)
            }
        } catch { throw mapped(error) }
    }

    private func mapped(_ error: Error) -> CloudFailure {
        if let http = task.response as? HTTPURLResponse, http.statusCode >= 300 {
            return CloudFailure.remote(http.statusCode)
        }
        return CloudFailure(CloudFailure.classify(error))
    }

    func close() {
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }
}

private struct ServerEvent: Decodable {
    let type: String
    let item_id: String?
    let text: String?
    let stash: String?
    let transcript: String?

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

struct DashScopeRealtimeASRClient: Sendable {
    typealias Factory = @Sendable (URLRequest) -> any ASRSocket
    private let open: Factory
    private let delay: @Sendable (Int) async throws -> Void
    private static let seconds = [1, 2, 4, 8, 15]

    init(open: @escaping Factory = { LiveSocket($0) },
         delay: @escaping @Sendable (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.open = open
        self.delay = delay
    }

    private func request(_ config: ASRConfig, _ key: String) throws -> URLRequest {
        var parts = URLComponents()
        parts.scheme = "wss"
        parts.host = config.region.host
        parts.path = "/api-ws/v1/realtime"
        parts.queryItems = [.init(name: "model", value: config.model), .init(name: "heartbeat", value: "true")]
        guard let url = parts.url else { throw CloudFailure(.endpoint) }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("realtime=v1", forHTTPHeaderField: "OpenAI-Beta")
        let workspace = config.workspaceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard workspace.rangeOfCharacter(from: .controlCharacters) == nil else { throw CloudFailure(.endpoint) }
        if !workspace.isEmpty { request.setValue(workspace, forHTTPHeaderField: "X-DashScope-WorkSpace") }
        return request
    }

    fileprivate static func message(_ type: String, _ fields: [String: Any] = [:]) throws -> String {
        var object = fields
        object["event_id"] = "event_" + UUID().uuidString
        object["type"] = type
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private func handshake(_ socket: any ASRSocket) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                let session: [String: Any] = [
                    "modalities": ["text"], "input_audio_format": "pcm", "sample_rate": 16000,
                    "turn_detection": ["type": "server_vad"]
                ]
                try await socket.send(Self.message("session.update", ["session": session]))
                while true {
                    try Task.checkCancellation()
                    let event = try await ServerEvent.read(socket)
                    if event.type == "session.updated" { return }
                    if event.type == "session.finished" { throw CloudFailure(.response) }
                }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(10))
                throw CloudFailure(.timeout)
            }
            do { try await group.next() }
            catch {
                socket.close()
                throw error
            }
        }
    }

    func probe(config: ASRConfig, key: String) async throws {
        let socket = open(try request(config, key))
        defer { socket.close() }
        try await withTaskCancellationHandler {
            try await handshake(socket)
        } onCancel: { socket.close() }
    }

    func run(_ pcm: AsyncStream<Data>, config: ASRConfig, key: String,
             output: AsyncStream<ASREvent>.Continuation) async throws {
        let request = try request(config, key)
        let state = Transcription(output)
        output.yield(.status(.connecting))
        let producer = Task {
            for await data in pcm {
                guard !Task.isCancelled else { return }
                await state.append(data)
            }
            await state.endInput()
        }
        defer { producer.cancel() }
        for attempt in 0...Self.seconds.count {
            if attempt > 0 {
                output.yield(.status(.reconnecting(attempt: attempt)))
                try await delay(Self.seconds[attempt - 1])
            }
            try Task.checkCancellation()
            let socket = open(request)
            defer { socket.close() }
            do {
                try await withTaskCancellationHandler {
                    try await handshake(socket)
                    output.yield(.status(.connected))
                    try await state.exchange(socket)
                } onCancel: { socket.close() }
                return
            } catch {
                try Task.checkCancellation()
                let code = CloudFailure.classify(error)
                guard attempt < Self.seconds.count, [.network, .timeout, .rate, .service].contains(code)
                else { throw CloudFailure(code) }
            }
        }
    }
}

// 每条录音独立持有队列和文本，重连只替换收发任务。
private actor Transcription {
    private let output: AsyncStream<ASREvent>.Continuation
    private var chunks: [Data] = []
    private var head = 0
    private var sequence = 0
    private var bytes = 0
    private let capacity = 960_000
    private var ended = false
    private var wake: AsyncStream<Void>.Continuation?
    private var seen = Set<String>()
    private var finalText = ""
    private var interim = ""

    init(_ output: AsyncStream<ASREvent>.Continuation) { self.output = output }

    private func pop() {
        bytes -= chunks[head].count
        chunks[head] = Data()
        sequence += 1
        head += 1
        if head == chunks.count || head >= 256 && head * 2 >= chunks.count {
            chunks.removeFirst(head)
            head = 0
        }
    }

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        var lost = data.count > capacity
        let chunk = lost ? Data(data.suffix(capacity)) : data
        while bytes + chunk.count > capacity {
            pop()
            lost = true
        }
        chunks.append(chunk)
        bytes += chunk.count
        if lost { output.yield(.audioGap) }
        wake?.yield(())
    }

    func endInput() {
        ended = true
        wake?.yield(())
    }

    func exchange(_ socket: any ASRSocket) async throws {
        let (signals, notify) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        wake = notify
        notify.yield(())
        defer { wake = nil; notify.finish() }
        try await withThrowingTaskGroup(of: Void.self) { group in
            defer {
                group.cancelAll()
                socket.close()
            }
            group.addTask { try await self.sendAudio(socket, signals) }
            group.addTask { try await self.receiveText(socket) }
            try await group.next()
        }
    }

    private func sendAudio(_ socket: any ASRSocket, _ signals: AsyncStream<Void>) async throws {
        for await _ in signals {
            while head < chunks.count {
                try Task.checkCancellation()
                let id = sequence
                let audio = chunks[head].base64EncodedString()
                try await socket.send(DashScopeRealtimeASRClient.message("input_audio_buffer.append", ["audio": audio]))
                // 发送期间队头可能已因溢出被丢弃。
                if id == sequence { pop() }
            }
            if ended {
                try await socket.send(DashScopeRealtimeASRClient.message("session.finish"))
                try await Task.sleep(for: .seconds(15))
                throw CloudFailure(.timeout)
            }
        }
        throw CancellationError()
    }

    private func receiveText(_ socket: any ASRSocket) async throws {
        while true {
            try Task.checkCancellation()
            let event = try await ServerEvent.read(socket)
            switch event.type {
            case "conversation.item.input_audio_transcription.text":
                interim = (event.text ?? "") + (event.stash ?? "")
            case "conversation.item.input_audio_transcription.completed":
                guard let id = event.item_id, let text = event.transcript ?? event.text else {
                    throw CloudFailure(.response)
                }
                guard seen.insert(id).inserted else { continue }
                finalText += text
                interim = ""
            case "session.finished":
                guard ended, bytes == 0 else { throw CloudFailure(.network) }
                output.yield(.finished(finalText: finalText))
                return
            default: continue
            }
            output.yield(.transcript(finalText: finalText, interimText: interim))
        }
    }
}
