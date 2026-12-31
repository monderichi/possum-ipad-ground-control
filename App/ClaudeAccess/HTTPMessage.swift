// A small HTTP/1.1 server side: an incremental request parser (bytes in, request or error out) and a response writer.
// Written from RFC 9112 (HTTP/1.1 message syntax: request line, header fields, Content-Length) and RFC 9110
// (HTTP semantics: status codes, Expect: 100-continue). Pure value types, no networking.

import Foundation

struct MCPHTTPRequest: Equatable {
    var method: String
    var target: String
    var http11: Bool
    /// Names in lower case.
    var headers: [String: String]
    var body: Data

    var path: String { String(target.prefix { $0 != "?" && $0 != "#" }) }

    var keepAlive: Bool {
        let tokens = (headers["connection"] ?? "").lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if tokens.contains("close") { return false }
        return http11 || tokens.contains("keep-alive")
    }
}

struct MCPHTTPFailure: Equatable {
    var status: Int
    var detail: String
}

enum MCPHTTPEvent: Equatable {
    case needMore
    /// The client waits for "100 Continue" before it sends the body. Reported once.
    case sendContinue
    case request(MCPHTTPRequest)
    /// The stream cannot be used any further: answer and close.
    case failure(MCPHTTPFailure)
}

struct MCPHTTPParser {
    static let maxHeaderBytes = 16 * 1024
    static let maxBodyBytes = 256 * 1024

    private var buffer: [UInt8] = []
    private var head: MCPHTTPRequest?
    private var bodyLength = 0
    private var continueDue = false
    private var broken: MCPHTTPFailure?

    var bufferedBytes: Int { buffer.count }

    mutating func feed(_ data: Data) {
        if broken == nil { buffer.append(contentsOf: data) }
    }

    mutating func next() -> MCPHTTPEvent {
        if let broken { return .failure(broken) }
        if head == nil {
            // RFC 9112 2.2: ignore empty lines before the request line.
            while buffer.count >= 2 && buffer[0] == 13 && buffer[1] == 10 { buffer.removeFirst(2) }
            guard let end = headerEnd() else {
                if buffer.count > Self.maxHeaderBytes { return fail(431, "headers too large") }
                if hasBareLineFeed(buffer.count) { return fail(400, "line endings must be CR LF") }
                return .needMore
            }
            if end + 4 > Self.maxHeaderBytes { return fail(431, "headers too large") }
            let block = Array(buffer[0..<end])
            buffer.removeFirst(end + 4)
            if let failure = parseHead(block) { return fail(failure.status, failure.detail) }
        }
        guard var request = head else { return .needMore }
        if buffer.count < bodyLength {
            if continueDue {
                continueDue = false
                return .sendContinue
            }
            return .needMore
        }
        request.body = Data(buffer[0..<bodyLength])
        buffer.removeFirst(bodyLength)
        head = nil
        bodyLength = 0
        continueDue = false
        return .request(request)
    }

    private mutating func fail(_ status: Int, _ detail: String) -> MCPHTTPEvent {
        let f = MCPHTTPFailure(status: status, detail: detail)
        broken = f
        buffer = []
        head = nil
        return .failure(f)
    }

    private func headerEnd() -> Int? {
        guard buffer.count >= 4 else { return nil }
        for i in 0...(buffer.count - 4) where buffer[i] == 13 && buffer[i + 1] == 10 && buffer[i + 2] == 13 && buffer[i + 3] == 10 {
            return i
        }
        return nil
    }

    private func hasBareLineFeed(_ count: Int) -> Bool {
        for i in 0..<count where buffer[i] == 10 && (i == 0 || buffer[i - 1] != 13) { return true }
        return false
    }

    private static func isToken(_ s: Substring) -> Bool {
        !s.isEmpty && s.unicodeScalars.allSatisfy {
            $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || "!#$%&'*+-.^_`|~".unicodeScalars.contains($0))
        }
    }

    private mutating func parseHead(_ block: [UInt8]) -> MCPHTTPFailure? {
        // Split at CR LF; any other CR, LF or control byte is an error. Bytes are read as Latin-1.
        var lines: [String] = []
        var line = String.UnicodeScalarView()
        var i = 0
        while i < block.count {
            let b = block[i]
            if b == 13 {
                guard i + 1 < block.count, block[i + 1] == 10 else { return MCPHTTPFailure(status: 400, detail: "stray CR") }
                lines.append(String(line))
                line = String.UnicodeScalarView()
                i += 2
                continue
            }
            if (b < 32 && b != 9) || b == 127 { return MCPHTTPFailure(status: 400, detail: "control character in headers") }
            line.append(Unicode.Scalar(b))
            i += 1
        }
        lines.append(String(line))

        let parts = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3, Self.isToken(parts[0]), !parts[1].isEmpty else {
            return MCPHTTPFailure(status: 400, detail: "bad request line")
        }
        let version = parts[2]
        guard version == "HTTP/1.1" || version == "HTTP/1.0" else {
            return version.hasPrefix("HTTP/") ? MCPHTTPFailure(status: 505, detail: "only HTTP/1.x")
                : MCPHTTPFailure(status: 400, detail: "bad request line")
        }

        var headers: [String: String] = [:]
        for raw in lines.dropFirst() {
            guard let colon = raw.firstIndex(of: ":"), Self.isToken(raw[raw.startIndex..<colon]) else {
                return MCPHTTPFailure(status: 400, detail: "bad header line")
            }
            let name = raw[raw.startIndex..<colon].lowercased()
            let value = raw[raw.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            if let old = headers[name] {
                if ["host", "authorization", "origin", "content-type"].contains(name) || (name == "content-length" && old != value) {
                    return MCPHTTPFailure(status: 400, detail: "repeated \(name) header")
                }
                if name != "content-length" { headers[name] = old + ", " + value }
            } else {
                headers[name] = value
            }
        }

        // Only Content-Length bodies: a chunked request is answered with 411.
        if headers["transfer-encoding"] != nil {
            return headers["content-length"] != nil ? MCPHTTPFailure(status: 400, detail: "both Content-Length and Transfer-Encoding")
                : MCPHTTPFailure(status: 411, detail: "send a Content-Length, chunked bodies are not supported")
        }
        var length = 0
        if let text = headers["content-length"] {
            guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }) else {
                return MCPHTTPFailure(status: 400, detail: "bad Content-Length")
            }
            guard text.count <= 9, let n = Int(text), n <= Self.maxBodyBytes else {
                return MCPHTTPFailure(status: 413, detail: "request body too large")
            }
            length = n
        } else if parts[0] == "POST" {
            return MCPHTTPFailure(status: 411, detail: "POST needs a Content-Length")
        }
        if let expect = headers["expect"] {
            guard expect.lowercased() == "100-continue" else { return MCPHTTPFailure(status: 417, detail: "unknown Expect") }
            continueDue = version == "HTTP/1.1" && length > 0
        } else {
            continueDue = false
        }
        bodyLength = length
        head = MCPHTTPRequest(method: String(parts[0]), target: String(parts[1]), http11: version == "HTTP/1.1",
                              headers: headers, body: Data())
        return nil
    }
}

struct MCPHTTPResponse {
    var status: Int
    var headers: [(String, String)] = []
    var body = Data()
    var close = false

    static func text(_ status: Int, _ message: String, headers: [(String, String)] = [], close: Bool = false) -> MCPHTTPResponse {
        MCPHTTPResponse(status: status, headers: [("Content-Type", "text/plain; charset=utf-8")] + headers,
                        body: Data((message + "\n").utf8), close: close)
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 202: return "Accepted"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 411: return "Length Required"
        case 413: return "Content Too Large"
        case 415: return "Unsupported Media Type"
        case 417: return "Expectation Failed"
        case 429: return "Too Many Requests"
        case 431: return "Request Header Fields Too Large"
        case 505: return "HTTP Version Not Supported"
        default: return "Error"
        }
    }

    func serialized() -> Data {
        var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
        for (name, value) in headers { head += "\(name): \(value)\r\n" }
        head += "Content-Length: \(body.count)\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n"
        if close { head += "Connection: close\r\n" }
        head += "\r\n"
        var out = Data(head.utf8)
        out.append(body)
        return out
    }
}
