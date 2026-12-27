import Darwin
import Foundation

struct CLIRequest: Sendable {
    enum Output { case document, codex, claude }
    let name: String
    let arguments: [String]
    let timeout: Int
    var environment: [String: String] = [:]
    var stdin: String? = nil
    var output: Output = .document
}

// 一条请求对应一个执行实例。停用时不等待注入的同步执行器自行返回，迟到结果只允许丢弃。
private final class CLIInvocation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var continuation: CheckedContinuation<Data, Error>?
    private var process: Process?

    func begin(_ continuation: CheckedContinuation<Data, Error>) -> Bool {
        lock.withLock {
            guard !cancelled else { return false }
            self.continuation = continuation
            return true
        }
    }

    func check() throws {
        if lock.withLock({ cancelled }) { throw CancellationError() }
    }

    func launch(_ process: Process) throws {
        try lock.withLock {
            guard !cancelled else { throw CancellationError() }
            try process.run()
            self.process = process
        }
    }

    func cancel() {
        let waiting = lock.withLock {
            cancelled = true
            if let process, process.isRunning { kill(process.processIdentifier, SIGKILL) }
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(throwing: CancellationError())
    }

    func finish(_ result: Result<Data, Error>) {
        let waiting = lock.withLock {
            process = nil
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(with: result)
    }
}

public struct CLIRunner: Sendable {
    private let execute: @Sendable (CLIRequest, CLIInvocation) throws -> Data
    public static let live = CLIRunner(executeWithCancellation: runProcess)
    public static let offline = CLIRunner { _ in throw QuotaError("测试环境未启用命令行查询") }

    init(_ body: @escaping @Sendable (CLIRequest) throws -> Data) {
        execute = { request, _ in try body(request) }
    }

    private init(executeWithCancellation: @escaping @Sendable (CLIRequest, CLIInvocation) throws -> Data) {
        execute = executeWithCancellation
    }

    func run(_ request: CLIRequest) async throws -> Data {
        try Task.checkCancellation()
        let work = CLIInvocation()
        let data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                guard work.begin(continuation) else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                DispatchQueue.global(qos: .utility).async {
                    work.finish(Result {
                        try work.check()
                        return try execute(request, work)
                    })
                }
            }
        } onCancel: {
            work.cancel()
        }
        try Task.checkCancellation()
        return data
    }
}

private func runProcess(_ request: CLIRequest, _ work: CLIInvocation) throws -> Data {
    guard let url = findExecutable(named: request.name) else {
        throw QuotaError("未找到可用的 \(request.name) 命令")
    }
    let process = Process()
    let input = Pipe(), output = Pipe()
    process.executableURL = url
    process.arguments = request.arguments
    process.environment = ProcessInfo.processInfo.environment.merging(request.environment) { _, new in new }
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    let writer = input.fileHandleForWriting
    let reader = output.fileHandleForReading
    guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw QuotaError.invalid }
    try work.launch(process)
    defer {
        try? writer.close()
        try? reader.close()
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
    }

    let deadline = DispatchTime.now() + .seconds(request.timeout)
    let timeout = QuotaError("\(request.name) 额度查询超时")
    if let line = request.stdin { try writer.write(contentsOf: Data((line + "\n").utf8)) }
    else { try writer.close() }

    var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
    var bytes = [UInt8](repeating: 0, count: 16_384)
    var buffer = Data()
    var initialized = false
    var total = 0
    while true {
        try work.check()
        let now = DispatchTime.now()
        guard now < deadline else { throw timeout }
        let remaining = (deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000
        // 子进程可能继承管道，限制等待时间以便在主命令结束后也能及时退出。
        let ready = poll(&descriptor, 1, Int32(min(remaining + 1, 250)))
        if ready == 0 || (ready < 0 && errno == EINTR) { continue }
        guard ready > 0 else { throw timeout }
        let n = Darwin.read(descriptor.fd, &bytes, bytes.count)
        if n < 0 && errno == EINTR { continue }
        guard n >= 0 else { throw QuotaError.invalid }
        total += n
        guard total <= 4 * 1024 * 1024 else { throw QuotaError("额度响应过大") }
        buffer.append(contentsOf: bytes.prefix(n))
        if request.output != .document {
            if n == 0 && !buffer.isEmpty { buffer.append(10) }
            while let lf = buffer.firstIndex(of: 10) {
                let line = buffer[..<lf]
                buffer.removeSubrange(...lf)
                guard let row = quotaObject(line) else { continue }
                switch request.output {
                case .codex:
                    if try CodexQuotaClient.handle(row, initialized: &initialized, send: {
                        try writer.write(contentsOf: Data(($0 + "\n").utf8))
                    }) { return line }
                case .claude:
                    if ClaudeQuotaClient.isResponse(row) { return line }
                case .document: break
                }
            }
        }
        if n == 0 { break }
    }
    guard request.output == .document else { throw QuotaError.invalid }
    while process.isRunning {
        try work.check()
        guard DispatchTime.now() < deadline else { throw timeout }
        usleep(10_000)
    }
    if process.terminationStatus != 0 {
        // A signed-out CLI can return a valid status document with a failing exit code.
        if request.name == "claude", request.arguments == ["auth", "status", "--json"],
           quotaBoolean(quotaObject(buffer)?["loggedIn"]) == false { return buffer }
        // agy also reports structured errors on a nonzero exit.
        if let row = quotaObject(buffer), row["status"] as? String == "ERROR" {
            throw QuotaError.reported(row["error"])
        }
        throw QuotaError("\(request.name) 额度查询失败")
    }
    return buffer
}
