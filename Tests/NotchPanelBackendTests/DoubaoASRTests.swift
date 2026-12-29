import Foundation
import Testing
import os
import NotchPanelCore
@testable import NotchPanelBackend

private typealias JSON = [String: Any]

/// 测试只回放协议帧。定稿在收到 session.close 之后才发出，以覆盖尾句等待逻辑。
private final class SeedSocket: ASRSocket {
    let sent = OSAllocatedUnfairLock(initialState: [String]())
    let pipe = AsyncThrowingStream<String, Error>.makeStream()
    let ready: String
    let tail: [String]
    let disconnectAt: Int?
    let disconnectOnClose: Bool
    init(ready: String = #"{"type":"session.created","session":{"id":"s"}}"#,
         tail: [String] = [], disconnectAt: Int? = nil, disconnectOnClose: Bool = false) {
        self.ready = ready
        self.tail = tail
        self.disconnectAt = disconnectAt
        self.disconnectOnClose = disconnectOnClose
    }
    var messages: [JSON] {
        sent.withLock { $0 }.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? JSON }
    }
    func send(_ text: String) async throws {
        let count = sent.withLock { $0.append(text); return $0.count }
        let message = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? JSON
        switch message?["type"] as? String {
        case "session.create": pipe.continuation.yield(ready)
        case "input_audio_buffer.append":
            if disconnectAt == count - 1 { throw URLError(.networkConnectionLost) }
        case "session.close":
            for line in tail { pipe.continuation.yield(line) }
            if disconnectOnClose { pipe.continuation.finish(throwing: URLError(.networkConnectionLost)) }
            else { pipe.continuation.yield(#"{"type":"session.closed"}"#) }
        default: throw CloudFailure(.response)
        }
    }
    func receive() async throws -> String {
        var iterator = pipe.stream.makeAsyncIterator()
        guard let line = try await iterator.next() else { throw URLError(.networkConnectionLost) }
        return line
    }
    func close() { pipe.continuation.finish() }
}

@Suite("DoubaoASRTests")
struct DoubaoASRTests {
    private let doubao = ASRConfig(provider: .doubao, region: .international, workspaceID: "qwen-only",
                                   doubaoSpeakerDiarization: true)
    private let chunk = RecordingPCMChunk(data: Data(count: 3200), byteOffset: 0)
    private let done = #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"定稿。","words":[{"start_ms":12.4,"end_ms":44},{"start_ms":60,"end_ms":82.7}]}"#

    private func run(_ sockets: [SeedSocket], _ input: [RecordingPCMChunk], config: ASRConfig? = nil) async -> [ASREvent] {
        let index = OSAllocatedUnfairLock(initialState: 0)
        let client = RealtimeASRClient(open: { request in
            let i = index.withLock { let n = $0; $0 += 1; return n }
            #expect(request.url?.host == "openspeech.bytedance.com")
            #expect(i < sockets.count)
            return i < sockets.count ? sockets[i] : SeedSocket(ready: #"{"type":"error","error":{"code":401}}"#)
        }, delay: { _ in })
        let service = LiveCloudAIService(readSecret: { account in
            #expect(account == .doubaoASRAPIKey)
            return UUID().uuidString
        }, asr: client, naming: .init())
        let pcm = AsyncStream<RecordingPCMChunk> { output in
            for chunk in input { output.yield(chunk) }
            output.finish()
        }
        let stream = service.startRealtimeASR(sessionID: UUID(), pcmStream: pcm, config: config ?? doubao)
        return await stream.reduce(into: []) { $0.append($1) }
    }

    @Test("按豆包协议鉴权和创建会话，连接测试不发送任何音频")
    func handshake() async throws {
        let socket = SeedSocket()
        let token = UUID().uuidString
        let client = RealtimeASRClient(open: { request in
            #expect(request.url?.absoluteString == "wss://openspeech.bytedance.com/api/v3/speech-to-text/realtime")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.value(forHTTPHeaderField: "X-DashScope-WorkSpace") == nil)
            let matches = request.value(forHTTPHeaderField: "X-Api-Key") == token
            #expect(matches)
            return socket
        })
        let service = LiveCloudAIService(readSecret: { _ in Issue.record("不应读取钥匙串"); return nil },
                                         asr: client, naming: .init())
        #expect(await service.testASRConnection(overrideKey: token, config: doubao).ok)
        #expect(socket.messages.count == 1)
        let first = try #require(socket.messages.first)
        let session = try #require(first["session"] as? JSON)
        let input = try #require((session["audio"] as? JSON)?["input"] as? JSON)
        #expect((input["format"] as? JSON)?["rate"] as? Int == 16_000)
        #expect((input["transcription"] as? JSON)?["model"] as? String == "seed-asr-realtime-2.0")
        #expect((input["turn_detection"] as? JSON)?["type"] as? String == "server_vad")
        let options = try #require((first["extension"] as? JSON)?["request"] as? JSON)
        #expect(options["enable_ddc"] as? Bool == true)
        #expect(options["show_words_timestamps"] as? Bool == true)
        #expect(options["enable_speaker_info"] as? Bool == true)
        #expect(options["enable_speaker_context"] == nil)
        var disabled = doubao
        disabled.doubaoSmoothing = false
        let text = try RealtimeASRWire(config: disabled).startMessage()
        #expect(text.contains(#""enable_ddc":false"#))
        #expect(text.contains(#""enable_speaker_info":true"#))
    }

    @Test("默认关闭说话人分离，忽略意外返回的编号，保留整句、时间戳和语义顺滑")
    func speakersOff() async throws {
        let event = #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"甲乙","words":[{"start_ms":10,"end_ms":80}],"extension":{"segments":[{"speaker":"x","text":"甲"},{"speaker":"y","text":"乙"}]}}"#
        let socket = SeedSocket(tail: [event])
        let events = await run([socket], [chunk], config: .init(provider: .doubao))
        let first = try #require(socket.messages.first)
        let options = try #require((first["extension"] as? JSON)?["request"] as? JSON)
        #expect(options["enable_speaker_info"] == nil)
        #expect(options["enable_speaker_context"] == nil)
        #expect(options["enable_ddc"] as? Bool == true)
        #expect(options["show_words_timestamps"] as? Bool == true)
        #expect(events.suffix(2) == [
            .timedTranscript([.init(text: "甲乙", start: 0.01, end: 0.08)], interimText: ""),
            .finished(finalText: "甲乙")])
    }

    @Test("同一条定稿含多位说话人，按子段时间拆分；保留标点、顺滑正文并忽略重复定稿")
    func multiSpeaker() async {
        let split = #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"可以。 好！","extension":{"segments":[{"text":"可以","speaker":"guest-5","start_ms":8.4,"end_ms":40},{"text":"好","speaker":"guest-1","start_ms":45,"end_ms":63.6}]}}"#
        let next = #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"b","transcript":"确认。","extension":{"segments":[{"text":"确认。","speaker":"guest-5","start_ms":72,"end_ms":83}]}}"#
        let events = await run([SeedSocket(tail: [
            #"{"type":"input_audio_buffer.speech_started","item_id":"a","audio_start_ms":0}"#,
            #"{"type":"input_audio_buffer.speech_stopped","item_id":"a","audio_end_ms":70}"#,
            split, split, next, next
        ])], [chunk])
        #expect(events.suffix(2) == [
            .timedTranscript([.init(text: "可以。 ", start: 0.008, end: 0.04, speakerID: "1"),
                              .init(text: "好！", start: 0.045, end: 0.064, speakerID: "2"),
                              .init(text: "确认。", start: 0.072, end: 0.083, speakerID: "1")], interimText: ""),
            .finished(finalText: "可以。 好！确认。")])
        #expect(events.filter { if case .timedTranscript = $0 { true } else { false } }.count == 2)
    }

    @Test("无时间但有说话人仍交付，补到语音边界不破坏同一项内的两个发言")
    func speakerWithoutTimes() async {
        let events = await run([SeedSocket(tail: [
            #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"甲乙","extension":{"segments":[{"text":"甲","speaker":"B"},{"text":"乙","speaker":"A"}]}}"#,
            #"{"type":"input_audio_buffer.speech_started","item_id":"a","audio_start_ms":10}"#,
            #"{"type":"input_audio_buffer.speech_stopped","item_id":"a","audio_end_ms":80}"#
        ])], [chunk])
        #expect(events.contains(.timedTranscript([.init(text: "甲", start: nil, speakerID: "1"),
                                                 .init(text: "乙", start: nil, speakerID: "2")], interimText: "")))
        #expect(events.suffix(2) == [
            .timedTranscript([.init(text: "甲", start: 0.01, speakerID: "1"),
                              .init(text: "乙", start: nil, end: 0.08, speakerID: "2")], interimText: ""),
            .finished(finalText: "甲乙")])
    }

    @Test("暂停、异常断线后相同服务端编号不会沿用上一连接的姓名，时间仍按文件偏移")
    func speakerConnectionScope() async {
        let part = #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"好","extension":{"segments":[{"text":"好","speaker":"0","start_ms":10,"end_ms":50}]}}"#
        for interrupted in [false, true] {
            let events = await run([SeedSocket(tail: [part], disconnectOnClose: interrupted), SeedSocket(tail: [part])],
                                   [chunk, .init(pauseAt: 3200), .init(data: chunk.data, byteOffset: 3200)])
            #expect(events.suffix(2) == [
                .timedTranscript([.init(text: "好", start: 0.01, end: 0.05, speakerID: "1"),
                                  .init(text: "好", start: 0.11, end: 0.15, speakerID: "2")], interimText: ""),
                .finished(finalText: "好好")])
            #expect(events.contains(.status(.reconnecting(attempt: 1))) == interrupted)
        }
    }

    @Test("异常或互相矛盾的说话人数据不使转写失败，也不覆盖定稿文字")
    func malformedSpeakerMetadata() async {
        for info in [#"[]"#, #"{"segments":"bad"}"#, #"{"segments":[null]}"#,
                     #"{"segments":[{"text":"定稿","speaker":{"bad":1}}]}"#,
                     #"{"segments":[{"text":"定稿","speaker":"  "}]}"#,
                     #"{"segments":[{"text":"无关内容","speaker":"A"}]}"#,
                     #"{"segments":[{"text":"无","speaker":"A"},{"text":"关","speaker":"B"}]}"#] {
            let value = #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"定稿","words":[{"start_ms":1,"end_ms":90}],"extension":\#(info)}"#
            let events = await run([SeedSocket(tail: [value])], [chunk])
            #expect(events.suffix(2) == [
                .timedTranscript([.init(text: "定稿", start: 0.001, end: 0.09)], interimText: ""),
                .finished(finalText: "定稿")])
        }
    }

    @Test("第二句子段错误地从零开始，按已知语音边界恢复，不倒置整句或说话人")
    func speakerOutsideVAD() async {
        let events = await run([SeedSocket(tail: [
            #"{"type":"input_audio_buffer.speech_started","item_id":"a","audio_start_ms":0}"#,
            #"{"type":"input_audio_buffer.speech_stopped","item_id":"a","audio_end_ms":40}"#,
            #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"A","extension":{"segments":[{"text":"A","speaker":"x","start_ms":10,"end_ms":40}]}}"#,
            #"{"type":"input_audio_buffer.speech_started","item_id":"b","audio_start_ms":50}"#,
            #"{"type":"input_audio_buffer.speech_stopped","item_id":"b","audio_end_ms":90}"#,
            #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"b","transcript":"B","extension":{"segments":[{"text":"B","speaker":"y","start_ms":0,"end_ms":30}]}}"#
        ])], [chunk])
        #expect(events.suffix(2) == [
            .timedTranscript([.init(text: "A", start: 0.01, end: 0.04, speakerID: "1"),
                              .init(text: "B", start: 0.05, end: 0.09, speakerID: "2")], interimText: ""),
            .finished(finalText: "AB")])
    }

    @Test("单人段顺滑去掉语气词和重复时使用定稿且保留说话人")
    func speakerSmoothing() async {
        let value = #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"可以，周五。","extension":{"segments":[{"text":"嗯，可以，可以，周五吧。","speaker":"A","start_ms":10,"end_ms":70}]}}"#
        let events = await run([SeedSocket(tail: [value])], [chunk])
        #expect(events.suffix(2) == [
            .timedTranscript([.init(text: "可以，周五。", start: 0.01, end: 0.07, speakerID: "1")], interimText: ""),
            .finished(finalText: "可以，周五。")])
    }

    @Test("乱序定稿按语音段排序，保留未标注片段，迟到或重复事件不会串号")
    func speakerOrder() async {
        let first = #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"甲乙丙","extension":{"segments":[{"text":"甲","speaker":"b","start_ms":5},{"text":"乙","start_ms":12,"speaker":{}},{"text":"丙","speaker":"a","start_ms":20}]}}"#
        let second = #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"b","transcript":"丁","extension":{"segments":[{"speaker":"a","text":"丁"}]}}"#
        let events = await run([SeedSocket(tail: [
            #"{"type":"input_audio_buffer.speech_started","item_id":"a","audio_start_ms":0}"#,
            #"{"type":"input_audio_buffer.speech_started","item_id":"b","audio_start_ms":70}"#,
            second, first, second,
            #"{"type":"input_audio_buffer.speech_stopped","item_id":"a","audio_end_ms":60}"#
        ])], [chunk])
        #expect(events.suffix(2) == [
            .timedTranscript([.init(text: "甲", start: 0.005, speakerID: "2"),
                              .init(text: "乙", start: 0.012),
                              .init(text: "丙", start: 0.02, end: 0.06, speakerID: "1"),
                              .init(text: "丁", start: 0.07, speakerID: "1")], interimText: ""),
            .finished(finalText: "甲乙丙丁")])
    }

    @Test("同一定稿的前后发言跨越丢包缺口，时间映射到文件的两侧")
    func speakerGap() async {
        let split = #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"a","transcript":"上下","extension":{"segments":[{"text":"上","speaker":"x","start_ms":0,"end_ms":100},{"text":"下","speaker":"y","start_ms":100,"end_ms":200}]}}"#
        let events = await run([SeedSocket(tail: [split])], [chunk, .init(data: chunk.data, byteOffset: 9600)])
        #expect(events.contains(.audioGap))
        #expect(events.suffix(2) == [
            .timedTranscript([.init(text: "上", start: 0, end: 0.1, speakerID: "1"),
                              .init(text: "下", start: 0.3, end: 0.4, speakerID: "2")], interimText: ""),
            .finished(finalText: "上下")])
    }

    @Test("中间稿替换，定稿去重，优先语音边界；暂停等待尾句，续录重新建立文件偏移")
    func pause() async {
        let first = SeedSocket(tail: [
            #"{"type":"input_audio_buffer.speech_started","item_id":"a","audio_start_ms":5}"#,
            #"{"type":"conversation.item.input_audio_transcription.partial","item_id":"a","partial_transcript":"嗯"}"#,
            #"{"type":"conversation.item.input_audio_transcription.partial","item_id":"a","partial_transcript":"嗯，嗯，定稿"}"#,
            #"{"type":"input_audio_buffer.speech_stopped","item_id":"a","audio_end_ms":90}"#, done, done
        ])
        let second = SeedSocket(tail: [done])
        let events = await run([first, second], [chunk, .init(pauseAt: 3200),
            .init(data: chunk.data, byteOffset: 3200), .init(pauseAt: 6400)])
        #expect(events.contains(.transcript(finalText: "", interimText: "嗯，嗯，定稿")))
        #expect(events.suffix(2) == [
            .timedTranscript([.init(text: "定稿。", start: 0.005, end: 0.09),
                              .init(text: "定稿。", start: 0.112, end: 0.183)], interimText: ""),
            .finished(finalText: "定稿。定稿。")])
        #expect(!events.contains(.status(.reconnecting(attempt: 1))))
        for socket in [first, second] {
            #expect(socket.messages.compactMap { $0["type"] as? String } ==
                    ["session.create", "input_audio_buffer.append", "session.close"])
        }
    }

    @Test("中途发送失败，仅重送失败块。无 VAD 回包时使用词时间戳")
    func retry() async {
        let first = SeedSocket(disconnectAt: 2), second = SeedSocket(tail: [done])
        let events = await run([first, second], [chunk, .init(data: chunk.data, byteOffset: 3200)])
        #expect(events.contains(.status(.reconnecting(attempt: 1))))
        #expect(events.suffix(2) == [
            .timedTranscript([.init(text: "定稿。", start: 0.112, end: 0.183)], interimText: ""),
            .finished(finalText: "定稿。")])
    }

    @Test("没有确认收尾的连接不能报告转写成功")
    func incompleteTail() async {
        let events = await run([SeedSocket(disconnectOnClose: true)], [chunk])
        #expect(events.last == .failed(APIConnectionErrorCode.network.localizedMessage))
    }

    @Test("鉴权和格式异常不重试，不暴露远端文本")
    func errors() async {
        for (type, expected) in [("authentication_error", APIConnectionErrorCode.auth),
                                 ("authorization_error", .denied), ("invalid_request_error", .response)] {
            let reply = #"{"type":"session.failed","error":{"type":"\#(type)","message":"private"}}"#
            let events = await run([SeedSocket(ready: reply)], [chunk])
            #expect(events.last == .failed(expected.localizedMessage))
        }
    }

    @Test("自定义协议分流，禁止非加密、内网、内嵌凭据、查询参数和失效选择")
    func custom() throws {
        let token = UUID().uuidString
        var config = ASRConfig(workspaceID: "private", doubaoSpeakerDiarization: true)
        config.profiles = [ASRProfile(name: "测试", endpoint: "https://speech.example.com/realtime", model: "custom-1")]
        config.profileID = config.profiles[0].id
        let request = try RealtimeASRWire(config: config).request(key: token)
        #expect(request.url?.absoluteString == "wss://speech.example.com/realtime?model=custom-1&heartbeat=true")
        #expect(request.value(forHTTPHeaderField: "X-DashScope-WorkSpace") == nil)
        #expect(request.value(forHTTPHeaderField: "X-Api-Key") == nil)
        config.profiles[0].dialect = .doubao
        let wire = RealtimeASRWire(config: config)
        let seed = try wire.request(key: token)
        #expect(seed.url?.absoluteString == "wss://speech.example.com/realtime")
        #expect(try wire.startMessage().contains("custom-1"))
        #expect(try !wire.startMessage().contains("enable_speaker_info"))
        let qwen = RealtimeASRWire(config: .init(provider: .qwen, doubaoSpeakerDiarization: true))
        #expect(!qwen.separatesSpeakers)
        #expect(try !qwen.startMessage().contains("enable_speaker_info"))
        #expect(seed.value(forHTTPHeaderField: "Authorization") == nil)
        for value in ["ws://example.com", "wss://127.0.0.1", "wss://10.1.1.1", "wss://user@example.com",
                      "wss://example.com/path?token=a", "wss://example.com/#a", "wss://localhost"] {
            config.profiles[0].endpoint = value
            #expect(throws: CloudFailure.self) { try RealtimeASRWire(config: config).request(key: token) }
        }
        config.profileID = UUID()
        #expect(throws: CloudFailure.self) { try RealtimeASRWire(config: config).request(key: token) }
    }
}
