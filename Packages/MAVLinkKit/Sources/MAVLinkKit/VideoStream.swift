// Clean-room video stream parsing written from the public RFCs: 2326 (RTSP), 3550 (RTP), 6184 (H.264), 7798 (H.265), 4566 (SDP).

import Foundation

public enum VideoCodec: String, Sendable { case h264, hevc }

/// One complete picture.
public struct VideoAccessUnit: Equatable, Sendable {
    public let codec: VideoCodec
    public let nalUnits: [Data]          // without start codes; parameter sets and AUD left out
    public let parameterSets: [Data]     // latest complete set: h264 [SPS, PPS]; hevc [VPS, SPS, PPS]
    public let timestamp: UInt32         // RTP timestamp, 90 kHz
    public let isKeyframe: Bool
}

// MARK: - RTP

public struct RTPDepacketizer: Sendable {
    private static let maxPictureBytes = 8 * 1024 * 1024
    private static let maxNALs = 1024
    /// A packet this far behind the newest one is a late copy; further back means the sender jumped.
    private static let lateWindow: UInt16 = 512

    private let codec: VideoCodec
    private let initialSets: [Data]
    private var vps: Data?
    private var sps: Data?
    private var pps: Data?

    public private(set) var lostPackets: Int = 0

    private var ssrc: UInt32?
    private var lastSequence: UInt16?
    private var timestamp: UInt32?          // of the picture being assembled
    private var nals: [Data] = []
    private var fragment: [UInt8]?
    private var bytes = 0
    private var damaged = false
    private var needKeyframe = true
    private var sawSPS = false

    public init(codec: VideoCodec, parameterSets: [Data] = []) {
        self.codec = codec
        self.initialSets = parameterSets
        for set in parameterSets { storeParameterSet([UInt8](set)) }
        sawSPS = false
    }

    public mutating func push(_ packet: Data) -> [VideoAccessUnit] {
        let b = [UInt8](packet)
        guard b.count >= 12, b[0] >> 6 == 2 else { return [] }
        var offset = 12 + 4 * Int(b[0] & 0x0F)
        if b[0] & 0x10 != 0 {
            guard offset + 4 <= b.count else { return [] }
            offset += 4 + 4 * (Int(b[offset + 2]) << 8 | Int(b[offset + 3]))
        }
        var end = b.count
        if b[0] & 0x20 != 0 {
            let padding = Int(b[b.count - 1])
            guard padding > 0, padding <= end - offset else { return [] }
            end -= padding
        }
        guard offset <= end else { return [] }

        let marker = b[1] & 0x80 != 0
        let sequence = UInt16(b[2]) << 8 | UInt16(b[3])
        let time = Self.word(b, 4)
        let source = Self.word(b, 8)

        if let old = ssrc, old != source { reset() }
        ssrc = source

        var gap = false
        if let last = lastSequence {
            let ahead = sequence &- last
            if ahead == 0 || last &- sequence < Self.lateWindow { return [] }
            if ahead != 1 {
                gap = true
                if ahead < 0x8000 { lostPackets += Int(ahead) - 1 }
            }
        }
        lastSequence = sequence

        let payload = Array(b[offset..<end])
        var out: [VideoAccessUnit] = []

        if gap {
            needKeyframe = true
            if let current = timestamp, current != time {
                // The open picture never got its end.
                discard()
            }
        }
        if let current = timestamp, current != time, let unit = finish() { out.append(unit) }
        if gap {
            // Either the open picture has a hole, or this packet may be the middle of one.
            if timestamp != nil || !startsPicture(payload) { damaged = true }
        }
        timestamp = time

        if !payload.isEmpty {
            switch codec {
            case .h264: pushH264(payload)
            case .hevc: pushHEVC(payload)
            }
        }
        if marker, let unit = finish() { out.append(unit) }
        return out
    }

    private static func word(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])
    }

    private mutating func reset() {
        let lost = lostPackets
        self = RTPDepacketizer(codec: codec, parameterSets: initialSets)
        lostPackets = lost
    }

    private mutating func discard() {
        nals = []
        fragment = nil
        bytes = 0
        damaged = false
        timestamp = nil
        sawSPS = false
    }

    private mutating func spoil() {
        damaged = true
        nals = []
        fragment = nil
        bytes = 0
    }

    // MARK: payload formats

    private mutating func pushH264(_ p: [UInt8]) {
        let type = p[0] & 0x1F
        switch type {
        case 1...23:
            single(p)
        case 24:                                    // STAP-A
            aggregate(p, from: 1)
        case 28:                                    // FU-A
            guard p.count >= 2 else { return spoil() }
            let header: [UInt8] = [(p[0] & 0xE0) | (p[1] & 0x1F)]
            fragmentUnit(start: p[1] & 0x80 != 0, end: p[1] & 0x40 != 0, header: header, body: p[2...])
        default:
            spoil()
        }
    }

    private mutating func pushHEVC(_ p: [UInt8]) {
        guard p.count >= 2 else { return spoil() }
        let type = (p[0] >> 1) & 0x3F
        switch type {
        case 0..<48:
            single(p)
        case 48:                                    // aggregation packet
            aggregate(p, from: 2)
        case 49:                                    // fragmentation unit
            guard p.count >= 3 else { return spoil() }
            let header: [UInt8] = [(p[0] & 0x81) | ((p[2] & 0x3F) << 1), p[1]]
            fragmentUnit(start: p[2] & 0x80 != 0, end: p[2] & 0x40 != 0, header: header, body: p[3...])
        default:
            spoil()
        }
    }

    private mutating func single(_ p: [UInt8]) {
        if fragment != nil { spoil() }
        add(p)
    }

    private mutating func aggregate(_ p: [UInt8], from first: Int) {
        if fragment != nil { spoil() }
        var i = first
        while i + 2 <= p.count {
            let size = Int(p[i]) << 8 | Int(p[i + 1])
            i += 2
            guard size <= p.count - i else { return spoil() }
            if size > 0 { add(Array(p[i..<(i + size)])) }
            i += size
        }
    }

    private mutating func fragmentUnit(start: Bool, end: Bool, header: [UInt8], body: ArraySlice<UInt8>) {
        if damaged { return }
        if start {
            if fragment != nil { return spoil() }
            fragment = header
        } else if fragment == nil {
            return spoil()
        }
        fragment?.append(contentsOf: body)
        if bytes + (fragment?.count ?? 0) > Self.maxPictureBytes { return spoil() }
        if end, let whole = fragment {
            fragment = nil
            add(whole)
        }
    }

    // MARK: NAL units

    private func nalType(_ first: UInt8) -> UInt8 {
        codec == .h264 ? first & 0x1F : (first >> 1) & 0x3F
    }

    /// True when the NAL was a parameter set (and is now stored).
    @discardableResult
    private mutating func storeParameterSet(_ n: [UInt8]) -> Bool {
        guard let first = n.first else { return false }
        let type = nalType(first)
        switch codec {
        case .h264:
            if type == 7 { sps = Data(n); sawSPS = true; return true }
            if type == 8 { pps = Data(n); return true }
        case .hevc:
            if type == 32 { vps = Data(n); return true }
            if type == 33 { sps = Data(n); sawSPS = true; return true }
            if type == 34 { pps = Data(n); return true }
        }
        return false
    }

    private mutating func add(_ n: [UInt8]) {
        if damaged { return }
        guard n.count >= (codec == .h264 ? 1 : 2) else { return }
        if storeParameterSet(n) { return }
        let type = nalType(n[0])
        // Access unit delimiters and filler carry nothing for the decoder.
        if codec == .h264 ? (type == 9 || type == 12) : (type == 35 || type == 38) { return }
        bytes += n.count
        if bytes > Self.maxPictureBytes || nals.count >= Self.maxNALs { return spoil() }
        nals.append(Data(n))
    }

    /// Whether this payload can be the first packet of a picture.
    private func startsPicture(_ p: [UInt8]) -> Bool {
        guard p.count >= 2 else { return false }
        var at = 0
        var type = nalType(p[0])
        if codec == .h264 {
            if type == 24 {
                guard p.count >= 4 else { return false }
                at = 3
                type = nalType(p[at])
            } else if type == 28 {
                guard p[1] & 0x80 != 0 else { return false }
                type = p[1] & 0x1F
                at = 1
            }
            if type >= 6 && type <= 9 { return true }
            return (type == 1 || type == 5) && at + 1 < p.count && p[at + 1] & 0x80 != 0
        }
        if type == 48 {
            guard p.count >= 6 else { return false }
            at = 4
            type = nalType(p[at])
        } else if type == 49 {
            guard p.count >= 3, p[2] & 0x80 != 0 else { return false }
            type = p[2] & 0x3F
            at = 1                                  // so that at + 2 is the first slice byte
        }
        if (type >= 32 && type <= 35) || type == 39 { return true }
        return type < 32 && at + 2 < p.count && p[at + 2] & 0x80 != 0
    }

    private func isISlice(_ nal: Data) -> Bool {
        // Slice header: first_mb_in_slice ue(v), then slice_type ue(v).
        var rbsp: [UInt8] = []
        var zeros = 0
        for byte in nal.dropFirst().prefix(16) {
            if zeros >= 2 && byte == 3 { zeros = 0; continue }
            zeros = byte == 0 ? zeros + 1 : 0
            rbsp.append(byte)
        }
        var bit = 0
        func next() -> Int? {
            guard bit / 8 < rbsp.count else { return nil }
            let value = Int(rbsp[bit / 8] >> UInt8(7 - bit % 8)) & 1
            bit += 1
            return value
        }
        func golomb() -> Int? {
            var leading = 0
            while true {
                guard let b = next() else { return nil }
                if b == 1 { break }
                leading += 1
                if leading > 30 { return nil }
            }
            var suffix = 0
            for _ in 0..<leading {
                guard let b = next() else { return nil }
                suffix = suffix << 1 | b
            }
            return (1 << leading) - 1 + suffix
        }
        guard golomb() != nil, let sliceType = golomb() else { return false }
        return sliceType == 2 || sliceType == 7
    }

    private var completeSets: [Data]? {
        guard let s = sps, let p = pps else { return nil }
        if codec == .h264 { return [s, p] }
        guard let v = vps else { return nil }
        return [v, s, p]
    }

    private mutating func finish() -> VideoAccessUnit? {
        let time = timestamp
        let units = nals
        let bad = damaged || fragment != nil
        nals = []
        fragment = nil
        bytes = 0
        damaged = false
        timestamp = nil
        if bad {
            needKeyframe = true
            sawSPS = false
            return nil
        }
        var hasSlice = false
        var key = false
        for nal in units {
            guard let first = nal.first else { continue }
            let type = nalType(first)
            if codec == .h264 {
                if type >= 1 && type <= 5 { hasSlice = true }
                if type == 5 || (type == 1 && sawSPS && isISlice(nal)) { key = true }
            } else {
                if type < 32 { hasSlice = true }
                if type >= 16 && type <= 21 { key = true }
            }
        }
        // Parameter sets sent on their own stay pending for the next picture.
        guard hasSlice, let stamp = time else { return nil }
        sawSPS = false
        guard let sets = completeSets else {
            needKeyframe = true
            return nil
        }
        if needKeyframe && !key { return nil }
        needKeyframe = false
        return VideoAccessUnit(codec: codec, nalUnits: units, parameterSets: sets, timestamp: stamp, isKeyframe: key)
    }
}

// MARK: - RTSP

public enum RTSPEvent: Equatable {
    case send(Data)
    case playing(VideoCodec)
    case picture(VideoAccessUnit)
    case failed(String)
}

public struct RTSPClient {
    private enum Phase { case idle, options, describe, setup, play, playing, closed, failed }

    private static let maxHeader = 64 * 1024
    private static let maxBody = 256 * 1024
    private static let userAgent = "PossumPilot"

    public let host: String
    public let port: UInt16              // default 554

    private let requestURL: String       // never carries credentials
    private let user: String?
    private let password: String

    private var phase = Phase.idle
    private var cseq = 0
    private var pending = 0
    private var challenge: RTSPDigest.Challenge?
    private var retried = false
    private var nonceCount = 0
    private var session: String?
    private var hasGetParameter = false
    private var playURL = ""
    private var trackURL = ""
    private var codec = VideoCodec.h264
    private var depacketizer: RTPDepacketizer?
    private var rtpChannel: UInt8 = 0
    private var announced = false

    private var buffer: [UInt8] = []
    private var scanned = 0              // bytes already searched for the end of a header
    private var needed = 0               // size of the text message being waited for

    /// nil when the text is not a usable rtsp:// URL.
    public init?(url: String) {
        let text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased().hasPrefix("rtsp://"),
              !text.unicodeScalars.contains(where: { $0.value <= 32 || $0.value == 127 }) else { return nil }
        let rest = text.dropFirst(7)
        let cut = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
        var authority = rest[rest.startIndex..<cut]
        let path = rest[cut...]
        var name: String?
        var secret = ""
        if let at = authority.lastIndex(of: "@") {
            let info = authority[authority.startIndex..<at]
            let parts = info.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            let first = parts.first.map { String($0) } ?? ""
            name = first.removingPercentEncoding ?? first
            if parts.count > 1 {
                let second = String(parts[1])
                secret = second.removingPercentEncoding ?? second
            }
            authority = authority[authority.index(after: at)...]
        }
        var hostText: Substring
        var portText: Substring?
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]") else { return nil }
            hostText = authority[authority.index(after: authority.startIndex)..<close]
            let after = authority[authority.index(after: close)...]
            if !after.isEmpty {
                guard after.hasPrefix(":") else { return nil }
                portText = after.dropFirst()
            }
        } else if let colon = authority.firstIndex(of: ":") {
            hostText = authority[authority.startIndex..<colon]
            portText = authority[authority.index(after: colon)...]
        } else {
            hostText = authority
        }
        guard !hostText.isEmpty else { return nil }
        var number: UInt16 = 554
        if let p = portText, !p.isEmpty {
            guard let value = UInt16(p), value > 0 else { return nil }
            number = value
        }
        host = String(hostText)
        port = number
        requestURL = "rtsp://" + String(authority) + String(path)
        user = name
        password = secret
    }

    /// The first request (OPTIONS).
    public mutating func start() -> Data {
        phase = .options
        playURL = requestURL
        retried = false
        return request("OPTIONS", requestURL)
    }

    /// nil unless playing; GET_PARAMETER if the server lists it, else OPTIONS.
    public mutating func keepAlive() -> Data? {
        guard phase == .playing else { return nil }
        return request(hasGetParameter ? "GET_PARAMETER" : "OPTIONS", playURL)
    }

    public mutating func teardown() -> Data? {
        guard session != nil, phase == .play || phase == .playing else { return nil }
        let data = request("TEARDOWN", playURL)
        phase = .closed
        return data
    }

    public mutating func receive(_ data: Data) -> [RTSPEvent] {
        guard phase != .failed, phase != .closed else { return [] }
        buffer.append(contentsOf: data)
        var events: [RTSPEvent] = []
        var at = 0
        while phase != .failed && at < buffer.count {
            let available = buffer.count - at
            if needed == 0 && buffer[at] == 0x24 {                    // '$' interleaved frame
                guard available >= 4 else { break }
                let length = Int(buffer[at + 2]) << 8 | Int(buffer[at + 3])
                guard available >= 4 + length else { break }
                if buffer[at + 1] == rtpChannel && (phase == .play || phase == .playing) {
                    media(Data(buffer[(at + 4)..<(at + 4 + length)]), &events)
                }
                at += 4 + length
                scanned = 0
                continue
            }
            if needed == 0 && (buffer[at] == 13 || buffer[at] == 10) {
                at += 1
                scanned = 0
                continue
            }
            if needed > available { break }
            var headerLength = 0
            var i = max(scanned - 3, 1)
            while i < available {
                if buffer[at + i] == 10 {
                    if buffer[at + i - 1] == 10 || (i >= 2 && buffer[at + i - 1] == 13 && buffer[at + i - 2] == 10) {
                        headerLength = i + 1
                        break
                    }
                }
                i += 1
            }
            if headerLength == 0 {
                scanned = available
                if available > Self.maxHeader { fail("The camera sent an answer that is too long.", &events) }
                break
            }
            if headerLength > Self.maxHeader {
                fail("The camera sent an answer that is too long.", &events)
                break
            }
            let message = Message(String(decoding: buffer[at..<(at + headerLength)], as: UTF8.self))
            var bodyLength = 0
            if let text = message.header("content-length") {
                guard let value = Int(text), value >= 0, value <= Self.maxBody else {
                    fail("The camera sent an answer that is too long.", &events)
                    break
                }
                bodyLength = value
            }
            if available < headerLength + bodyLength {
                needed = headerLength + bodyLength
                break
            }
            let body = String(decoding: buffer[(at + headerLength)..<(at + headerLength + bodyLength)], as: UTF8.self)
            at += headerLength + bodyLength
            needed = 0
            scanned = 0
            handle(message, body, &events)
        }
        if phase == .failed {
            buffer = []
        } else if at > 0 {
            buffer.removeFirst(min(at, buffer.count))
        }
        return events
    }

    // MARK: messages

    private struct Message {
        var start = ""
        var headers: [(String, String)] = []

        init(_ text: String) {
            let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n")
            start = lines.first.map { String($0) } ?? ""
            for line in lines.dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let name = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
                headers.append((name, value))
            }
        }

        func header(_ name: String) -> String? { headers.first(where: { $0.0 == name })?.1 }
        func all(_ name: String) -> [String] { headers.filter { $0.0 == name }.map { $0.1 } }
    }

    private mutating func request(_ method: String, _ url: String, _ extra: [String] = []) -> Data {
        cseq += 1
        pending = cseq
        var lines = ["\(method) \(url) RTSP/1.0", "CSeq: \(cseq)", "User-Agent: \(Self.userAgent)"]
        if let s = session { lines.append("Session: \(s)") }
        if let c = challenge, let name = user {
            nonceCount += 1
            let cnonce = String(UInt64.random(in: 0...UInt64.max), radix: 16)
            lines.append("Authorization: " + c.authorization(user: name, password: password, method: method,
                                                             uri: url, count: nonceCount, cnonce: cnonce))
        }
        lines.append(contentsOf: extra)
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    private mutating func fail(_ text: String, _ events: inout [RTSPEvent]) {
        phase = .failed
        events.append(.failed(text))
    }

    private mutating func media(_ packet: Data, _ events: inout [RTSPEvent]) {
        let pictures = depacketizer?.push(packet) ?? []
        if pictures.isEmpty { return }
        announce(&events)
        for picture in pictures { events.append(.picture(picture)) }
    }

    private mutating func announce(_ events: inout [RTSPEvent]) {
        if announced { return }
        announced = true
        events.append(.playing(codec))
    }

    private mutating func handle(_ message: Message, _ body: String, _ events: inout [RTSPEvent]) {
        let parts = message.start.split(separator: " ")
        guard message.start.hasPrefix("RTSP/") else {
            // A request from the server.
            guard parts.count >= 3, parts[parts.count - 1].hasPrefix("RTSP/") else {
                return fail("The camera sent an answer that is not RTSP.", &events)
            }
            let number = (message.header("cseq") ?? "").filter { $0.isASCII && $0.isNumber }
            events.append(.send(Data("RTSP/1.0 200 OK\r\nCSeq: \(number)\r\n\r\n".utf8)))
            return
        }
        guard parts.count >= 2, let code = Int(parts[1]) else {
            return fail("The camera sent an answer that is not RTSP.", &events)
        }
        if code < 200 { return }
        if let text = message.header("cseq"), Int(text) != pending { return }
        // Keep-alive answers need nothing.
        if phase == .playing || phase == .idle { return }

        if code == 401 { return unauthorized(message, &events) }
        if code != 200 && phase != .options {
            switch code {
            case 404: return fail("The camera answered 404 (stream not found). Check the address.", &events)
            case 453, 503: return fail("The camera is busy (\(code)). Close other viewers and try again.", &events)
            case 461: return fail("The camera does not allow video over this connection (461).", &events)
            default: return fail("The camera answered \(code). Check the address.", &events)
            }
        }
        retried = false

        switch phase {
        case .options:
            if message.all("public").contains(where: { $0.uppercased().contains("GET_PARAMETER") }) {
                hasGetParameter = true
            }
            phase = .describe
            events.append(.send(request("DESCRIBE", requestURL, ["Accept: application/sdp"])))
        case .describe:
            var base = requestURL
            if let b = message.header("content-base") ?? message.header("content-location"), !b.isEmpty {
                base = Self.resolve(b, base: requestURL)
            }
            guard describe(body, base: base) else {
                return fail("The camera offers no H.264 or H.265 video.", &events)
            }
            phase = .setup
            events.append(.send(request("SETUP", trackURL, ["Transport: RTP/AVP/TCP;unicast;interleaved=0-1"])))
        case .setup:
            if let value = message.header("session") {
                let id = value.split(separator: ";").first.map { String($0) } ?? ""
                let trimmed = id.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { session = trimmed }
            }
            for item in (message.header("transport") ?? "").split(separator: ";") {
                let text = item.trimmingCharacters(in: .whitespaces).lowercased()
                if text.hasPrefix("interleaved="),
                   let first = text.dropFirst("interleaved=".count).split(separator: "-").first,
                   let channel = UInt8(first) {
                    rtpChannel = channel
                }
            }
            phase = .play
            events.append(.send(request("PLAY", playURL, ["Range: npt=0.000-"])))
        case .play:
            phase = .playing
            announce(&events)
        default:
            break
        }
    }

    private mutating func unauthorized(_ message: Message, _ events: inout [RTSPEvent]) {
        guard user != nil else { return fail("The camera needs a user name and password.", &events) }
        guard !retried else { return fail("The camera did not accept the user name or password.", &events) }
        let offers = message.all("www-authenticate").compactMap { RTSPDigest.Challenge($0) }
        guard let best = offers.first(where: { !$0.isBasic }) ?? offers.first else {
            return fail("The camera asks for a sign-in method this app does not support.", &events)
        }
        challenge = best
        nonceCount = 0
        retried = true
        switch phase {
        case .options: events.append(.send(request("OPTIONS", requestURL)))
        case .describe: events.append(.send(request("DESCRIBE", requestURL, ["Accept: application/sdp"])))
        case .setup: events.append(.send(request("SETUP", trackURL, ["Transport: RTP/AVP/TCP;unicast;interleaved=0-1"])))
        case .play: events.append(.send(request("PLAY", playURL, ["Range: npt=0.000-"])))
        default: break
        }
    }

    // MARK: SDP and URLs

    /// Picks the first H.264 / H.265 video media. False when there is none.
    private mutating func describe(_ sdp: String, base: String) -> Bool {
        struct Media {
            var video = false
            var control: String?
            var maps: [(String, VideoCodec)] = []
            var formats: [String: String] = [:]
        }
        var sessionControl: String?
        var media: [Media] = []
        for raw in sdp.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("m=") {
                var m = Media()
                m.video = line.hasPrefix("m=video ")
                media.append(m)
            } else if line.hasPrefix("a=control:") {
                let value = String(line.dropFirst("a=control:".count))
                if media.isEmpty { sessionControl = value } else { media[media.count - 1].control = value }
            } else if line.hasPrefix("a=rtpmap:") && !media.isEmpty {
                let parts = line.dropFirst("a=rtpmap:".count).split(separator: " ")
                guard parts.count >= 2 else { continue }
                let name = (parts[1].split(separator: "/").first.map { String($0) } ?? "").uppercased()
                if name == "H264" { media[media.count - 1].maps.append((String(parts[0]), .h264)) }
                if name == "H265" || name == "HEVC" { media[media.count - 1].maps.append((String(parts[0]), .hevc)) }
            } else if line.hasPrefix("a=fmtp:") && !media.isEmpty {
                let parts = line.dropFirst("a=fmtp:".count).split(separator: " ", maxSplits: 1)
                guard parts.count == 2 else { continue }
                media[media.count - 1].formats[String(parts[0])] = String(parts[1])
            }
        }
        guard let chosen = media.first(where: { $0.video && !$0.maps.isEmpty }),
              let map = chosen.maps.first else { return false }

        var values: [String: String] = [:]
        for item in (chosen.formats[map.0] ?? "").split(separator: ";") {
            let pair = item.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            values[pair[0].trimmingCharacters(in: .whitespaces).lowercased()] = String(pair[1])
        }
        let keys = map.1 == .h264 ? ["sprop-parameter-sets"] : ["sprop-vps", "sprop-sps", "sprop-pps"]
        var sets: [Data] = []
        for key in keys {
            for item in (values[key] ?? "").split(separator: ",") {
                var text = item.trimmingCharacters(in: .whitespaces)
                while text.count % 4 != 0 { text += "=" }
                if let data = Data(base64Encoded: text), !data.isEmpty { sets.append(data) }
            }
        }
        codec = map.1
        depacketizer = RTPDepacketizer(codec: map.1, parameterSets: sets)
        playURL = Self.resolve(sessionControl, base: base)
        trackURL = Self.resolve(chosen.control, base: base)
        return true
    }

    /// Control URL resolution as cameras expect it: relative names are appended to the base.
    static func resolve(_ control: String?, base: String) -> String {
        let value = (control ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty || value == "*" { return base }
        var result: String
        if value.lowercased().hasPrefix("rtsp://") {
            result = value
        } else if value.hasPrefix("/") {
            let afterScheme = base.index(base.startIndex, offsetBy: min(7, base.count))
            let slash = base[afterScheme...].firstIndex(where: { $0 == "/" || $0 == "?" }) ?? base.endIndex
            result = String(base[base.startIndex..<slash]) + value
        } else {
            result = base.hasSuffix("/") ? base + value : base + "/" + value
        }
        result = String(String.UnicodeScalarView(result.unicodeScalars.filter { $0.value >= 32 && $0.value != 127 }))
        result = result.replacingOccurrences(of: " ", with: "%20")
        // Credentials never go into a request line.
        if result.lowercased().hasPrefix("rtsp://") {
            let rest = result.dropFirst(7)
            let cut = rest.firstIndex(where: { $0 == "/" || $0 == "?" }) ?? rest.endIndex
            if let at = rest[rest.startIndex..<cut].lastIndex(of: "@") {
                result = "rtsp://" + String(rest[rest.index(after: at)...])
            }
        }
        return result
    }
}

// MARK: - Sign-in (Basic and Digest)

enum RTSPDigest {
    struct Challenge {
        let isBasic: Bool
        private var values: [String: String] = [:]

        /// nil for schemes or algorithms that are not supported.
        init?(_ header: String) {
            let text = header.trimmingCharacters(in: .whitespaces)
            let lower = text.lowercased()
            if lower.hasPrefix("basic") {
                isBasic = true
                return
            }
            guard lower.hasPrefix("digest") else { return nil }
            isBasic = false
            var key = ""
            var value = ""
            var inValue = false
            var quoted = false
            var escaped = false
            for c in text.dropFirst(6) + "," {
                if escaped { value.append(c); escaped = false }
                else if quoted && c == "\\" { escaped = true }
                else if c == "\"" { quoted.toggle() }
                else if c == "," && !quoted {
                    let name = key.trimmingCharacters(in: .whitespaces).lowercased()
                    if !name.isEmpty { values[name] = value.trimmingCharacters(in: .whitespaces) }
                    key = ""
                    value = ""
                    inValue = false
                } else if c == "=" && !inValue { inValue = true }
                else if inValue { value.append(c) }
                else { key.append(c) }
            }
            guard values["nonce"] != nil else { return nil }
            let algorithm = (values["algorithm"] ?? "MD5").uppercased()
            guard algorithm == "MD5" || algorithm == "MD5-SESS" else { return nil }
            if let qop = values["qop"], !Self.offersAuth(qop) { return nil }
        }

        private static func offersAuth(_ qop: String) -> Bool {
            qop.split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == "auth" }
        }

        func authorization(user: String, password: String, method: String, uri: String, count: Int, cnonce: String) -> String {
            if isBasic { return "Basic " + Data("\(user):\(password)".utf8).base64EncodedString() }
            let realm = values["realm"] ?? ""
            let nonce = values["nonce"] ?? ""
            let qop: String? = values["qop"] == nil ? nil : "auth"
            let nc = String(format: "%08x", count)
            let session = (values["algorithm"] ?? "").uppercased() == "MD5-SESS"
            let answer = RTSPDigest.response(user: user, password: password, realm: realm, nonce: nonce,
                                             method: method, uri: uri, qop: qop, nc: nc, cnonce: cnonce,
                                             session: session)
            var out = "Digest username=\"\(Self.quote(user))\", realm=\"\(Self.quote(realm))\", "
            out += "nonce=\"\(Self.quote(nonce))\", uri=\"\(Self.quote(uri))\", response=\"\(answer)\""
            if let q = qop { out += ", qop=\(q), nc=\(nc), cnonce=\"\(cnonce)\"" }
            if let algorithm = values["algorithm"] { out += ", algorithm=\(algorithm)" }
            if let opaque = values["opaque"] { out += ", opaque=\"\(Self.quote(opaque))\"" }
            return out
        }

        private static func quote(_ s: String) -> String {
            let clean = String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 32 && $0.value != 127 }))
            return clean.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        }
    }

    static func response(user: String, password: String, realm: String, nonce: String, method: String,
                         uri: String, qop: String?, nc: String, cnonce: String, session: Bool = false) -> String {
        var ha1 = md5("\(user):\(realm):\(password)")
        if session { ha1 = md5("\(ha1):\(nonce):\(cnonce)") }
        let ha2 = md5("\(method):\(uri)")
        if let q = qop { return md5("\(ha1):\(nonce):\(nc):\(cnonce):\(q):\(ha2)") }
        return md5("\(ha1):\(nonce):\(ha2)")
    }

    /// MD5 (RFC 1321) as lower-case hex; only for Digest sign-in.
    static func md5(_ text: String) -> String {
        let shifts: [UInt32] = [7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21]
        var message = [UInt8](text.utf8)
        let bitLength = UInt64(message.count) &* 8
        message.append(0x80)
        while message.count % 64 != 56 { message.append(0) }
        for i in 0..<8 { message.append(UInt8(truncatingIfNeeded: bitLength >> UInt64(8 * i))) }

        var state: [UInt32] = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476]
        for block in stride(from: 0, to: message.count, by: 64) {
            var m = [UInt32](repeating: 0, count: 16)
            for i in 0..<64 { m[i / 4] |= UInt32(message[block + i]) << UInt32(8 * (i % 4)) }
            var a = state[0]
            var b = state[1]
            var c = state[2]
            var d = state[3]
            for i in 0..<64 {
                let f: UInt32
                let g: Int
                switch i / 16 {
                case 0: f = (b & c) | (~b & d); g = i
                case 1: f = (d & b) | (~d & c); g = (5 * i + 1) % 16
                case 2: f = b ^ c ^ d; g = (3 * i + 5) % 16
                default: f = c ^ (b | ~d); g = (7 * i) % 16
                }
                let k = UInt32(abs(sin(Double(i + 1))) * 4294967296.0)
                let sum = a &+ f &+ k &+ m[g]
                let s = shifts[(i / 16) * 4 + i % 4]
                a = d
                d = c
                c = b
                b = b &+ ((sum << s) | (sum >> (32 - s)))
            }
            state[0] = state[0] &+ a
            state[1] = state[1] &+ b
            state[2] = state[2] &+ c
            state[3] = state[3] &+ d
        }
        let digits = Array("0123456789abcdef")
        var hex = ""
        for word in state {
            for i in 0..<4 {
                let byte = Int((word >> UInt32(8 * i)) & 0xFF)
                hex.append(digits[byte >> 4])
                hex.append(digits[byte & 15])
            }
        }
        return hex
    }
}

// MARK: - MJPEG

public struct MJPEGParser {
    private enum State { case seek, counted(Int), markers, entropy }

    private static let maxImage = 8 * 1024 * 1024
    private static let keptPreamble = 4096

    private var buffer: [UInt8] = []
    private var base = 0             // start of the preamble or of the current image
    private var cursor = 0           // next byte to look at
    private var state = State.seek

    public init() {}

    /// Complete JPEG images from a multipart/x-mixed-replace body in any chunking.
    public mutating func push(_ data: Data) -> [Data] {
        buffer.append(contentsOf: data)
        var images: [Data] = []
        while step(&images) {}
        if base > 0 {
            buffer.removeFirst(min(base, buffer.count))
            cursor -= base
            base = 0
        }
        return images
    }

    /// Does one piece of work; false when more data is needed.
    private mutating func step(_ images: inout [Data]) -> Bool {
        let count = buffer.count
        switch state {
        case .seek:
            while cursor + 2 < count {
                if buffer[cursor] == 0xFF && buffer[cursor + 1] == 0xD8 && buffer[cursor + 2] == 0xFF {
                    let length = contentLength(before: cursor)
                    base = cursor
                    if let n = length, n >= 4, n <= Self.maxImage {
                        state = .counted(n)
                    } else {
                        state = .markers
                        cursor += 2
                    }
                    return true
                }
                cursor += 1
            }
            base = max(base, cursor - Self.keptPreamble)
            return false
        case .counted(let length):
            guard count - base >= length else { return false }
            images.append(Data(buffer[base..<(base + length)]))
            base += length
            cursor = base
            state = .seek
            return true
        case .markers:
            while cursor + 1 < count {
                if cursor - base > Self.maxImage { return abandon() }
                if buffer[cursor] != 0xFF || buffer[cursor + 1] == 0xFF {
                    cursor += 1
                    continue
                }
                let marker = buffer[cursor + 1]
                if marker == 0xD9 {
                    let end = cursor + 2
                    if end - base > Self.maxImage { return abandon() }
                    images.append(Data(buffer[base..<end]))
                    base = end
                    cursor = end
                    state = .seek
                    return true
                }
                if marker <= 0x01 || (marker >= 0xD0 && marker <= 0xD8) {
                    cursor += 2
                    continue
                }
                guard cursor + 3 < count else { break }
                let length = Int(buffer[cursor + 2]) << 8 | Int(buffer[cursor + 3])
                cursor += 2 + max(length, 0)
                if marker == 0xDA {
                    state = .entropy
                    return true
                }
            }
        case .entropy:
            while cursor + 1 < count {
                if buffer[cursor] != 0xFF || buffer[cursor + 1] == 0xFF {
                    cursor += 1
                    continue
                }
                let marker = buffer[cursor + 1]
                if marker == 0x00 || (marker >= 0xD0 && marker <= 0xD7) {
                    cursor += 2
                    continue
                }
                state = .markers
                return true
            }
        }
        if count - base > Self.maxImage { return abandon() }
        return false
    }

    /// Gives up on an oversized image and looks for the next one.
    private mutating func abandon() -> Bool {
        cursor = min(max(cursor, base + 2), buffer.count)
        base = cursor
        state = .seek
        return true
    }

    /// The Content-Length of the part headers that end right before `soi`.
    private func contentLength(before soi: Int) -> Int? {
        let low = max(base, soi - Self.keptPreamble)
        guard soi - low >= 2, buffer[soi - 1] == 10 else { return nil }
        let blank = buffer[soi - 2] == 10 || (soi - low >= 3 && buffer[soi - 2] == 13 && buffer[soi - 3] == 10)
        guard blank else { return nil }
        let text = String(decoding: buffer[low..<soi], as: UTF8.self).lowercased()
        guard let found = text.range(of: "content-length:", options: .backwards) else { return nil }
        let digits = text[found.upperBound...].drop(while: { $0 == " " || $0 == "\t" }).prefix(while: { $0.isASCII && $0.isNumber })
        return Int(digits)
    }
}

// MARK: - Framing

public enum VideoFraming {
    /// NAL units with 4-byte big-endian lengths, as CMSampleBuffer needs.
    public static func lengthPrefixed(_ nals: [Data]) -> Data {
        var out = Data()
        for nal in nals where !nal.isEmpty {
            let n = UInt32(truncatingIfNeeded: nal.count)
            out.append(contentsOf: [UInt8(truncatingIfNeeded: n >> 24), UInt8(truncatingIfNeeded: n >> 16),
                                    UInt8(truncatingIfNeeded: n >> 8), UInt8(truncatingIfNeeded: n)])
            out.append(nal)
        }
        return out
    }
}
