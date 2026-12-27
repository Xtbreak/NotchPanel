import Foundation
import NotchPanelCore

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct SmartNamingClient: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)
    private let transport: Transport

    init(transport: @escaping Transport = Self.post) { self.transport = transport }

    private static func post(_ request: URLRequest) async throws -> (Data, Int) {
        guard let url = request.url else { throw CloudFailure(.endpoint) }
        try await PublicURLValidator.checkResolution(url)
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = request.timeoutInterval
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        guard let http = response as? HTTPURLResponse else { throw CloudFailure(.response) }
        return (data, http.statusCode)
    }

    func request(text: String?, kind: SmartMetadataKind, existingCategories: [String] = [],
                 config: NamingAPIConfig, key: String) async throws -> SmartMetadataResult {
        var body: [String: Any] = ["response_format": ["type": "json_object"]]
        if let text {
            let source = kind == .note ? "笔记" : "录音转写"
            var prompt = "为下面的\(source)拟简短标题与分组名，只返回 JSON，字段为 title 和 group。"
            var categories: [String] = []
            for raw in existingCategories {
                let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, !categories.contains(name) else { continue }
                categories.append(name)
                if categories.count == 20 { break }
            }
            if !categories.isEmpty {
                prompt += "\n已有类别：[\(categories.joined(separator: "、"))]，请优先从中选择最匹配的一个作为 group；仅当都不合适时再拟 2-6 字简短新类别。"
            }
            body["messages"] = [
                ["role": "system", "content": prompt],
                ["role": "user", "content": text]
            ]
        } else {
            body["max_tokens"] = 32
            body["messages"] = [["role": "user", "content": #"只返回 JSON：{"title":"OK"}"#]]
        }
        let content = try await completion(body, config: config, key: key, timeout: text == nil ? 10 : 15)
        return try Self.parseMetadata(content)
    }

    func summarize(transcript: String, recordingTitle: String, prompt: SummaryPromptPreset,
                   config: NamingAPIConfig, key: String) async throws -> RecordingSummaryResult {
        let instruction = prompt.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "请将下面录音转写整理为结构清晰的中文 Markdown 笔记，第一行用 # 标题概括主题"
            : prompt.systemPrompt
        let messages = [
            ["role": "system", "content": instruction + "\n请直接输出 Markdown 正文，不要用代码围栏包裹整篇回答，第一行使用 # 标题作为笔记标题"],
            ["role": "user", "content": "录音标题：\(recordingTitle)\n\n转写内容：\n\(transcript)"]
        ]
        var markdown = try await completion(["messages": messages], config: config, key: key, timeout: 45)
        if markdown.hasPrefix("```"), markdown.hasSuffix("```"),
           let start = markdown.firstIndex(where: \.isNewline),
           let end = markdown.lastIndex(where: \.isNewline) {
            let opening = markdown[..<start].trimmingCharacters(in: .whitespaces).lowercased()
            if (opening == "```markdown" || opening == "```"),
               markdown[end...].trimmingCharacters(in: .whitespacesAndNewlines) == "```" {
                markdown = markdown[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        guard !markdown.isEmpty else { throw CloudFailure(.response) }

        let name = prompt.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = name.isEmpty ? "录音总结" : name
        let recording = recordingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = recording.isEmpty ? group : "\(recording) · \(group)"
        let firstLine = markdown.prefix { !$0.isNewline }
        let heading = firstLine.hasPrefix("# ") ? firstLine.dropFirst(2).trimmingCharacters(in: .whitespaces) : ""
        return RecordingSummaryResult(title: heading.isEmpty ? fallback : heading,
                                      groupName: group, markdownBody: markdown)
    }

    private func completion(_ fields: [String: Any], config: NamingAPIConfig,
                            key: String, timeout: TimeInterval) async throws -> String {
        do {
            let baseURL = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
            var url = try PublicURLValidator.validate(baseURL)
            if !url.path.hasSuffix("/chat/completions") {
                url.append(path: "chat/completions")
            }
            var request = URLRequest(url: url, timeoutInterval: timeout)
            request.httpMethod = "POST"
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            var body = fields
            body["model"] = model
            if url.host()?.lowercased().hasSuffix(".deepseek.com") == true {
                body["thinking"] = ["type": "disabled"]
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            try Task.checkCancellation()
            let (data, status) = try await transport(request)
            guard (200..<300).contains(status) else {
                throw CloudFailure.remote(status, String(decoding: data, as: UTF8.self))
            }
            return try Self.content(data)
        } catch { throw CloudFailure(CloudFailure.classify(error)) }
    }

    private static func content(_ data: Data) throws -> String {
        typealias Object = [String: Any]
        guard let json = try? JSONSerialization.jsonObject(with: data) as? Object else {
            throw CloudFailure(.response)
        }
        if json["error"] is Object {
            throw CloudFailure.remote(200, String(decoding: data, as: UTF8.self))
        }
        guard let choices = json["choices"] as? [Object], let message = choices.first?["message"] as? Object,
              let content = (message["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        else { throw CloudFailure(.response) }
        return content
    }

    private static func parseMetadata(_ raw: String) throws -> SmartMetadataResult {
        typealias Object = [String: Any]
        var content = raw
        if content.hasPrefix("```"), content.hasSuffix("```"), content.count >= 6 {
            content = String(content.dropFirst(3).dropLast(3))
            if content.lowercased().hasPrefix("json") { content.removeFirst(4) }
        }
        guard let value = try? JSONSerialization.jsonObject(with: Data(content.utf8)) as? Object,
              let title = (value["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else { throw CloudFailure(.response) }
        let group = (value["group"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return SmartMetadataResult(title: title, groupName: group == "" ? nil : group)
    }
}
