// Clean-room reimplementation from public specifications (mavlink.io "Mission Protocol"
// https://mavlink.io/en/services/mission.html, mavlink.io "File Formats" (QGC WPL 110)
// https://mavlink.io/en/file_formats/, common.xml MAV_CMD / MAV_FRAME / MAV_MISSION_RESULT, ArduPilot docs
// "Mission Commands" and the ArduPilot mission protocol notes, standard great-circle / shoelace geometry) and
// docs/cleanroom/MissionProtocol.md; see docs/CLEANROOM_LOG.md. Not derived from Mission Planner.

import Foundation

public enum MissionType: UInt8, CaseIterable {
    case mission = 0, fence = 1, rally = 2

    public var label: String {
        switch self {
        case .mission: return "Mission"
        case .fence: return "Fence"
        case .rally: return "Rally"
        }
    }
}

public enum MAVFrame {
    public static let global: UInt8 = 0
    public static let globalRelativeAlt: UInt8 = 3
    public static let globalTerrainAlt: UInt8 = 10
}

public enum MissionCmd {
    public static let waypoint: UInt16 = 16
    public static let loiterUnlim: UInt16 = 17
    public static let loiterTurns: UInt16 = 18
    public static let loiterTime: UInt16 = 19
    public static let returnToLaunch: UInt16 = 20
    public static let land: UInt16 = 21
    public static let takeoff: UInt16 = 22
    public static let splineWaypoint: UInt16 = 82
    public static let doJump: UInt16 = 177
    public static let doChangeSpeed: UInt16 = 178
    public static let doSetCamTriggDist: UInt16 = 206
    public static let fencePolygonInclusion: UInt16 = 5001
    public static let fencePolygonExclusion: UInt16 = 5002
    public static let fenceCircleInclusion: UInt16 = 5003
    public static let fenceCircleExclusion: UInt16 = 5004
    public static let rallyPoint: UInt16 = 5100

    private static let locationCommands: Set<UInt16> = [16, 17, 18, 19, 21, 22, 31, 82, 84, 85, 94, 195, 201,
                                                        5001, 5002, 5003, 5004, 5100]

    /// Commands whose x/y are a position drawn on the map.
    public static func hasLocation(_ cmd: UInt16) -> Bool { locationCommands.contains(cmd) }
}

public struct MissionItem: Equatable {
    public var seq: UInt16
    public var frame: UInt8
    public var command: UInt16
    public var current: UInt8
    public var autocontinue: UInt8
    public var param1: Float
    public var param2: Float
    public var param3: Float
    public var param4: Float
    /// Latitude × 1e7.
    public var x: Int32
    /// Longitude × 1e7.
    public var y: Int32
    /// Altitude in metres; meaning depends on the frame.
    public var z: Float
    public var missionType: UInt8

    public init(seq: UInt16 = 0, frame: UInt8 = MAVFrame.globalRelativeAlt, command: UInt16 = MissionCmd.waypoint,
                current: UInt8 = 0, autocontinue: UInt8 = 1, param1: Float = 0, param2: Float = 0, param3: Float = 0,
                param4: Float = 0, latitude: Double = 0, longitude: Double = 0, altitude: Float = 0,
                missionType: MissionType = .mission) {
        self.seq = seq
        self.frame = frame
        self.command = command
        self.current = current
        self.autocontinue = autocontinue
        self.param1 = param1
        self.param2 = param2
        self.param3 = param3
        self.param4 = param4
        self.x = Self.e7(latitude)
        self.y = Self.e7(longitude)
        self.z = altitude
        self.missionType = missionType.rawValue
    }

    public var latitude: Double {
        get { Double(x) / 1e7 }
        set { x = Self.e7(newValue) }
    }

    public var longitude: Double {
        get { Double(y) / 1e7 }
        set { y = Self.e7(newValue) }
    }

    public var hasLocation: Bool { MissionCmd.hasLocation(command) && (x != 0 || y != 0) }

    /// Degrees → 1e-7 degree units; never traps (non-finite → 0, clamped to Int32).
    public static func e7(_ degrees: Double) -> Int32 {
        clampedInt32(degrees * 1e7)
    }

    private static func clampedInt32(_ v: Double) -> Int32 {
        guard v.isFinite else { return 0 }
        let r = v.rounded()
        if r >= Double(Int32.max) { return Int32.max }
        if r <= Double(Int32.min) { return Int32.min }
        return Int32(r)
    }

    public static func isValidCoordinate(latitude: Double, longitude: Double) -> Bool {
        latitude.isFinite && longitude.isFinite && abs(latitude) <= 90 && abs(longitude) <= 180
    }

    public init(_ m: MAV.MissionItemInt) {
        seq = m.seq
        frame = m.frame
        command = m.command
        current = m.current
        autocontinue = m.autocontinue
        param1 = m.param1
        param2 = m.param2
        param3 = m.param3
        param4 = m.param4
        x = m.x
        y = m.y
        z = m.z
        missionType = m.missionType
    }

    public init(_ m: MAV.MissionItem) {
        seq = m.seq
        frame = m.frame
        command = m.command
        current = m.current
        autocontinue = m.autocontinue
        param1 = m.param1
        param2 = m.param2
        param3 = m.param3
        param4 = m.param4
        if MissionCmd.hasLocation(m.command) {
            x = Self.e7(Double(m.x))
            y = Self.e7(Double(m.y))
        } else {
            x = Self.clampedInt32(Double(m.x))
            y = Self.clampedInt32(Double(m.y))
        }
        z = m.z
        missionType = m.missionType
    }

    public func message(targetSystem: UInt8, targetComponent: UInt8) -> MAV.MissionItemInt {
        MAV.MissionItemInt(param1: param1, param2: param2, param3: param3, param4: param4, x: x, y: y, z: z,
                           seq: seq, command: command, targetSystem: targetSystem, targetComponent: targetComponent,
                           frame: frame, current: current, autocontinue: autocontinue, missionType: missionType)
    }
}

public enum MAVMissionResult {
    public static func text(_ r: UInt8) -> String {
        switch r {
        case 0: return "Accepted"
        case 1: return "Error"
        case 2: return "Unsupported frame"
        case 3: return "Unsupported command"
        case 4: return "No space (too many items)"
        case 5: return "Invalid parameter"
        case 6...12: return "Invalid parameter \(Int(r) - 5)"
        case 13: return "Invalid sequence"
        case 14: return "Denied"
        case 15: return "Cancelled"
        default: return "Result \(r)"
        }
    }
}

/// Pure state machine for mission/fence/rally download and upload, including a read-back when the final ACK of an
/// upload may have been lost. One transfer at a time; the caller supplies the time.
public final class MissionSession {
    public struct Config {
        public var timeout: TimeInterval = 1.5
        /// At 30% loss each way one try succeeds about half the time; 5 retries gave up in about 1 of 10 transfers.
        public var retries: Int = 15
        /// How often an upload starts again after the vehicle dropped it (ArduPilot: 8 s without a new item).
        public var restarts: Int = 3

        public init() {}

        public static var narrowLink: Config {
            var c = Config()
            c.timeout = 3
            return c
        }
    }

    public enum Event: Equatable {
        case progress(type: MissionType, done: Int, total: Int)
        case downloaded(type: MissionType, items: [MissionItem])
        case uploaded(type: MissionType, count: Int)
        case failed(type: MissionType, reason: String)
    }

    private enum State {
        case idle
        case waitCount(MissionType)
        case downloading(MissionType, count: Int, next: Int, items: [MissionItem])
        case uploading(MissionType, items: [MissionItem], lastRequested: Int?)
        case verifyCount(MissionType, items: [MissionItem])
        case verifyItems(MissionType, items: [MissionItem], next: Int)

        var type: MissionType? {
            switch self {
            case .idle: return nil
            case .waitCount(let t), .downloading(let t, _, _, _), .uploading(let t, _, _),
                 .verifyCount(let t, _), .verifyItems(let t, _, _):
                return t
            }
        }
    }

    public let targetSystem: UInt8
    public let targetComponent: UInt8
    public var config: Config

    private var state: State = .idle
    private var lastActivity: TimeInterval = 0
    private var attempts = 0
    private var restartsDone = 0
    /// The vehicle asked for the last item of the running upload attempt. Before that no ACK can mean "all received".
    private var lastItemSent = false
    private var restartedAt: TimeInterval?

    public init(targetSystem: UInt8, targetComponent: UInt8 = 1, config: Config = Config()) {
        self.targetSystem = targetSystem
        self.targetComponent = targetComponent
        self.config = config
    }

    public var isBusy: Bool {
        if case .idle = state { return false }
        return true
    }

    // MARK: messages

    private func listRequest(_ t: MissionType) -> MAVLinkMessage {
        MAV.MissionRequestList(targetSystem: targetSystem, targetComponent: targetComponent, missionType: t.rawValue)
    }

    private func request(_ seq: Int, _ t: MissionType) -> MAVLinkMessage {
        MAV.MissionRequestInt(seq: UInt16(truncatingIfNeeded: seq), targetSystem: targetSystem,
                              targetComponent: targetComponent, missionType: t.rawValue)
    }

    private func countMessage(_ n: Int, _ t: MissionType) -> MAVLinkMessage {
        MAV.MissionCount(count: UInt16(truncatingIfNeeded: n), targetSystem: targetSystem,
                         targetComponent: targetComponent, missionType: t.rawValue)
    }

    private func ackMessage(_ t: MissionType) -> MAVLinkMessage {
        MAV.MissionAck(targetSystem: targetSystem, targetComponent: targetComponent, type: 0, missionType: t.rawValue)
    }

    // MARK: starting

    public func startDownload(_ type: MissionType, now: TimeInterval) -> [MAVLinkMessage] {
        state = .waitCount(type)
        lastActivity = now
        attempts = 0
        return [listRequest(type)]
    }

    public func startUpload(_ type: MissionType, items: [MissionItem], now: TimeInterval) -> [MAVLinkMessage] {
        var list = items
        for i in list.indices {
            list[i].seq = UInt16(truncatingIfNeeded: i)
            list[i].missionType = type.rawValue
            list[i].current = (type == .mission && i == 0) ? 1 : 0
        }
        restartsDone = 0
        restartedAt = nil
        return beginUpload(type, items: list, now: now)
    }

    private func justRestarted(_ now: TimeInterval) -> Bool {
        restartedAt.map { now - $0 < config.timeout } ?? false
    }

    private func restartUpload(_ type: MissionType, items: [MissionItem], now: TimeInterval) -> [MAVLinkMessage] {
        restartsDone += 1
        restartedAt = now
        return beginUpload(type, items: items, now: now)
    }

    private func beginUpload(_ type: MissionType, items: [MissionItem], now: TimeInterval) -> [MAVLinkMessage] {
        state = .uploading(type, items: items, lastRequested: nil)
        lastActivity = now
        attempts = 0
        lastItemSent = items.isEmpty
        return [countMessage(items.count, type)]
    }

    public func clearAll(_ type: MissionType) -> [MAVLinkMessage] {
        [MAV.MissionClearAll(targetSystem: targetSystem, targetComponent: targetComponent, missionType: type.rawValue)]
    }

    public func setCurrent(_ seq: UInt16) -> [MAVLinkMessage] {
        [MAV.MissionSetCurrent(seq: seq, targetSystem: targetSystem, targetComponent: targetComponent)]
    }

    public func cancel() {
        state = .idle
    }

    // MARK: incoming

    private enum Incoming {
        case count(Int)
        case item(MissionItem)
        case request(Int)
        case ack(UInt8)
    }

    private func decode(_ packet: MAVLinkPacket) -> (Incoming, UInt8)? {
        switch packet.messageID {
        case MAV.MissionCount.mavInfo.id:
            guard let m = packet.decode(MAV.MissionCount.self) else { return nil }
            return (.count(Int(m.count)), m.missionType)
        case MAV.MissionItemInt.mavInfo.id:
            guard let m = packet.decode(MAV.MissionItemInt.self) else { return nil }
            return (.item(MissionItem(m)), m.missionType)
        case MAV.MissionItem.mavInfo.id:
            guard let m = packet.decode(MAV.MissionItem.self) else { return nil }
            return (.item(MissionItem(m)), m.missionType)
        case MAV.MissionRequestInt.mavInfo.id:
            guard let m = packet.decode(MAV.MissionRequestInt.self) else { return nil }
            return (.request(Int(m.seq)), m.missionType)
        case MAV.MissionRequest.mavInfo.id:
            guard let m = packet.decode(MAV.MissionRequest.self) else { return nil }
            return (.request(Int(m.seq)), m.missionType)
        case MAV.MissionAck.mavInfo.id:
            guard let m = packet.decode(MAV.MissionAck.self), Self.isForThisStation(m) else { return nil }
            return (.ack(m.type), m.missionType)
        default:
            return nil
        }
    }

    /// An ACK for another ground station says nothing about our transfer. 0 = not addressed.
    public static func isForThisStation(_ ack: MAV.MissionAck) -> Bool {
        (ack.targetSystem == 0 || ack.targetSystem == MAVLinkSender.stationSystemID)
            && (ack.targetComponent == 0 || ack.targetComponent == MAVLinkSender.stationComponentID)
    }

    public func handle(_ packet: MAVLinkPacket, now: TimeInterval) -> (messages: [MAVLinkMessage], events: [Event]) {
        guard let type = state.type, let decoded = decode(packet), decoded.1 == type.rawValue else { return ([], []) }
        let incoming = decoded.0

        switch state {
        case .idle:
            return ([], [])

        case .waitCount:
            guard case .count(let c) = incoming else { return ([], []) }
            lastActivity = now
            attempts = 0
            if c == 0 {
                state = .idle
                return ([ackMessage(type)], [.downloaded(type: type, items: [])])
            }
            state = .downloading(type, count: c, next: 0, items: [])
            return ([request(0, type)], [.progress(type: type, done: 0, total: c)])

        case .downloading(_, let count, let next, var items):
            guard case .item(let item) = incoming, Int(item.seq) == next else { return ([], []) }
            items.append(item)
            lastActivity = now
            attempts = 0
            if items.count >= count {
                state = .idle
                return ([ackMessage(type)], [.downloaded(type: type, items: items)])
            }
            state = .downloading(type, count: count, next: next + 1, items: items)
            return ([request(next + 1, type)], [.progress(type: type, done: items.count, total: count)])

        case .uploading(_, let items, let lastRequested):
            let n = items.count
            switch incoming {
            case .request(let s):
                if s >= n {
                    state = .idle
                    return ([], [.failed(type: type, reason: "Vehicle asked for item \(s) of \(n)")])
                }
                return sendItem(s, type: type, items: items, now: now)
            case .ack(let result):
                switch result {
                case 0:
                    // ArduPilot sends the same ACK for a guided target, also while an upload runs.
                    guard lastItemSent else { return ([], []) }
                    state = .idle
                    return ([], [.uploaded(type: type, count: n)])
                case 13:
                    lastActivity = now
                    return ([], [])
                case 1 where justRestarted(now), 15 where justRestarted(now):
                    return ([], []) // late answer to an item sent before the restart
                case 15 where restartsDone < config.restarts:
                    // OPERATION_CANCELLED: ArduPilot got no new item for 8 s and dropped the upload.
                    return (restartUpload(type, items: items, now: now), [])
                case 1 where lastRequested == n - 1:
                    return (startVerification(type, items: items, now: now), [])
                case 1 where (lastRequested != nil || restartedAt != nil) && restartsDone < config.restarts:
                    // The vehicle no longer receives: it dropped the upload after too long without a new item.
                    return (restartUpload(type, items: items, now: now), [])
                default:
                    state = .idle
                    return ([], [.failed(type: type, reason: MAVMissionResult.text(result))])
                }
            default:
                return ([], [])
            }

        case .verifyCount(_, let items):
            let n = items.count
            switch incoming {
            case .request(let s):
                guard s < n else { return ([], []) }
                return sendItem(s, type: type, items: items, now: now)
            case .ack(let result):
                if result == 0 {
                    state = .idle
                    return ([], [.uploaded(type: type, count: n)])
                }
                if result == 15, restartsDone < config.restarts { // the last item never arrived
                    return (restartUpload(type, items: items, now: now), [])
                }
                if result == 14 { lastActivity = now }
                return ([], [])
            case .count(let c):
                if type == .mission && c == n && n <= 1 {
                    state = .idle
                    return ([ackMessage(type)], [.uploaded(type: type, count: n)])
                }
                if c != n {
                    state = .idle
                    return ([ackMessage(type)], [.failed(type: type, reason:
                        "Not confirmed: vehicle has \(c) items, expected \(n). Upload again.")])
                }
                let first = type == .fence ? 0 : n - 1
                state = .verifyItems(type, items: items, next: first)
                lastActivity = now
                attempts = 0
                return ([request(first, type)], [])
            case .item:
                return ([], [])
            }

        case .verifyItems(_, let items, let next):
            guard case .item(let item) = incoming, Int(item.seq) == next else { return ([], []) }
            let n = items.count
            if !Self.sameItem(item, items[next], type: type) {
                state = .idle
                return ([ackMessage(type)], [.failed(type: type, reason:
                    "Not confirmed: the vehicle's item \(next) differs from the plan. Upload again.")])
            }
            if next + 1 < n {
                state = .verifyItems(type, items: items, next: next + 1)
                lastActivity = now
                attempts = 0
                return ([request(next + 1, type)], [])
            }
            state = .idle
            return ([ackMessage(type)], [.uploaded(type: type, count: n)])
        }
    }

    private func sendItem(_ s: Int, type: MissionType, items: [MissionItem], now: TimeInterval)
        -> (messages: [MAVLinkMessage], events: [Event]) {
        state = .uploading(type, items: items, lastRequested: s)
        if s == items.count - 1 { lastItemSent = true }
        lastActivity = now
        attempts = 0
        return ([items[s].message(targetSystem: targetSystem, targetComponent: targetComponent)],
                [.progress(type: type, done: s + 1, total: items.count)])
    }

    private func startVerification(_ type: MissionType, items: [MissionItem], now: TimeInterval) -> [MAVLinkMessage] {
        state = .verifyCount(type, items: items)
        lastActivity = now
        attempts = 0
        return [listRequest(type)]
    }

    // MARK: timers

    public func tick(now: TimeInterval) -> (messages: [MAVLinkMessage], events: [Event]) {
        guard let type = state.type, now - lastActivity >= config.timeout else { return ([], []) }
        lastActivity = now
        attempts += 1

        let resend: MAVLinkMessage
        switch state {
        case .idle:
            return ([], [])
        case .waitCount:
            resend = listRequest(type)
        case .downloading(_, _, let next, _):
            resend = request(next, type)
        case .uploading(_, let items, let lastRequested):
            if attempts > config.retries, let s = lastRequested, s == items.count - 1 {
                return (startVerification(type, items: items, now: now), [])
            }
            if let s = lastRequested {
                resend = items[s].message(targetSystem: targetSystem, targetComponent: targetComponent)
            } else {
                resend = countMessage(items.count, type)
            }
        case .verifyCount:
            resend = listRequest(type)
        case .verifyItems(_, _, let next):
            resend = request(next, type)
        }

        if attempts > config.retries {
            state = .idle
            return ([], [.failed(type: type, reason: "No answer from vehicle")])
        }
        return ([resend], [])
    }

    /// Whether the vehicle's item `a` matches the planned item `b`, as far as ArduPilot stores it.
    static func sameItem(_ a: MissionItem, _ b: MissionItem, type: MissionType = .mission) -> Bool {
        guard a.command == b.command else { return false }
        if type == .mission && !MissionCmd.hasLocation(b.command) { return true }
        guard abs(Int64(a.x) - Int64(b.x)) <= 1, abs(Int64(a.y) - Int64(b.y)) <= 1 else { return false }
        switch type {
        case .fence:
            if b.command == MissionCmd.fenceCircleInclusion || b.command == MissionCmd.fenceCircleExclusion {
                return abs(a.param1 - b.param1) <= 1
            }
            if b.command == MissionCmd.fencePolygonInclusion || b.command == MissionCmd.fencePolygonExclusion {
                return a.param1 == b.param1
            }
            return true
        case .mission:
            return abs(a.z - b.z) <= 0.05
        case .rally:
            return abs(a.z - b.z) <= 1
        }
    }
}

/// QGC WPL 110 plain-text waypoint files.
public enum WaypointFile {
    public static let header: String = "QGC WPL 110"

    public static func format(_ items: [MissionItem]) -> String {
        var out = header + "\n"
        for (i, it) in items.enumerated() {
            let fields: [String] = [
                String(i),
                i == 0 ? "1" : "0",
                String(it.frame),
                String(it.command),
                String(format: "%.8f", Double(it.param1)),
                String(format: "%.8f", Double(it.param2)),
                String(format: "%.8f", Double(it.param3)),
                String(format: "%.8f", Double(it.param4)),
                String(format: "%.8f", it.latitude),
                String(format: "%.8f", it.longitude),
                String(format: "%.6f", Double(it.z)),
                String(it.autocontinue),
            ]
            out += fields.joined(separator: "\t") + "\n"
        }
        return out
    }

    public enum ParseError: Error, Equatable {
        case notWaypointFile
        case badLine(Int)
        case tooManyItems(Int)
    }

    public static let maxItems: Int = 10_000

    private static func trimmed(_ s: Substring) -> Substring {
        var s = s
        while let f = s.first, f == " " || f == "\t" { s.removeFirst() }
        while let l = s.last, l == " " || l == "\t" { s.removeLast() }
        return s
    }

    /// Strict unsigned decimal integer (digits only).
    private static func unsigned<T: FixedWidthInteger>(_ s: Substring, _: T.Type) -> T? {
        guard !s.isEmpty, s.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return nil }
        return T(s)
    }

    public static func parse(_ text: String) throws -> [MissionItem] {
        let lines = text.split(whereSeparator: { $0.isNewline }).map(trimmed).filter { !$0.isEmpty }
        guard let first = lines.first, first.hasPrefix("QGC WPL") else { throw ParseError.notWaypointFile }
        var items: [MissionItem] = []
        for li in 1..<lines.count {
            let lineNo = li + 1
            let cols = lines[li].split(whereSeparator: { $0 == "\t" || $0 == " " || $0 == "," })
            guard cols.count >= 12,
                  let frame = unsigned(cols[2], UInt8.self),
                  let command = unsigned(cols[3], UInt16.self),
                  let p1 = Float(String(cols[4])), let p2 = Float(String(cols[5])),
                  let p3 = Float(String(cols[6])), let p4 = Float(String(cols[7])),
                  let lat = Double(String(cols[8])), let lon = Double(String(cols[9])),
                  let alt = Float(String(cols[10])),
                  let autocontinue = unsigned(cols[11], UInt8.self)
            else { throw ParseError.badLine(lineNo) }
            guard p1.isFinite, p2.isFinite, p3.isFinite, p4.isFinite, lat.isFinite, lon.isFinite, alt.isFinite
            else { throw ParseError.badLine(lineNo) }
            if MissionCmd.hasLocation(command), !MissionItem.isValidCoordinate(latitude: lat, longitude: lon) {
                throw ParseError.badLine(lineNo)
            }
            if items.count >= maxItems { throw ParseError.tooManyItems(lines.count - 1) }
            items.append(MissionItem(seq: UInt16(truncatingIfNeeded: items.count), frame: frame, command: command,
                                     current: 0, autocontinue: autocontinue, param1: p1, param2: p2, param3: p3,
                                     param4: p4, latitude: lat, longitude: lon, altitude: alt, missionType: .mission))
        }
        return items
    }
}

public struct GeoPoint: Equatable, Hashable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// Spherical-earth helpers (WGS-84 equatorial radius). Angles in degrees.
public enum Geo {
    public static let earthRadius: Double = 6_378_137.0

    private static func rad(_ d: Double) -> Double { d * .pi / 180 }
    private static func deg(_ r: Double) -> Double { r * 180 / .pi }

    /// Haversine great-circle distance in metres.
    public static func distance(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let p1 = rad(a.latitude), p2 = rad(b.latitude)
        let dp = p2 - p1, dl = rad(b.longitude - a.longitude)
        let s1 = sin(dp / 2), s2 = sin(dl / 2)
        let h = s1 * s1 + cos(p1) * cos(p2) * s2 * s2
        return 2 * earthRadius * asin(min(1, h.squareRoot()))
    }

    /// Initial great-circle bearing a → b, degrees in [0, 360).
    public static func bearing(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let p1 = rad(a.latitude), p2 = rad(b.latitude), dl = rad(b.longitude - a.longitude)
        let y = sin(dl) * cos(p2)
        let x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
        var d = deg(atan2(y, x)).truncatingRemainder(dividingBy: 360)
        if d < 0 { d += 360 }
        if d >= 360 { d -= 360 }
        return d
    }

    /// Equirectangular tangent plane around `origin`: x east, y north, metres.
    public static func toLocal(_ p: GeoPoint, origin: GeoPoint) -> (x: Double, y: Double) {
        let x = rad(p.longitude - origin.longitude) * earthRadius * cos(rad(origin.latitude))
        let y = rad(p.latitude - origin.latitude) * earthRadius
        return (x, y)
    }

    public static func fromLocal(x: Double, y: Double, origin: GeoPoint) -> GeoPoint {
        let lat = origin.latitude + deg(y / earthRadius)
        let lon = origin.longitude + deg(x / (earthRadius * cos(rad(origin.latitude))))
        return GeoPoint(latitude: lat, longitude: lon)
    }

    /// Polygon area in m² (shoelace in the local plane of the first point).
    public static func area(_ polygon: [GeoPoint]) -> Double {
        guard polygon.count >= 3 else { return 0 }
        let o = polygon[0]
        let pts = polygon.map { toLocal($0, origin: o) }
        var sum = 0.0
        for i in pts.indices {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }
}

/// Lawn-mower survey pattern over a polygon.
public enum SurveyGrid {
    public struct Options: Equatable {
        /// Metres between lines.
        public var spacing: Double = 20
        /// Degrees; 0 = lines run north–south.
        public var angle: Double = 0
        /// Metres added past each end of a line.
        public var overshoot: Double = 0
        /// Used by the caller, not by `generate`.
        public var altitude: Float = 50

        public init() {}
    }

    /// Turn points, two per line segment, in flight order.
    public static func generate(polygon: [GeoPoint], options o: Options) -> [GeoPoint] {
        guard polygon.count >= 3, o.spacing > 0.5 else { return [] }
        let n = Double(polygon.count)
        let origin = GeoPoint(latitude: polygon.reduce(0) { $0 + $1.latitude } / n,
                              longitude: polygon.reduce(0) { $0 + $1.longitude } / n)
        let a = o.angle * .pi / 180
        let ca = cos(a), sa = sin(a)
        let pts: [(x: Double, y: Double)] = polygon.map {
            let p = Geo.toLocal($0, origin: origin)
            return (p.x * ca - p.y * sa, p.x * sa + p.y * ca)
        }
        var minX = Double.infinity, maxX = -Double.infinity
        for p in pts {
            guard p.x.isFinite, p.y.isFinite else { return [] }
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
        }
        guard minX.isFinite, maxX.isFinite else { return [] }

        var out: [GeoPoint] = []
        func emit(_ x: Double, _ y: Double) {
            let lx = x * ca + y * sa
            let ly = -x * sa + y * ca
            out.append(Geo.fromLocal(x: lx, y: ly, origin: origin))
        }

        var lineIndex = 0
        while true {
            let x = minX + o.spacing / 2 + Double(lineIndex) * o.spacing
            guard x < maxX else { break }
            var ys: [Double] = []
            for i in pts.indices {
                let p = pts[i], q = pts[(i + 1) % pts.count]
                if (p.x <= x && q.x > x) || (q.x <= x && p.x > x) {
                    ys.append(p.y + (x - p.x) * (q.y - p.y) / (q.x - p.x))
                }
            }
            ys.sort()
            var segments: [(Double, Double)] = []
            var k = 0
            while k + 1 < ys.count {
                segments.append((ys[k] - o.overshoot, ys[k + 1] + o.overshoot))
                k += 2
            }
            if lineIndex % 2 == 0 {
                for s in segments { emit(x, s.0); emit(x, s.1) }
            } else {
                for s in segments.reversed() { emit(x, s.1); emit(x, s.0) }
            }
            lineIndex += 1
        }
        return out
    }
}
