import Foundation
import NotchPanelCore

enum ClaudeLogAdapter {
    static func discover(_ root: URL) -> LogDiscovery {
        let projects = children(root, directories: true)
        return LogDiscovery(directories: [root], candidates: projects.flatMap { children($0) }, projects: projects)
    }

    static func parse(_ file: LogFile, previous: ParsedLog? = nil) -> ParsedLog {
        var log = file.read(source: .claude, project: file.url.deletingLastPathComponent().lastPathComponent, previous: previous) { log, row in
            guard row["isSidechain"] as? Bool != true, row["isMeta"] as? Bool != true else { return }
            log.setProject(row["cwd"])
            guard let message = row["message"] as? LogObject else { return }
            let uuid = row["uuid"] as? String
            switch row["type"] as? String {
            case "user":
                log.state = .running
                let blocks = message["content"] as? [LogObject] ?? []
                if !blocks.contains(where: { $0["type"] as? String == "tool_result" }) { log.turnID = uuid }
            case "assistant":
                if let usage = message["usage"] as? LogObject {
                    let n = tokenSum(usage, "input_tokens", "cache_creation_input_tokens",
                                     "cache_read_input_tokens", "output_tokens")
                    if n > 0 { log.used = n }
                }
                if let model = message["model"] as? String, model != "<synthetic>" { log.model = model }
                switch message["stop_reason"] as? String {
                case "end_turn", "stop_sequence", "refusal": log.complete(log.turnID ?? uuid)
                default: log.state = .running
                }
            default: break
            }
        }
        log.estimateWindow()
        return log
    }
}

struct StatuslinePayload: Sendable {
    let quotas: LogQuotas
    let observedAt: Date?
}

typealias StatuslineDelivery = (AgentSource, StatuslinePayload) -> Void
protocol StatuslineListening: AnyObject {}
typealias StatuslineFactory = (DispatchQueue, DispatchGroup, @escaping StatuslineDelivery) -> (any StatuslineListening)?

func parseStatuslineHTTPRequest(_ data: Data) -> (source: AgentSource, payload: StatuslinePayload)? {
    guard data.count <= 65_536, let split = data.range(of: Data("\r\n\r\n".utf8)),
          let header = String(data: data[..<split.lowerBound], encoding: .utf8) else { return nil }
    let lines = header.components(separatedBy: "\r\n")
    guard let request = lines.first?.split(separator: " "), request.count == 3, request[0] == "POST",
          request[2] == "HTTP/1.1" || request[2] == "HTTP/1.0" else { return nil }
    let body = data[split.upperBound...]
    for line in lines.dropFirst() {
        let pair = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard pair.count == 2 else { return nil }
        switch pair[0].lowercased() {
        case "content-length":
            guard Int(pair[1].trimmingCharacters(in: .whitespaces)) == body.count else { return nil }
        case "transfer-encoding": return nil
        default: break
        }
    }
    guard let object = quotaObject(body) else { return nil }
    switch request[1] {
    case "/usage/antigravity":
        guard let payload = AntigravityQuotaClient.statusline(object) else { return nil }
        return (.antigravity, payload)
    case "/usage/claude":
        guard let limits = object["rate_limits"] as? LogObject else { return nil }
        let quotas = ClaudeQuotaClient.windows(limits)
        guard !quotas.isEmpty else { return nil }
        return (.claude, .init(quotas: quotas, observedAt: nil))
    default: return nil
    }
}

// Nonblocking sockets share the monitor queue. Cancellation owns the last close.
final class StatuslineReceiver: StatuslineListening {
    private let queue: DispatchQueue
    private let releases: DispatchGroup
    private let deliver: StatuslineDelivery
    private var listener: DispatchSourceRead?
    private var deadlines: [Int32: DispatchSourceTimer] = [:]
    private var clients: [Int32: DispatchSourceRead] = [:]

    init?(port: UInt16, queue: DispatchQueue, releases: DispatchGroup, deliver: @escaping StatuslineDelivery) {
        self.queue = queue
        self.releases = releases
        self.deliver = deliver
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var reuse: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0, listen(fd, 8) == 0, configure(fd) else {
            close(fd)
            return nil
        }
        listener = watch(fd) { [weak self] in self?.acceptClient(fd) }
    }

    private func configure(_ fd: Int32) -> Bool {
        var on: Int32 = 1
        return fcntl(fd, F_SETFL, O_NONBLOCK) == 0 && fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 &&
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0
    }

    private func watch(_ fd: Int32, handler: @escaping () -> Void) -> DispatchSourceRead {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        releases.enter()
        source.setCancelHandler { [releases] in
            close(fd)
            releases.leave()
        }
        source.setEventHandler(handler: handler)
        source.activate()
        return source
    }

    private func acceptClient(_ server: Int32) {
        let fd = accept(server, nil, nil)
        guard fd >= 0 else { return }
        guard clients.count < 16, configure(fd) else {
            close(fd)
            return
        }
        var request = Data()
        let client = watch(fd) { [weak self] in
            guard let self else { return }
            var bytes = [UInt8](repeating: 0, count: 8192)
            let n = recv(fd, &bytes, bytes.count, 0)
            if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
            if n > 0 {
                request.append(contentsOf: bytes.prefix(n))
                if let (source, payload) = parseStatuslineHTTPRequest(request) {
                    self.deliver(source, payload)
                    let reply = "HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n"
                    _ = reply.withCString { send(fd, $0, reply.utf8.count, 0) }
                } else if request.count < 65_536 { return }
            }
            self.finish(fd)
        }
        clients[fd] = client
        let timeout = DispatchSource.makeTimerSource(queue: queue)
        deadlines[fd] = timeout
        timeout.schedule(deadline: .now() + 5)
        timeout.setEventHandler { [weak self] in self?.finish(fd) }
        timeout.activate()
    }

    private func finish(_ fd: Int32) {
        deadlines.removeValue(forKey: fd)?.cancel()
        clients.removeValue(forKey: fd)?.cancel()
    }

    deinit {
        listener?.cancel()
        deadlines.values.forEach { $0.cancel() }
        clients.values.forEach { $0.cancel() }
    }
}
