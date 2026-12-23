import Darwin
import Foundation

enum PublicURLValidator {
    static func validate(_ raw: String) throws -> URL {
        guard let parts = URLComponents(string: raw, encodingInvalidCharacters: false),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
              parts.fragment == nil, (1...65535).contains(parts.port ?? 443),
              let url = parts.url, let host = url.host()?.lowercased(),
              !host.contains("%"), isPublic(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")))
        else { throw CloudFailure(.endpoint) }
        return url
    }

    static func isPublic(_ host: String) -> Bool {
        var v4 = in_addr()
        if inet_aton(host, &v4) == 1 {
            guard inet_pton(AF_INET, host, &v4) == 1 else { return false }
            let ip = v4.s_addr.bigEndian
            let a = ip >> 24, b = ip >> 16 & 255
            switch a {
            case 0, 10, 127, 224...255: return false
            case 100: return !(64...127).contains(b)
            case 169: return b != 254
            case 172: return !(16...31).contains(b)
            case 192: return b != 168 && ip >> 8 != 0xc00000 && ip >> 8 != 0xc00002 && ip >> 8 != 0xc05863
            case 198: return b != 18 && b != 19 && ip >> 8 != 0xc63364
            case 203: return ip >> 8 != 0xcb0071
            default: return true
            }
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, host, &v6) == 1 {
            return withUnsafeBytes(of: v6) { bytes in
                let prefix = bytes.loadUnaligned(as: UInt32.self).bigEndian
                return prefix >> 29 == 1 && prefix >> 16 != 0x2002 &&
                    prefix >> 23 != 0x4002 && prefix != 0x20010db8 && prefix >> 12 != 0x3fff0
            }
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard host.count <= 253, labels.count >= 2, let last = labels.last,
              last.contains(where: { $0.isLetter }),
              !["localhost", "local", "internal", "lan", "home", "invalid", "test"].contains(String(last))
        else { return false }
        return labels.allSatisfy { label in
            (1...63).contains(label.count) && label.first != "-" && label.last != "-" &&
                label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }

    static func isAllowedResolvedAddress(_ ip: String, forHost host: String) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, ip, &v4) == 1 {
            // 仅域名解析允许代理的 Fake-IP 地址段 198.18.0.0/15。
            if v4.s_addr.bigEndian & 0xfffe0000 == 0xc6120000 {
                var literal = in_addr()
                return inet_aton(host, &literal) == 0 && !host.contains(":") && isPublic(host.lowercased())
            }
            return isPublic(ip)
        }
        var v6 = in6_addr()
        return inet_pton(AF_INET6, ip, &v6) == 1 && isPublic(ip)
    }

    // 仅真实传输执行 DNS 预检，所有候选地址均须通过。
    static func checkResolution(_ url: URL) async throws {
        guard let host = url.host()?.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        else { throw CloudFailure(.endpoint) }
        try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .utility).async {
                var list: UnsafeMutablePointer<addrinfo>?
                guard getaddrinfo(host, nil, nil, &list) == 0, let first = list else {
                    return result.resume(throwing: CloudFailure(.network))
                }
                defer { freeaddrinfo(first) }
                while let entry = list?.pointee {
                    var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    guard getnameinfo(entry.ai_addr, entry.ai_addrlen, &buffer, socklen_t(buffer.count),
                                      nil, 0, NI_NUMERICHOST) == 0, isAllowedResolvedAddress(
                                        String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self),
                                        forHost: host
                                      ) else {
                        return result.resume(throwing: CloudFailure(.endpoint))
                    }
                    list = entry.ai_next
                }
                result.resume()
            }
        }
    }
}
