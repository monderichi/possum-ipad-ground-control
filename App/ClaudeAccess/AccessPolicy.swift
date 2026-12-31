// Who may talk to the server: peer address ranges (RFC 1918, RFC 3927, RFC 6598, RFC 4291, RFC 4193), the access code
// (RFC 6750 Bearer, random bytes from Apple's SecRandomCopyBytes), the Host and Origin checks against DNS rebinding
// (MCP specification, Streamable HTTP "Security"), and a delay after repeated wrong codes. Pure functions and values.

import Foundation
import Security

enum MCPPeerFilter {
    /// Loopback, private, link-local and CGNAT (Tailscale) IPv4.
    static func allows(ipv4 b: [UInt8]) -> Bool {
        guard b.count == 4 else { return false }
        if b[0] == 127 || b[0] == 10 { return true }
        if b[0] == 172 && (16...31).contains(b[1]) { return true }
        if b[0] == 192 && b[1] == 168 { return true }
        if b[0] == 169 && b[1] == 254 { return true }
        return b[0] == 100 && (64...127).contains(b[1])
    }

    /// ::1, link-local fe80::/10, unique local fc00::/7 and the IPv4-mapped forms of the allowed IPv4 ranges.
    static func allows(ipv6 b: [UInt8]) -> Bool {
        guard b.count == 16 else { return false }
        if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xFF && b[11] == 0xFF { return allows(ipv4: Array(b[12...])) }
        if b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1 { return true }
        if b[0] == 0xFE && b[1] & 0xC0 == 0x80 { return true }
        return b[0] & 0xFE == 0xFC
    }

    /// nil when the text is not an IP address.
    static func allows(address text: String) -> Bool? {
        var v4 = in_addr()
        if inet_pton(AF_INET, text, &v4) == 1 { return allows(ipv4: withUnsafeBytes(of: &v4) { Array($0) }) }
        var v6 = in6_addr()
        let bare = String(text.prefix { $0 != "%" })
        if inet_pton(AF_INET6, bare, &v6) == 1 { return allows(ipv6: withUnsafeBytes(of: &v6) { Array($0) }) }
        return nil
    }
}

enum MCPAccessCode {
    /// 32 characters without the look-alikes l, o, 0 and 1: five random bits each.
    private static let alphabet = Array("abcdefghijkmnpqrstuvwxyz23456789")

    /// 26 characters = 130 random bits, grouped for typing. nil when the system has no random bytes.
    static func make() -> String? {
        var bytes = [UInt8](repeating: 0, count: 26)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        var out = ""
        for (i, b) in bytes.enumerated() {
            if i > 0 && i % 5 == 0 && i < 25 { out.append("-") }
            out.append(alphabet[Int(b & 31)])
        }
        return out
    }

    /// Takes the same time wherever the first difference is.
    static func matches(_ given: String, _ expected: String) -> Bool {
        let a = Array(given.utf8), b = Array(expected.utf8)
        var difference = a.count ^ b.count
        for i in 0..<b.count { difference |= Int((i < a.count ? a[i] : 0) ^ b[i]) }
        return difference == 0 && !b.isEmpty
    }

    /// The token of an "Authorization: Bearer <token>" header.
    static func bearer(_ header: String?) -> String? {
        guard let header, header.count > 7, header.prefix(7).lowercased() == "bearer " else { return nil }
        return header.dropFirst(7).trimmingCharacters(in: .whitespaces)
    }
}

enum MCPOriginPolicy {
    /// The Host header must name this device the way a person would: a local IP address, localhost, a .local or Tailscale
    /// (.ts.net) name, or a single-label name. A public domain that resolves to the iPad (DNS rebinding) is refused.
    static func allowsHost(_ header: String) -> Bool {
        var host = header.lowercased()
        if host.hasPrefix("[") {
            guard let end = host.firstIndex(of: "]") else { return false }
            let rest = host[host.index(after: end)...]
            guard rest.isEmpty || (rest.hasPrefix(":") && UInt16(rest.dropFirst()) != nil) else { return false }
            return MCPPeerFilter.allows(address: String(host[host.index(after: host.startIndex)..<end])) == true
        }
        if let colon = host.lastIndex(of: ":") {
            guard UInt16(host[host.index(after: colon)...]) != nil else { return false }
            host = String(host[..<colon])
        }
        if host.hasSuffix(".") { host.removeLast() }
        if let ip = MCPPeerFilter.allows(address: host) { return ip }
        guard !host.isEmpty, host.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 || $0 == 95 })
        else { return false }
        return host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".ts.net") || !host.contains(".")
    }

    /// A browser sends Origin. Only a page served by this very device's loopback names passes.
    static func allowsOrigin(_ origin: String?) -> Bool {
        guard let origin else { return true }
        guard let c = URLComponents(string: origin), c.scheme == "http" || c.scheme == "https", let host = c.host else { return false }
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host.lowercased())
    }
}

/// After `limit` wrong codes from one address within `window` seconds, that address waits `block` seconds.
struct MCPThrottle {
    var limit = 5
    var window: TimeInterval = 60
    var block: TimeInterval = 30
    private var peers: [String: (count: Int, first: TimeInterval, until: TimeInterval)] = [:]

    func waitSeconds(_ peer: String, now: TimeInterval) -> Int? {
        guard let p = peers[peer], p.until > now else { return nil }
        return Int((p.until - now).rounded(.up))
    }

    mutating func wrongCode(_ peer: String, now: TimeInterval) {
        var p = peers[peer] ?? (count: 0, first: now, until: 0)
        if now - p.first > window { p = (count: 0, first: now, until: 0) }
        p.count += 1
        if p.count >= limit { p = (count: 0, first: now, until: now + block) }
        if peers[peer] == nil && peers.count >= 256, let oldest = peers.min(by: { $0.value.first < $1.value.first })?.key {
            peers[oldest] = nil
        }
        peers[peer] = p
    }

    mutating func rightCode(_ peer: String) { peers[peer] = nil }
}
