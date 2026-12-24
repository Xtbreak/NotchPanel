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

public struct CLIRunner: Sendable {
    let execute: @Sendable (CLIRequest) throws -> Data
    public static let live = CLIRunner { try runProcess($0) }

    // Neither the monitor queue nor a cooperative executor waits on process I/O.
    func run(_ request: CLIRequest) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result { try execute(request) })
            }
        }
    }
}

private func runProcess(_ request: CLIRequest) throws -> Data {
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
    try process.run()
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
        let now = DispatchTime.now()
        guard now < deadline else { throw timeout }
        let remaining = (deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000
        let ready = poll(&descriptor, 1, Int32(remaining + 1))
        if ready < 0 && errno == EINTR { continue }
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
