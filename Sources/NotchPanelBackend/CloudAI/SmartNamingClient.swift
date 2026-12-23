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

    func request(text: String?, kind: SmartMetadataKind, config: NamingAPIConfig,
                 key: String) async throws -> SmartMetadataResult {
        do {
            let baseURL = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
            var url = try PublicURLValidator.validate(baseURL)
            if !url.path.hasSuffix("/chat/completions") {
                url.append(path: "chat/completions")
            }
            var request = URLRequest(url: url, timeoutInterval: text == nil ? 10 : 15)
            request.httpMethod = "POST"
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            var body: [String: Any] = ["model": model, "response_format": ["type": "json_object"]]
            if url.host()?.lowercased().hasSuffix(".deepseek.com") == true {
                body["thinking"] = ["type": "disabled"]
            }
            if let text {
                let source = kind == .note ? "笔记" : "录音转写"
                body["messages"] = [
                    ["role": "system", "content": "为下面的\(source)拟简短标题与分组名，只返回 JSON，字段为 title 和 group。"],
                    ["role": "user", "content": text]
                ]
            } else {
                body["max_tokens"] = 32
                body["messages"] = [["role": "user", "content": #"只返回 JSON：{"title":"OK"}"#]]
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, status) = try await transport(request)
            guard (200..<300).contains(status) else {
                throw CloudFailure.remote(status, String(decoding: data, as: UTF8.self))
            }
            return try Self.parse(data)
        } catch { throw CloudFailure(CloudFailure.classify(error)) }
    }

    private static func parse(_ data: Data) throws -> SmartMetadataResult {
        typealias Object = [String: Any]
        guard let json = try? JSONSerialization.jsonObject(with: data) as? Object else {
            throw CloudFailure(.response)
        }
        if json["error"] is Object {
            throw CloudFailure.remote(200, String(decoding: data, as: UTF8.self))
        }
        guard let choices = json["choices"] as? [Object], let message = choices.first?["message"] as? Object,
              var content = (message["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        else { throw CloudFailure(.response) }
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
