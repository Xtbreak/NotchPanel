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

struct RealtimeASRClient: Sendable {
    typealias Factory = @Sendable (URLRequest) -> any ASRSocket
    private let open: Factory
    private let live: Bool
    private let delay: @Sendable (Int) async throws -> Void
    private static let seconds = [1, 2, 4, 8, 15]

    init(open: Factory? = nil,
         delay: @escaping @Sendable (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.live = open == nil
        self.open = open ?? { LiveSocket($0) }
        self.delay = delay
    }

    private func connect(_ request: URLRequest, wire: RealtimeASRWire) async throws -> any ASRSocket {
        if live, wire.config.profileID != nil, let url = request.url {
            try await PublicURLValidator.checkResolution(url)
        }
        try Task.checkCancellation()
        return open(request)
    }

    private func handshake(_ socket: any ASRSocket, wire: RealtimeASRWire) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                try await socket.send(wire.startMessage())
                while true {
                    try Task.checkCancellation()
                    let event = try await ASRServerEvent.read(socket)
                    if event.type == wire.readyEvent { return }
                    if event.type == wire.closedEvent { throw CloudFailure(.response) }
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
        let wire = RealtimeASRWire(config: config)
        let socket = try await connect(wire.request(key: key), wire: wire)
        defer { socket.close() }
        try await withTaskCancellationHandler {
            try await handshake(socket, wire: wire)
        } onCancel: { socket.close() }
    }

    func run(_ pcm: AsyncStream<RecordingPCMChunk>, config: ASRConfig, key: String,
             output: AsyncStream<ASREvent>.Continuation) async throws {
        let wire = RealtimeASRWire(config: config)
        let request = try wire.request(key: key)
        let state = Transcription(output, wire: wire)
        output.yield(.status(.connecting))
        let producer = Task {
            for await data in pcm {
                guard !Task.isCancelled else { return }
                await state.append(data)
            }
            await state.endInput()
        }
        defer { producer.cancel() }
        var attempt = 0
        var interruption: CloudFailure?
        while true {
            if wire.isDoubao, try await !state.hasNextInterval(after: interruption) { return }
            if attempt > 0 {
                output.yield(.status(.reconnecting(attempt: attempt)))
                try await delay(Self.seconds[attempt - 1])
            }
            try Task.checkCancellation()
            let socket = try await connect(request, wire: wire)
            defer { socket.close() }
            do {
                try await withTaskCancellationHandler {
                    try await handshake(socket, wire: wire)
                    output.yield(.status(.connected))
                    try await state.exchange(socket)
                } onCancel: { socket.close() }
                if !wire.isDoubao { return }
                // 正常暂停收尾不消耗断线重试次数。等到下一段真实音频才新建会话。
                attempt = 0
                interruption = nil
            } catch {
                try Task.checkCancellation()
                let code = CloudFailure.classify(error)
                guard attempt < Self.seconds.count, [.network, .timeout, .rate, .service].contains(code)
                else { throw CloudFailure(code) }
                interruption = CloudFailure(code)
                attempt += 1
            }
        }
    }
}

// 每条录音独立持有队列和文本，重连只替换收发任务。
private actor Transcription {
    private let output: AsyncStream<ASREvent>.Continuation
    private let wire: RealtimeASRWire
    private var closing = false
    private var chunks: [RecordingPCMChunk] = []
    private var nextOffset = 0
    private var timeline = ASRMediaTimeline()
    private var transcript = ASRSegmentAssembler()
    private var speakers = DoubaoSpeakerMap()
    private var head = 0
    private var sequence = 0
    private var bytes = 0
    private let capacity = 960_000
    private var ended = false
    private var wake: AsyncStream<Void>.Continuation?
    private var interimID: String?
    private var interim = ""

    init(_ output: AsyncStream<ASREvent>.Continuation, wire: RealtimeASRWire) {
        self.output = output
        self.wire = wire
    }

    // 豆包在长时间没有音频输入时会自动断开。暂停时先收齐尾句，等待期间不占用连接。
    func hasNextInterval(after interruption: CloudFailure?) async throws -> Bool {
        let (signals, notify) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        wake = notify
        defer { wake = nil; notify.finish() }
        notify.yield(())
        for await _ in signals {
            try Task.checkCancellation()
            while head < chunks.count && chunks[head].isPauseBoundary { pop() }
            if head < chunks.count {
                if interruption != nil && (closing || !interim.isEmpty) { output.yield(.audioGap) }
                return true
            }
            if ended {
                // 所有音频都已发送却没有收到 session.closed，空连接不能替上一条确认成功。
                if let interruption { throw interruption }
                output.yield(.finished(finalText: transcript.text))
                return false
            }
        }
        throw CancellationError()
    }

    private func pop() {
        bytes -= chunks[head].data.count
        chunks[head] = .init(data: Data(), byteOffset: 0)
        sequence += 1
        head += 1
        if head == chunks.count || head >= 256 && head * 2 >= chunks.count {
            chunks.removeFirst(head)
            head = 0
        }
    }

    func append(_ input: RecordingPCMChunk) {
        if input.isPauseBoundary && wire.isDoubao {
            if head < chunks.count && chunks.last?.isPauseBoundary == true { return }
            chunks.append(input)
            wake?.yield(())
            return
        }
        guard !input.data.isEmpty else { return }
        let discarded = max(0, input.data.count - capacity)
        var lost = input.byteOffset != nextOffset || discarded > 0
        nextOffset = input.byteOffset + input.data.count
        let chunk = discarded == 0 ? input : RecordingPCMChunk(
            data: Data(input.data.suffix(capacity)), byteOffset: input.byteOffset + discarded)
        while bytes + chunk.data.count > capacity {
            pop()
            lost = true
        }
        chunks.append(chunk)
        bytes += chunk.data.count
        if lost { output.yield(.audioGap) }
        wake?.yield(())
    }

    func endInput() {
        ended = true
        wake?.yield(())
    }

    func exchange(_ socket: any ASRSocket) async throws {
        let (signals, notify) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        closing = false
        timeline = ASRMediaTimeline()
        transcript.reconnect()
        speakers.reconnect()
        interim = ""
        interimID = nil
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
                if chunks[head].isPauseBoundary { break }
                let id = sequence
                let audio = chunks[head].data.base64EncodedString()
                // send 挂起时已有可能收到 speech_started。失败重试时用原队头在新连接重新建表。
                timeline.sending(chunks[head])
                try await socket.send(RealtimeASRWire.message("input_audio_buffer.append", ["audio": audio]))
                // 发送期间队头可能已因溢出被丢弃。
                if id == sequence { pop() }
            }
            if head < chunks.count || ended {
                if head < chunks.count { pop() }
                closing = true
                try await socket.send(RealtimeASRWire.message(wire.closeEvent))
                try await Task.sleep(for: .seconds(15))
                throw CloudFailure(.timeout)
            }
        }
        throw CancellationError()
    }

    private func receiveText(_ socket: any ASRSocket) async throws {
        while true {
            try Task.checkCancellation()
            let event = try await ASRServerEvent.read(socket)
            switch event.type {
            case "input_audio_buffer.speech_started":
                guard let id = event.item_id,
                      transcript.update(id: id, start: timeline.time(ms: event.audio_start_ms?.value, isEnd: false))
                else { continue }
            case "input_audio_buffer.speech_stopped":
                guard let id = event.item_id,
                      transcript.update(id: id, end: timeline.time(ms: event.audio_end_ms?.value, isEnd: true))
                else { continue }
            case "conversation.item.input_audio_transcription.text",
                 "conversation.item.input_audio_transcription.partial":
                interim = event.partial_transcript ?? ((event.text ?? "") + (event.stash ?? ""))
                interimID = event.item_id
                output.yield(.transcript(finalText: transcript.text, interimText: interim))
                continue
            case "conversation.item.input_audio_transcription.completed":
                guard let id = event.item_id else {
                    throw CloudFailure(.response)
                }
                guard !transcript.completed(id) else { continue }
                let info = wire.separatesSpeakers ? event.extension : nil
                guard let text = event.transcript ?? event.text ?? info?.segments?.compactMap(\.text).joined()
                else { throw CloudFailure(.response) }
                // 按分句跳转。缺少语音边界时用首尾字词定位，保留服务端润色后的整句。
                if wire.isDoubao, let words = event.words {
                    let start = timeline.time(ms: words.first?.start_ms?.value, isEnd: false)
                    let end = timeline.time(ms: words.last?.end_ms?.value, isEnd: true)
                    _ = transcript.update(id: id, start: start)
                    _ = transcript.update(id: id, end: end)
                }
                let parts = speakers.split(text, info: info, timeline: timeline)
                guard transcript.update(id: id, text: text, parts: parts) else { continue }
                if interimID == nil || interimID == id {
                    interim = ""
                    interimID = nil
                }
            case wire.closedEvent:
                guard closing else { throw CloudFailure(.network) }
                if !wire.isDoubao { output.yield(.finished(finalText: transcript.text)) }
                return
            default: continue
            }
            if transcript.segments.contains(where: { $0.start != nil || $0.speakerID != nil }) {
                output.yield(.timedTranscript(transcript.segments, interimText: interim))
            } else {
                output.yield(.transcript(finalText: transcript.text, interimText: interim))
            }
        }
    }
}
