import Foundation
import Testing
import NotchPanelCore
@testable import NotchPanelBackend

private typealias Object = [String: Any]

private final class Box<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ initial: T) { value = initial }
    func change<R>(_ work: (inout T) -> R) -> R { lock.withLock { work(&value) } }
    var current: T { change { $0 } }
}

private final class Socket: ASRSocket {
    let pipe = AsyncThrowingStream<String, Error>.makeStream()
    let sent = Box<[String]>([])
    let welcome: String?
    let replies: [String]

    private let failureOffset: Int?

    init(_ welcome: String? = #"{"type":"session.updated"}"#, replies: [String] = [], failAppend: Int? = nil) {
        failureOffset = failAppend
        self.welcome = welcome
        self.replies = replies
    }

    func send(_ text: String) async throws {
        let json = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object
        sent.change { $0.append(text) }
        switch json?["type"] as? String {
        case "session.update":
            if let welcome { pipe.continuation.yield(welcome) }
            else { pipe.continuation.finish(throwing: URLError(.networkConnectionLost)) }
        case "input_audio_buffer.append":
            if let failureOffset, messages.count == failureOffset + 1 { throw URLError(.networkConnectionLost) }
        case "session.finish":
            for reply in replies { pipe.continuation.yield(reply) }
            pipe.continuation.yield(#"{"type":"session.finished"}"#)
        default: break
        }
    }

    func receive() async throws -> String {
        var iterator = pipe.stream.makeAsyncIterator()
        guard let text = try await iterator.next() else { throw URLError(.networkConnectionLost) }
        return text
    }

    func close() { pipe.continuation.finish() }

    var messages: [Object] {
        sent.current.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? Object }
    }
}

private func offline(_ asr: RealtimeASRClient = .init(open: { _ in Socket() }),
                     http: @escaping SmartNamingClient.Transport = { _ in throw URLError(.badURL) })
    -> LiveCloudAIService {
    LiveCloudAIService(readSecret: { _ in UUID().uuidString }, asr: asr, naming: .init(transport: http))
}

private func response(_ content: String) throws -> (Data, Int) {
    (try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]]), 200)
}

@Suite("CloudAITests")
struct CloudAITests {
    @Test func publicAddresses() throws {
        for host in ["198.18.0.108", "localhost", "a.local", "foo.localhost", "127.2.3.4", "127.1", "2130706433",
                     "0x7f000001", "010.0.0.1", "10.0.0.1", "172.16.1.1", "172.31.255.255",
                     "192.168.1.2", "169.254.169.254", "0.0.0.0", "100.64.0.1", "[::1]", "[::]",
                     "[fc00::1]", "[fd00::1]", "[fe80::1]", "[::ffff:127.0.0.1]", "a..com",
                     "foo_bar.com", "user@api.example.com", "a.com:65536"] {
            #expect(throws: CloudFailure.self) { try PublicURLValidator.validate("https://\(host)/v1") }
        }
        #expect(throws: CloudFailure.self) { try PublicURLValidator.validate("http://api.example.com") }
        for host in ["api.deepseek.com", "8.8.8.8", "[2606:4700:4700::1111]", "172.32.0.1"] {
            _ = try PublicURLValidator.validate("https://\(host)/v1")
        }
    }

    @Test func fakeIPResolution() {
        let host = "api.deepseek.com"
        for ip in ["198.18.0.108", "198.19.255.255"] {
            #expect(PublicURLValidator.isAllowedResolvedAddress(ip, forHost: host))
        }
        for ip in ["127.0.0.1", "10.0.0.1", "172.31.0.1", "192.168.1.1", "169.254.169.254", "::1", "fe80::1"] {
            #expect(!PublicURLValidator.isAllowedResolvedAddress(ip, forHost: host))
        }
        for literal in ["198.18.0.108", "8.8.8.8", "2606:4700:4700::1111", "a.local"] {
            #expect(!PublicURLValidator.isAllowedResolvedAddress("198.18.0.108", forHost: literal))
        }
    }

    @Test func transcription() async throws {
        let completed = #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"你好"}"#
        let socket = Socket(replies: [
            #"{"type":"conversation.item.input_audio_transcription.text","text":"你","stash":"好"}"#,
            completed, completed,
            #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"b","transcript":"！"}"#
        ])
        let service = offline(.init(open: { _ in socket }))
        let pcm = AsyncStream<RecordingPCMChunk> { $0.yield(.init(data: Data([1, 2]), byteOffset: 0)); $0.finish() }
        let events = service.startRealtimeASR(sessionID: UUID(), pcmStream: pcm, config: .init())
        let results = await events.reduce(into: [ASREvent]()) { $0.append($1) }
        #expect(results == [.status(.connecting), .status(.connected),
                            .transcript(finalText: "", interimText: "你好"),
                            .transcript(finalText: "你好", interimText: ""),
                            .transcript(finalText: "你好！", interimText: ""), .finished(finalText: "你好！")])
        let messages = socket.messages
        #expect(messages.compactMap { $0["type"] as? String } ==
                ["session.update", "input_audio_buffer.append", "session.finish"])
        let session = try #require(messages.first?["session"] as? Object)
        #expect(session["sample_rate"] as? Int == 16000)
        #expect(session["input_audio_format"] as? String == "pcm")
        #expect(messages.compactMap { $0["audio"] as? String } == ["AQI="])
    }

    @Test("按 item_id 配对，迟到、乱序和重复的定稿不会打乱原文")
    func timedTranscript() async throws {
        let first = #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"甲。"}"#
        let socket = Socket(replies: [
            #"{"type":"input_audio_buffer.speech_started","item_id":"a","audio_start_ms":64}"#,
            #"{"type":"input_audio_buffer.speech_stopped","item_id":"a","audio_end_ms":800}"#,
            #"{"type":"input_audio_buffer.speech_started","item_id":"b","audio_start_ms":1100}"#,
            #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"b","transcript":"乙。"}"#,
            first, first,
            #"{"type":"input_audio_buffer.speech_stopped","item_id":"b","audio_end_ms":1500}"#,
            #"{"type":"input_audio_buffer.speech_started","item_id":"c","audio_start_ms":"bad"}"#,
            #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"c","transcript":"未定时"}"#
        ])
        let pcm = AsyncStream<RecordingPCMChunk> {
            $0.yield(.init(data: Data(count: 64_000), byteOffset: 0))
            $0.finish()
        }
        let events = offline(.init(open: { _ in socket })).startRealtimeASR(sessionID: UUID(), pcmStream: pcm, config: .init())
        let results = await events.reduce(into: [ASREvent]()) { $0.append($1) }
        #expect(results.suffix(2) == [
            .timedTranscript([.init(text: "甲。", start: 0.064, end: 0.8),
                              .init(text: "乙。", start: 1.1, end: 1.5),
                              .init(text: "未定时", start: nil)], interimText: ""),
            .finished(finalText: "甲。乙。未定时")])
        #expect(results.count == 7)
    }

    @Test("重连使用首个未发音频的文件位置，连接内的 item_id 可以重用")
    func timedReconnect() async {
        let start = #"{"type":"input_audio_buffer.speech_started","item_id":"a","audio_start_ms":100}"#
        let end = #"{"type":"input_audio_buffer.speech_stopped","item_id":"a","audio_end_ms":480}"#
        let first = Socket()
        let second = Socket(replies: [start, end,
            #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"续录"}"#])
        let count = Box(0)
        let client = RealtimeASRClient(open: { _ in
            count.change { $0 += 1; return $0 == 1 ? first : second }
        }, delay: { _ in })
        let pcm = AsyncStream<RecordingPCMChunk>.makeStream()
        let events = offline(client).startRealtimeASR(sessionID: UUID(), pcmStream: pcm.stream, config: .init())
        var results: [ASREvent] = []
        for await event in events {
            results.append(event)
            switch event {
            case .status(.connected) where count.current == 1:
                pcm.continuation.yield(.init(data: Data(count: 32_000), byteOffset: 0))
                for _ in 0..<300 where first.messages.count < 2 { try? await Task.sleep(for: .milliseconds(2)) }
                first.pipe.continuation.yield(start)
                first.pipe.continuation.yield(end)
                first.pipe.continuation.yield(
                    #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"之前"}"#)
                first.pipe.continuation.finish(throwing: URLError(.networkConnectionLost))
            case .status(.reconnecting(attempt: 1)):
                // 恢复后缓冲区只容纳末 30 秒，这里另有 2 秒被挤出。
                pcm.continuation.yield(.init(data: Data(count: 32_000 * 32), byteOffset: 32_000))
                pcm.continuation.finish()
            default: break
            }
        }
        #expect(results.contains(.audioGap))
        #expect(results.suffix(2) == [
            .timedTranscript([.init(text: "之前", start: 0.1, end: 0.48),
                              .init(text: "续录", start: 3.1, end: 3.48)], interimText: ""),
            .finished(finalText: "之前续录")])
        #expect(count.current == 2)
    }

    @Test("发送失败的队头在新连接重试，偏移既不回零也不重复累加")
    func sendFailureClock() async {
        let first = Socket(failAppend: 2)
        let second = Socket(replies: [
            #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"继续"}"#,
            #"{"type":"input_audio_buffer.speech_started","item_id":"a","audio_start_ms":65}"#,
            #"{"type":"input_audio_buffer.speech_stopped","item_id":"a","audio_end_ms":401}"#
        ])
        let opens = Box(0)
        let service = offline(.init(open: { _ in
            opens.change { $0 += 1; return $0 == 1 ? first : second }
        }, delay: { _ in }))
        let pcm = AsyncStream<RecordingPCMChunk> {
            $0.yield(.init(data: Data(count: 32_000), byteOffset: 0))
            $0.yield(.init(data: Data(count: 16_000), byteOffset: 32_000))
            $0.finish()
        }
        let events = service.startRealtimeASR(sessionID: UUID(), pcmStream: pcm, config: .init())
        let results = await events.reduce(into: [ASREvent]()) { $0.append($1) }
        #expect(opens.current == 2)
        #expect(results.suffix(2) == [
            .timedTranscript([.init(text: "继续", start: 1.065, end: 1.401)], interimText: ""),
            .finished(finalText: "继续")])
    }

    @Test func reconnectBuffer() async {
        let first = Socket(), second = Socket()
        let count = Box(0)
        let gate = AsyncStream<Void>.makeStream()
        let client = RealtimeASRClient(open: { _ in
            count.change { $0 += 1; return $0 == 1 ? first : second }
        }, delay: { _ in for await _ in gate.stream {} })
        let pcm = AsyncStream<RecordingPCMChunk>.makeStream()
        let events = offline(client).startRealtimeASR(sessionID: UUID(), pcmStream: pcm.stream, config: .init())
        var results: [ASREvent] = []
        let retained = Data(repeating: 7, count: 960_000)
        for await event in events {
            results.append(event)
            switch event {
            case .status(.connected) where count.current == 1:
                first.pipe.continuation.yield(#"{"type":"conversation.item.input_audio_transcription.text","text":"未完"}"#)
                first.pipe.continuation.finish(throwing: URLError(.networkConnectionLost))
            case .status(.reconnecting(attempt: 1)):
                pcm.continuation.yield(.init(data: Data([1, 2]), byteOffset: 0))
                pcm.continuation.yield(.init(data: retained, byteOffset: 2))
                pcm.continuation.finish()
            case .audioGap: gate.continuation.finish()
            default: break
            }
        }
        #expect(results == [.status(.connecting), .status(.connected), .transcript(finalText: "", interimText: "未完"),
                            .status(.reconnecting(attempt: 1)), .audioGap, .status(.connected), .finished(finalText: "")])
        let audio = second.messages.compactMap { $0["audio"] as? String }
        let matches = audio == [retained.base64EncodedString()]
        #expect(matches)
    }

    @Test func retryLimit() async {
        let delays = Box<[Int]>([])
        let attempts = Box(0)
        let client = RealtimeASRClient(open: { _ in
            attempts.change { $0 += 1 }
            return Socket(nil)
        }, delay: { seconds in delays.change { $0.append(seconds) } })
        let stream = offline(client).startRealtimeASR(sessionID: UUID(), pcmStream: .init { $0.finish() }, config: .init())
        let results = await stream.reduce(into: [ASREvent]()) { $0.append($1) }
        #expect(attempts.current == 6)
        #expect(delays.current == [1, 2, 4, 8, 15])
        #expect(results.last == .failed(APIConnectionErrorCode.network.localizedMessage))
    }

    @Test func handshakeOnly() async {
        let socket = Socket()
        let token = UUID().uuidString
        let client = RealtimeASRClient(open: { request in
            #expect(request.timeoutInterval == 10)
            #expect(request.url?.absoluteString ==
                    "wss://dashscope-intl.aliyuncs.com/api-ws/v1/realtime?model=qwen3-asr-flash-realtime&heartbeat=true")
            #expect(request.value(forHTTPHeaderField: "OpenAI-Beta") == "realtime=v1")
            #expect(request.value(forHTTPHeaderField: "X-DashScope-WorkSpace") == "space")
            let authorized = request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token
            #expect(authorized)
            return socket
        })
        let config = ASRConfig(region: .international, workspaceID: "space")
        let result = await offline(client).testASRConnection(overrideKey: token, config: config)
        #expect(result.ok)
        #expect(socket.messages.compactMap { $0["type"] as? String } == ["session.update"])
        for (code, expected) in [("InvalidApiKey", APIConnectionErrorCode.auth), ("ModelNotFound", .model),
                                 ("Throttling", .rate), ("AccessDenied", .denied), ("Arrearage", .quota)] {
            let failure = Socket(#"{"type":"error","error":{"code":"\#(code)","message":"\#(token)"}}"#)
            let service = offline(.init(open: { _ in failure }))
            let outcome = await service.testASRConnection(overrideKey: token, config: .init())
            #expect(outcome == .failure(expected))
        }
    }

    @Test func failedEventAndDisabledService() async {
        let socket = Socket(#"{"type":"conversation.item.input_audio_transcription.failed","error":{"code":401}}"#)
        let service = offline(.init(open: { _ in socket }))
        #expect(await service.testASRConnection(overrideKey: nil, config: .init()) == .failure(.auth))
        #expect(await service.testASRConnection(overrideKey: nil, config: .init(enabled: false)) == .failure(.disabled))
        #expect(await service.testNamingConnection(overrideKey: nil, config: .init(enabled: false)) == .failure(.disabled))
        #expect(await service.testNamingConnection(overrideKey: nil, config: .init(baseURL: "https://localhost")) == .failure(.endpoint))
    }

    @Test func naming() async throws {
        for deepSeek in [true, false] {
            let service = offline { request in
                #expect(request.httpMethod == "POST")
                #expect(request.timeoutInterval == 15)
                #expect(request.url?.path == "/v1/chat/completions")
                let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? Object
                #expect(body?["model"] as? String == "deepseek-chat")
                #expect((body?["response_format"] as? Object)?["type"] as? String == "json_object")
                let thinking = (body?["thinking"] as? Object)?["type"] as? String
                #expect(thinking == (deepSeek ? "disabled" : nil))
                let raw = #"{"title":"周会","group":"项目"}"#
                return try response(deepSeek ? "```json\n\(raw)\n```" : raw)
            }
            let url = deepSeek ? "https://api.deepseek.com/v1/" : "https://api.example.com/v1/chat/completions"
            let result = try await service.generateSmartMetadata(text: "周会记录", kind: .recording, config: .init(
                baseURL: "  \(url) \n", model: " deepseek-chat\t"
            ))
            #expect(result == SmartMetadataResult(title: "周会", groupName: "项目"))
        }
    }

    @Test func smartNamingWithExistingCategories() async throws {
        let categories = (1...20).map { "类别\($0)" }
        let service: any CloudAIServiceProtocol = offline { request in
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? Object
            let messages = try #require(body?["messages"] as? [[String: String]])
            let prompt = try #require(messages.first { $0["role"] == "system" }?["content"])
            #expect(prompt.contains("只返回 JSON，字段为 title 和 group。"))
            let list = categories.joined(separator: "、")
            #expect(prompt.hasSuffix("已有类别：[\(list)]，请优先从中选择最匹配的一个作为 group；仅当都不合适时再拟 2-6 字简短新类别。"))
            return try response(#"{"title":"周会","group":"类别2"}"#)
        }
        let result = try await service.generateSmartMetadata(
            text: "周会记录", kind: .recording,
            existingCategories: [" \n", " 类别1 ", ""] + categories + ["类别21"], config: .init())
        #expect(result == SmartMetadataResult(title: "周会", groupName: "类别2"))
    }

    @Test func recordingSummary() async throws {
        let prompt = SummaryPromptPreset(name: " 周会纪要 ", summary: "", systemPrompt: "按负责人整理行动项")
        let markdown = "#  发布计划  \n\n- 周五上线"
        let service = offline { request in
            #expect(request.timeoutInterval == 45)
            #expect(request.url?.absoluteString == "https://api.deepseek.com/v1/chat/completions")
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? Object
            #expect(body?["model"] as? String == "deepseek-chat")
            #expect((body?["thinking"] as? Object)?["type"] as? String == "disabled")
            #expect(body?["response_format"] == nil)
            let messages = try #require(body?["messages"] as? [[String: String]])
            #expect(messages.map { $0["role"] } == ["system", "user"])
            #expect(messages.first?["content"] == prompt.systemPrompt + "\n请直接输出 Markdown 正文，不要用代码围栏包裹整篇回答，第一行使用 # 标题作为笔记标题")
            #expect(messages.last?["content"] == "录音标题：例会\n\n转写内容：\n周五上线")
            return try response("```markdown\n\n\(markdown)\n```")
        }
        let result = try await service.summarizeRecordingToNote(
            transcript: "周五上线", recordingTitle: "例会", prompt: prompt,
            config: .init(baseURL: " https://api.deepseek.com/v1 ", model: " deepseek-chat\n"))
        #expect(result == RecordingSummaryResult(title: "发布计划", groupName: "周会纪要", markdownBody: markdown))
    }

    @Test func recordingSummaryFallback() async throws {
        let prompt = SummaryPromptPreset(name: "会议纪要", summary: "", systemPrompt: " \n")
        let service = offline { request in
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? Object
            let messages = body?["messages"] as? [[String: String]]
            #expect(messages?.first?["content"]?.hasPrefix("请将下面录音转写整理为结构清晰的中文 Markdown 笔记，第一行用 # 标题概括主题") == true)
            return try response("```\n## 要点\n# 后续标题\n```")
        }
        for (recording, title) in [("例会", "例会 · 会议纪要"), (" ", "会议纪要")] {
            let result = try await service.summarizeRecordingToNote(
                transcript: "正文", recordingTitle: recording, prompt: prompt, config: .init())
            #expect(result.title == title)
            #expect(result.markdownBody == "## 要点\n# 后续标题")
        }
    }

    @Test func recordingSummaryRejectsInvalidInput() async throws {
        let service = offline { _ in
            Issue.record("输入无效时不应发出请求")
            return try response("正文")
        }
        let cases: [(Bool, String, APIConnectionErrorCode)] = [(false, "正文", .disabled), (true, " \n\t", .response)]
        for (enabled, transcript, expected) in cases {
            do {
                _ = try await service.summarizeRecordingToNote(
                    transcript: transcript, recordingTitle: "", prompt: .init(name: "", summary: "", systemPrompt: ""),
                    config: .init(enabled: enabled))
                Issue.record("应拒绝无效输入")
            } catch let failure as CloudFailure {
                #expect(failure.code == expected)
            }
        }
    }

    @Test func recordingSummaryRejectsEmptyMarkdown() async throws {
        let service = offline { _ in try response("```markdown\n \n```") }
        do {
            _ = try await service.summarizeRecordingToNote(
                transcript: "正文", recordingTitle: "", prompt: .init(name: "", summary: "", systemPrompt: ""),
                config: .init())
            Issue.record("应拒绝空白正文")
        } catch let failure as CloudFailure {
            #expect(failure.code == .response)
        }
    }

    @Test func namingProbe() async {
        let token = UUID().uuidString
        let service = LiveCloudAIService(readSecret: { account in
            #expect(account == .namingAPIKey)
            return token
        }, asr: .init(open: { _ in Socket() }), naming: .init { request in
            let authorized = request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token
            #expect(authorized)
            #expect(request.timeoutInterval == 10)
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? Object
            #expect(body?["max_tokens"] as? Int == 32)
            let messages = body?["messages"] as? [Object]
            #expect(messages?.first?["content"] as? String == #"只返回 JSON：{"title":"OK"}"#)
            return try response(#"{"title":"OK"}"#)
        })
        #expect(await service.testNamingConnection(overrideKey: " ", config: .init()).ok)
        let cases: [(Int, String, APIConnectionErrorCode)] = [
            (401, "", .auth), (402, "", .quota), (403, "余额不足", .quota), (404, "model_not_found", .model),
            (403, "", .denied), (429, "", .rate), (408, "", .timeout), (504, "", .timeout),
            (404, "", .notFound), (500, "", .service), (302, "", .endpoint), (200, "", .response)
        ]
        for (status, body, expected) in cases {
            let mock = offline { _ in (Data((body + token).utf8), status) }
            let result = await mock.testNamingConnection(overrideKey: token, config: .init())
            let safe = !result.message.contains(token)
            #expect(safe)
            #expect(result == .failure(expected))
        }
        let unrelated = offline { _ in (Data(#"{"error":{"message":"request 401403429"}}"#.utf8), 500) }
        #expect(await unrelated.testNamingConnection(overrideKey: nil, config: .init()) == .failure(.service))
        let timeout = offline { _ in throw URLError(.timedOut) }
        #expect(await timeout.testNamingConnection(overrideKey: nil, config: .init()) == .failure(.timeout))
    }
}
