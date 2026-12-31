// Where a camera's video can be had: streams announced over MAVLink (VIDEO_STREAM_INFORMATION, mavlink.io camera service), and
// plain RTP over UDP with an unknown codec (the "UDP h.264 / h.265" sources of other ground stations, port 5600).

import Foundation

/// One stream that the vehicle or its camera announced.
public struct AnnouncedVideo: Equatable, Sendable, Identifiable {
    public enum Place: Equatable, Sendable {
        case address(String)        // rtsp://…
        case udpPort(UInt16)        // the camera sends here
        case unsupported(String)    // what it is, for the pilot
    }

    public let id: String
    public let name: String
    public let place: Place

    public init(_ m: MAV.VideoStreamInformation, component: UInt8) {
        id = "\(component)/\(m.streamId)"
        let title = MAVString.decode(m.name).trimmingCharacters(in: .whitespacesAndNewlines)
        let size = m.resolutionH > 0 && m.resolutionV > 0 ? " \(m.resolutionH) × \(m.resolutionV)" : ""
        name = (title.isEmpty ? "Camera \(m.streamId)" : title) + size
        let uri = MAVString.decode(m.uri).trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = uri.lowercased()
        // VIDEO_STREAM_TYPE: 0 RTSP, 1 RTP over UDP, 2 MPEG over TCP, 3 MPEG-TS over UDP.
        if lower.hasPrefix("rtsp://") || lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            place = .address(uri)
        } else if m.type == 1, let port = Self.port(uri) {
            place = .udpPort(port)
        } else {
            place = .unsupported(uri.isEmpty ? "no address given" : ["RTSP", "RTP", "MPEG over TCP", "MPEG-TS"][min(Int(m.type), 3)] + " is not supported")
        }
    }

    /// "5600", ":5600", "udp://0.0.0.0:5600" -> 5600.
    static func port(_ uri: String) -> UInt16? {
        guard let last = uri.split(separator: ":").last, let n = UInt16(last.filter { $0 != "/" }), n > 0 else { return nil }
        return n
    }
}

/// RTP whose codec nobody told us. H.264 and H.265 parameter sets can't be mistaken for each other, so the first complete picture
/// decides, until another sender (SSRC) takes over.
public struct RTPAutoDepacketizer: Sendable {
    private var h264: RTPDepacketizer? = RTPDepacketizer(codec: .h264)
    private var hevc: RTPDepacketizer? = RTPDepacketizer(codec: .hevc)
    private var source: Data?

    public init() {}

    public mutating func push(_ packet: Data) -> [VideoAccessUnit] {
        if packet.count >= 12 {
            let ssrc = Data(packet.dropFirst(8).prefix(4))
            if let old = source, old != ssrc { self = RTPAutoDepacketizer() }
            source = ssrc
        }
        let a = h264?.push(packet) ?? []
        if !a.isEmpty { hevc = nil; return a }
        let b = hevc?.push(packet) ?? []
        if !b.isEmpty { h264 = nil }
        return b
    }
}

/// How late the pictures are: compares the camera's clock (RTP timestamps, 90 kHz) with the time of arrival. On a link that is
/// slower than the stream every picture still arrives, only later and later, so "pictures arrive" does not mean "live".
/// The smallest delay seen counts as zero; the fixed part of the delay (camera, encoder) can't be measured this way.
public struct VideoDelayMeter: Sendable {
    private var last: (stamp: UInt32, arrival: Double)?
    private var offset = 0.0      // arrival minus camera time, relative to the first picture
    private var best = 0.0
    private var repeats = 0
    private var clockRuns = false

    public init() {}

    /// Seconds by which this picture is later than the quickest one so far. `arrival`: any steady clock, in seconds.
    public mutating func delay(stamp: UInt32, arrival: Double) -> Double {
        guard let last else {
            self.last = (stamp, arrival)
            return 0
        }
        // Some cameras send one picture in several parts with the same stamp. Only a clock that never moves is no clock.
        if stamp == last.stamp, repeats < 50 {
            repeats += 1
            guard clockRuns else { return 0 }
            return max(0, offset + arrival - last.arrival - best)
        }
        clockRuns = stamp != last.stamp
        repeats = 0
        self.last = (stamp, arrival)
        let waited = arrival - last.arrival
        let camera = Double(Int32(bitPattern: stamp &- last.stamp)) / 90_000
        // The camera started again, jumped, or sends no usable timestamps.
        if camera == 0 || camera < -1 || camera > waited + 10 {
            offset = 0
            best = 0
            return 0
        }
        offset += waited - camera
        // Two clocks never run equally fast; this much (0.03 %) is not a delay.
        best = min(best + max(0, waited) * 0.0003, offset)
        return offset - best
    }
}

public enum CameraAddress {
    /// Takes `user:password@` out of what the pilot typed, also when the password has characters that a URL would need escaped.
    public static func split(_ text: String) -> (address: String, user: String?, password: String?) {
        guard let scheme = text.range(of: "://") else { return (text, nil, nil) }
        let rest = text[scheme.upperBound...]
        let end = rest.firstIndex(where: { "/?#".contains($0) }) ?? rest.endIndex
        let authority = rest[..<end]
        let at: String.Index
        if let i = authority.lastIndex(of: "@") {
            at = i
        } else if let i = rest.lastIndex(of: "@"), let colon = authority.firstIndex(of: ":"),
                  UInt16(authority[authority.index(after: colon)...]) == nil || !authority[..<colon].contains(".") {
            at = i // "admin:pa/ss@host": the "/" belongs to the password, because "admin:pa" is no host and port
        } else {
            return (text, nil, nil)
        }
        let login = rest[..<at].split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map { part -> String in
            String(part).removingPercentEncoding ?? String(part)
        }
        return (String(text[..<scheme.upperBound]) + String(rest[rest.index(after: at)...]), login.first, login.count > 1 ? login[1] : nil)
    }

    /// The stream of `tools/pi_camera.sh` on the companion computer that also passes on the telemetry.
    public static func companion(host: String) -> String? {
        let h = host.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty, !h.contains(where: { " /?#@".contains($0) }) else { return nil }
        return "rtsp://\(h.contains(":") && !h.hasPrefix("[") ? "[\(h)]" : h):8554/cam"
    }

    public static func host(_ address: String) -> String? {
        URLComponents(string: address)?.host?.lowercased()
    }
}
