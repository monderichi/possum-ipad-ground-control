// Clean-room reimplementation from docs/cleanroom/App-MissionStore.md and public sources (MAVLink common.xml MAV_CMD / MAV_FRAME, mavlink.io "Mission Protocol" and "File Formats", ArduPilot docs "Fence", Apple Foundation and Combine docs); see docs/CLEANROOM_LOG.md

import Foundation
import Combine
import MAVLinkKit

// MARK: - Command catalogue

struct MissionCommandInfo: Decodable, Identifiable, Hashable {
    let id: UInt16
    let name: String
    /// Labels for P1, P2, P3, P4, X (lat), Y (lon), Z (alt); an empty string means unused.
    let p: [String]

    var title: String {
        name.replacingOccurrences(of: "_", with: " ").capitalized
    }

    var usesLocation: Bool {
        p.count == 7 && (!p[4].isEmpty || !p[5].isEmpty)
    }

    var usesAltitude: Bool {
        p.count == 7 && !p[6].isEmpty
    }
}

enum MissionCommandCatalog {
    private static let table: [String: [MissionCommandInfo]] = loadTable()

    private static func loadTable() -> [String: [MissionCommandInfo]] {
        var bundles: [Bundle] = [Bundle.main]
        bundles.append(contentsOf: Bundle.allBundles)
        for bundle in bundles {
            guard let url = bundle.url(forResource: "MissionCommands", withExtension: "json"),
                  let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode([String: [MissionCommandInfo]].self, from: data) else { continue }
            return decoded
        }
        return [:]
    }

    static func commands(vehicleType: UInt8) -> [MissionCommandInfo] {
        var key = "copter"
        if let t = MAVType(rawValue: vehicleType) {
            switch t.firmware {
            case .plane: key = "plane"
            case .rover: key = "rover"
            default: key = "copter"
            }
        }
        return table[key] ?? []
    }

    static func info(_ command: UInt16, vehicleType: UInt8) -> MissionCommandInfo? {
        commands(vehicleType: vehicleType).first { $0.id == command }
    }

    static func name(_ command: UInt16, vehicleType: UInt8) -> String {
        switch command {
        case 5001: return "Fence vertex (inclusion)"
        case 5002: return "Fence vertex (exclusion)"
        case 5003: return "Fence circle (inclusion)"
        case 5004: return "Fence circle (exclusion)"
        case 5100: return "Rally point"
        default:
            if let i = info(command, vehicleType: vehicleType) { return i.title }
            return "Command \(command)"
        }
    }
}

// MARK: - Mission store

final class MissionStore: ObservableObject {
    @Published var mission: [MissionItem] = [] {
        didSet { version += 1 }
    }
    @Published var fence: [MissionItem] = [] {
        didSet { version += 1 }
    }
    @Published var rally: [MissionItem] = [] {
        didSet { version += 1 }
    }
    @Published var surveyPolygon: [GeoPoint] = [] {
        didSet { version += 1 }
    }
    @Published private(set) var version: Int = 0
    @Published private(set) var busy: MissionType? = nil
    @Published private(set) var progress: (done: Int, total: Int)? = nil
    @Published var banner: String? = nil
    @Published var defaultAltitude: Float = MissionStore.storedDefaultAltitude() {
        didSet { UserDefaults.standard.set(defaultAltitude, forKey: "plan.defaultAlt") }
    }
    @Published var defaultFrame: UInt8 = MAVFrame.globalRelativeAlt

    var send: ((MAVLinkMessage) -> Void)?
    var homeProvider: (() -> GeoPoint?)?
    var vehicleType: UInt8 = 2
    var blockedReason: () -> String? = { nil }
    /// Called when a target or transfer is reported as unanswered: it must not reach the vehicle after that.
    var onNoAnswer: (() -> Void)?

    private var session: MissionSession?
    private var guided: (date: Date, text: String)?
    /// `busy` is an upload.
    private var writing = false
    /// The list of the running upload, as it is on the iPad.
    private var sentItems: [MissionItem] = []
    /// Lists as last read from or written to this vehicle, and the mission as last loaded or saved.
    private var onVehicle: [MissionType: [MissionItem]] = [:]
    private var inFile: [MissionItem]?

    /// The list on the iPad is what the vehicle holds, as far as this app knows.
    func matchesVehicle(_ type: MissionType) -> Bool {
        onVehicle[type].map { MissionStore.same($0, items(type)) } ?? false
    }

    /// Like ==, but an unset parameter (NaN, common for yaw) equals itself.
    private static func same(_ a: [MissionItem], _ b: [MissionItem]) -> Bool {
        func key(_ i: MissionItem) -> [UInt32] {
            [UInt32(i.frame), UInt32(i.command), UInt32(i.autocontinue), UInt32(bitPattern: i.x), UInt32(bitPattern: i.y)]
                + [i.param1, i.param2, i.param3, i.param4, i.z].map { $0.isNaN ? UInt32.max : ($0 == 0 ? 0 : $0.bitPattern) }
        }
        return a.count == b.count && zip(a, b).allSatisfy { key($0) == key($1) }
    }

    /// Edits that a Read or a loaded file would throw away.
    func hasUnsavedEdits(_ type: MissionType) -> Bool {
        let list = items(type)
        guard list.count > (type == .mission ? 1 : 0), !matchesVehicle(type) else { return false }
        return type != .mission || !MissionStore.same(list, inFile ?? [])
    }

    var isAttached: Bool { session != nil }

    var directory: URL { DocumentsStore.shared.missions }

    static let altitudeRange: ClosedRange<Float> = -1000...10000

    private static func storedDefaultAltitude() -> Float {
        if let n = UserDefaults.standard.object(forKey: "plan.defaultAlt") as? NSNumber {
            let f = n.floatValue
            if f.isFinite { return f }
        }
        return 50
    }

    private static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private static func validAltitude(_ z: Float) -> Bool {
        z.isFinite && altitudeRange.contains(z)
    }

    private static var rangeText: String {
        "\(Int(altitudeRange.lowerBound))\u{2026}\(Int(altitudeRange.upperBound))"
    }

    /// Total distance along the located mission items after home, in metres.
    var missionDistance: Double {
        var pts: [GeoPoint] = []
        for (i, it) in mission.enumerated() where i > 0 && it.hasLocation {
            pts.append(GeoPoint(latitude: it.latitude, longitude: it.longitude))
        }
        guard pts.count >= 2 else { return 0 }
        var total = 0.0
        for i in 1..<pts.count {
            total += Geo.distance(pts[i - 1], pts[i])
        }
        return total
    }

    // MARK: session lifecycle

    func attach(systemID: UInt8, componentID: UInt8, vehicleType: UInt8, narrowLink: Bool) {
        let config: MissionSession.Config = narrowLink ? MissionSession.Config.narrowLink : MissionSession.Config()
        session = MissionSession(targetSystem: systemID, targetComponent: componentID, config: config)
        self.vehicleType = vehicleType
        noteInterruption()
        onVehicle = [:]
        guided = nil
        busy = nil
        progress = nil
    }

    /// ArduPilot shortens or replaces the stored list as soon as an upload begins.
    private static func partialWarning(_ type: MissionType) -> String {
        type == .mission
            ? "The vehicle may hold a mix of the old and the new mission: do not start Auto before a complete write."
            : "The vehicle may hold only a part of it: write it again before you rely on it."
    }

    private func noteInterruption() {
        guard let type = busy else { return }
        let what = type.label.lowercased()
        banner = writing ? "Writing the \(what) was interrupted. " + MissionStore.partialWarning(type)
            : "Reading the \(what) was interrupted."
        writing = false
    }

    func detach() {
        noteInterruption()
        session?.cancel()
        session = nil
        onVehicle = [:]
        guided = nil
        busy = nil
        progress = nil
    }

    private func transmit(_ messages: [MAVLinkMessage]) {
        guard let sender = send else { return }
        for m in messages { sender(m) }
    }

    func read(_ type: MissionType) {
        guard let s = session, !s.isBusy else { return }
        guided = nil
        let msgs = s.startDownload(type, now: MissionStore.uptime)
        transmit(msgs)
        busy = type
        writing = false
        progress = nil
        banner = "Reading \(type.label.lowercased()) from vehicle\u{2026}"
    }

    func write(_ type: MissionType) {
        if let reason = blockedReason() {
            banner = reason
            return
        }
        guard let s = session, !s.isBusy else { return }
        if type == .fence, let problem = MissionStore.fenceProblem(fence) {
            banner = problem
            return
        }
        guided = nil
        let list: [MissionItem]
        switch type {
        case .mission:
            ensureHome()
            list = mission
        case .fence:
            list = MissionStore.numberFenceGroups(fence)
        case .rally:
            list = rally
        }
        let msgs = s.startUpload(type, items: list, now: MissionStore.uptime)
        transmit(msgs)
        busy = type
        writing = true
        sentItems = items(type)
        onVehicle[type] = nil // the vehicle drops the old list as soon as an upload begins
        banner = "Writing \(list.count) \(type.label.lowercased()) items\u{2026}"
    }

    /// False when nothing was sent; the banner says why.
    @discardableResult
    func guidedGoTo(_ p: GeoPoint, altitude: Float) -> Bool {
        if let reason = blockedReason() {
            banner = reason
            return false
        }
        guard let s = session else { return false }
        // ArduPilot answers both with the same MISSION_ACK, and the target would disturb the transfer.
        guard !s.isBusy else {
            banner = MissionStore.busyText
            return false
        }
        let item = MissionItem(seq: 0, frame: MAVFrame.globalRelativeAlt, command: MissionCmd.waypoint, current: 2,
                               latitude: p.latitude, longitude: p.longitude, altitude: altitude, missionType: .mission)
        let msg = item.message(targetSystem: s.targetSystem, targetComponent: s.targetComponent)
        let text = String(format: "%.6f, %.6f at %.0f m", p.latitude, p.longitude, Double(altitude))
        guided = (date: Date(), text: text)
        transmit([msg])
        banner = "Fly here: sent \(text)\u{2026}"
        return true
    }

    static let busyText = "Not sent: a mission transfer is running. Try again when it is finished."

    func setCurrent(_ seq: Int) {
        if let reason = blockedReason() {
            banner = reason
            return
        }
        guard let s = session else { return }
        let msgs = s.setCurrent(UInt16(clamping: seq))
        transmit(msgs)
        banner = "Jumping to waypoint \(seq)"
    }

    func handle(_ packet: MAVLinkPacket) {
        guard let s = session else { return }
        if !s.isBusy, let g = guided, Date().timeIntervalSince(g.date) < 5,
           packet.messageID == MAV.MissionAck.mavInfo.id,
           let ack = packet.decode(MAV.MissionAck.self), ack.missionType == 0, MissionSession.isForThisStation(ack) {
            guided = nil
            if ack.type == 0 {
                banner = "Flying to \(g.text)"
            } else {
                banner = "Fly here rejected: \(MAVMissionResult.text(ack.type)) (is the vehicle in Guided?)"
            }
            return
        }
        let result = s.handle(packet, now: MissionStore.uptime)
        transmit(result.messages)
        apply(result.events)
    }

    func tick() {
        guard let s = session else { return }
        if let g = guided, Date().timeIntervalSince(g.date) > 5 {
            guided = nil
            banner = "Fly here: no answer from the vehicle (target \(g.text))"
            onNoAnswer?()
        }
        let result = s.tick(now: MissionStore.uptime)
        transmit(result.messages)
        apply(result.events)
    }

    private func apply(_ events: [MissionSession.Event]) {
        for event in events {
            switch event {
            case .progress(_, let done, let total):
                progress = (done: done, total: total)
            case .downloaded(let type, let items):
                switch type {
                case .mission: mission = items
                case .fence: fence = items
                case .rally: rally = items
                }
                onVehicle[type] = items
                busy = nil
                progress = nil
                let n = (type == .mission) ? max(0, items.count - 1) : items.count
                banner = "Read \(n) \(type.label.lowercased()) items"
            case .uploaded(let type, let count):
                onVehicle[type] = sentItems
                busy = nil
                writing = false
                progress = nil
                let n = (type == .mission) ? max(0, count - 1) : count
                banner = "Wrote \(n) \(type.label.lowercased()) items. Vehicle accepted."
            case .failed(let type, let reason):
                busy = nil
                progress = nil
                banner = "\(type.label) transfer failed: \(reason)"
                if writing { banner = (banner ?? "") + (reason.hasSuffix(".") ? " " : ". ") + MissionStore.partialWarning(type) }
                writing = false
                onNoAnswer?()
            }
        }
    }

    // MARK: list access

    func items(_ type: MissionType) -> [MissionItem] {
        switch type {
        case .mission: return mission
        case .fence: return fence
        case .rally: return rally
        }
    }

    func setItems(_ type: MissionType, _ items: [MissionItem]) {
        if items.count > WaypointFile.maxItems {
            banner = "Too many items (\(items.count)); the limit is \(WaypointFile.maxItems)."
            return
        }
        var list = items
        for i in list.indices {
            list[i].seq = UInt16(clamping: i)
            list[i].missionType = type.rawValue
        }
        switch type {
        case .mission: mission = list
        case .fence: fence = list
        case .rally: rally = list
        }
    }

    // MARK: editing

    func ensureHome(fallback: GeoPoint? = nil) {
        let pos: GeoPoint? = homeProvider?() ?? fallback
        if let first = mission.first, first.command == MissionCmd.waypoint, first.frame == MAVFrame.global {
            if first.x == 0 && first.y == 0, let p = pos {
                mission[0].latitude = p.latitude
                mission[0].longitude = p.longitude
            }
            return
        }
        let home = MissionItem(seq: 0, frame: MAVFrame.global, command: MissionCmd.waypoint,
                               latitude: pos?.latitude ?? 0, longitude: pos?.longitude ?? 0,
                               altitude: 0, missionType: .mission)
        var list = mission
        list.insert(home, at: 0)
        setItems(.mission, list)
    }

    func add(_ type: MissionType, at p: GeoPoint) {
        guard type == .fence || MissionStore.validAltitude(defaultAltitude) else {
            banner = "Default altitude \(defaultAltitude) m is out of range (\(MissionStore.rangeText) m): not added"
            return
        }
        switch type {
        case .mission:
            ensureHome(fallback: p)
            var list = mission
            let item = MissionItem(seq: UInt16(clamping: list.count), frame: defaultFrame, command: MissionCmd.waypoint,
                                   latitude: p.latitude, longitude: p.longitude, altitude: defaultAltitude,
                                   missionType: .mission)
            list.append(item)
            setItems(.mission, list)
        case .fence:
            var list = fence
            let item = MissionItem(seq: UInt16(clamping: list.count), frame: MAVFrame.global,
                                   command: MissionCmd.fencePolygonInclusion,
                                   latitude: p.latitude, longitude: p.longitude, altitude: 0, missionType: .fence)
            list.append(item)
            setItems(.fence, list)
        case .rally:
            var list = rally
            let item = MissionItem(seq: UInt16(clamping: list.count), frame: defaultFrame, command: MissionCmd.rallyPoint,
                                   latitude: p.latitude, longitude: p.longitude, altitude: defaultAltitude,
                                   missionType: .rally)
            list.append(item)
            setItems(.rally, list)
        }
    }

    func move(_ type: MissionType, index: Int, to p: GeoPoint) {
        var list = items(type)
        guard index >= 0, index < list.count else { return }
        list[index].latitude = p.latitude
        list[index].longitude = p.longitude
        setItems(type, list)
    }

    func update(_ type: MissionType, index: Int, _ item: MissionItem) {
        var list = items(type)
        guard index >= 0, index < list.count else { return }
        guard MissionStore.validAltitude(item.z) else {
            banner = "Altitude \(item.z) m is out of range (\(MissionStore.rangeText) m): not changed"
            return
        }
        list[index] = item
        setItems(type, list)
    }

    func delete(_ type: MissionType, at offsets: IndexSet) {
        var list = items(type)
        let ordered: [Int] = offsets.sorted(by: >)
        for i in ordered {
            if i < 0 || i >= list.count { continue }
            if type == .mission && i == 0 { continue }
            list.remove(at: i)
        }
        setItems(type, list)
    }

    /// `to` is the insertion index in the list as it was before the move (SwiftUI `onMove` semantics).
    func moveItems(_ type: MissionType, from: IndexSet, to: Int) {
        let list = items(type)
        let moving: [Int] = from.filter { $0 >= 0 && $0 < list.count }.sorted()
        guard !moving.isEmpty else { return }
        if type == .mission && (moving.contains(0) || to <= 0) { return }
        let target = min(max(to, 0), list.count)
        let moved: [MissionItem] = moving.map { list[$0] }
        let before = moving.filter { $0 < target }.count
        var rest = list
        for i in moving.reversed() { rest.remove(at: i) }
        rest.insert(contentsOf: moved, at: target - before)
        setItems(type, rest)
    }

    func insert(_ type: MissionType, _ item: MissionItem, at index: Int) {
        guard MissionStore.validAltitude(item.z) else {
            banner = "Altitude \(item.z) m is out of range (\(MissionStore.rangeText) m): not added"
            return
        }
        var list = items(type)
        let lower = (type == .mission) ? min(1, list.count) : 0
        let idx = min(max(index, lower), list.count)
        list.insert(item, at: idx)
        setItems(type, list)
    }

    func clear(_ type: MissionType) {
        switch type {
        case .mission: setItems(.mission, Array(mission.prefix(1)))
        case .fence: setItems(.fence, [])
        case .rally: setItems(.rally, [])
        }
    }

    func addSurvey(options: SurveyGrid.Options, cameraTriggerDistance: Float) -> Int {
        guard MissionStore.validAltitude(options.altitude) else {
            banner = "Altitude \(options.altitude) m is out of range (\(MissionStore.rangeText) m): survey not added"
            return 0
        }
        let points = SurveyGrid.generate(polygon: surveyPolygon, options: options)
        guard !points.isEmpty else { return 0 }
        if mission.count + points.count + 2 > WaypointFile.maxItems {
            banner = "Survey too large (\(points.count) points): increase the line spacing or shrink the area."
            return 0
        }
        ensureHome(fallback: points[0])
        var list = mission
        let trigger = cameraTriggerDistance > 0
        if trigger {
            list.append(MissionItem(seq: UInt16(clamping: list.count), command: MissionCmd.doSetCamTriggDist,
                                    param1: cameraTriggerDistance, missionType: .mission))
        }
        for pt in points {
            list.append(MissionItem(seq: UInt16(clamping: list.count), frame: defaultFrame, command: MissionCmd.waypoint,
                                    latitude: pt.latitude, longitude: pt.longitude, altitude: options.altitude,
                                    missionType: .mission))
        }
        if trigger {
            list.append(MissionItem(seq: UInt16(clamping: list.count), command: MissionCmd.doSetCamTriggDist,
                                    param1: 0, missionType: .mission))
        }
        setItems(.mission, list)
        return points.count
    }

    func addCircle(center: GeoPoint, radius: Double, points: Int, altitude: Float, clockwise: Bool, turns: Int,
                   asLoiterTurns: Bool) -> Int {
        guard radius.isFinite, radius > 0, turns >= 1 else { return 0 }
        guard MissionStore.validAltitude(altitude) else {
            banner = "Altitude \(altitude) m is out of range: circle not added"
            return 0
        }
        ensureHome(fallback: center)
        var list = mission
        if asLoiterTurns {
            let signedRadius = clockwise ? radius : -radius
            list.append(MissionItem(seq: UInt16(clamping: list.count), frame: defaultFrame, command: MissionCmd.loiterTurns,
                                    param1: Float(turns), param3: Float(signedRadius),
                                    latitude: center.latitude, longitude: center.longitude, altitude: altitude,
                                    missionType: .mission))
            setItems(.mission, list)
            return 1
        }
        let n = max(3, points)
        let product = n.multipliedReportingOverflow(by: turns)
        if product.overflow || list.count + product.partialValue > WaypointFile.maxItems {
            banner = "Too many items; the limit is \(WaypointFile.maxItems)."
            return 0
        }
        let total = product.partialValue
        for k in 0..<total {
            let angle = Double(k) / Double(n) * 2 * Double.pi
            let bearing = clockwise ? angle : -angle
            let pos = Geo.fromLocal(x: radius * sin(bearing), y: radius * cos(bearing), origin: center)
            list.append(MissionItem(seq: UInt16(clamping: list.count), frame: defaultFrame, command: MissionCmd.waypoint,
                                    latitude: pos.latitude, longitude: pos.longitude, altitude: altitude,
                                    missionType: .mission))
        }
        setItems(.mission, list)
        return total
    }

    /// Splits the polygon vertices of a fence into polygons. Neighbouring polygons of one kind can only be told apart by the
    /// vertex count that a fence from a vehicle carries in param1 (0 = drawn on the iPad). `ambiguous`: several polygons
    /// whose vertices were added, deleted or re-ordered, so their borders are not known any more.
    static func fencePolygons(_ items: [MissionItem]) -> (groups: [Range<Int>], ambiguous: Bool) {
        var groups: [Range<Int>] = []
        var ambiguous = false
        var start = 0
        while start < items.count {
            let command = items[start].command
            guard command == MissionCmd.fencePolygonInclusion || command == MissionCmd.fencePolygonExclusion else {
                start += 1
                continue
            }
            let end = items[start...].firstIndex { $0.command != command } ?? items.count
            let counts = items[start..<end].map { Int(exactly: $0.param1) ?? 0 }
            var parts: [Range<Int>] = []
            var k = 0
            while k < counts.count, counts[k] > 0, counts.count - k >= counts[k],
                  counts[k..<(k + counts[k])].allSatisfy({ $0 == counts[k] }) {
                parts.append((start + k)..<(start + k + counts[k]))
                k += counts[k]
            }
            if k == counts.count {
                groups += parts
            } else {
                groups.append(start..<end)
                // One polygon that was edited, or drawn here: every known count is the same and not used up twice.
                let known = counts.filter { $0 > 0 }
                if Set(known).count > 1 || known.count > (known.first ?? 0) { ambiguous = true }
            }
            start = end
        }
        return (groups, ambiguous)
    }

    /// Why this fence must not be written, or nil.
    static func fenceProblem(_ items: [MissionItem]) -> String? {
        let polygons = fencePolygons(items)
        if polygons.ambiguous {
            return "Fence not written: it has several polygons next to each other and one was changed, so their borders are unclear. "
                + "Clear the fence and draw it again, or read it from the vehicle."
        }
        if let small = polygons.groups.first(where: { $0.count < 3 }) {
            return "Fence not written: a fence polygon needs at least 3 corners, this one has \(small.count)."
        }
        return nil
    }

    /// ArduPilot fence format: every polygon vertex carries the vertex count of its polygon in param1.
    static func numberFenceGroups(_ items: [MissionItem]) -> [MissionItem] {
        var out = items
        for group in fencePolygons(items).groups {
            for k in group { out[k].param1 = Float(group.count) }
        }
        return out
    }

    // MARK: files

    @discardableResult
    func save(name: String? = nil) throws -> URL {
        ensureHome()
        var fileName: String
        if let n = name, !n.isEmpty {
            fileName = n
        } else {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone.current
            f.dateFormat = "yyyy-MM-dd HH-mm-ss"
            fileName = "mission " + f.string(from: Date())
        }
        fileName = fileName.replacingOccurrences(of: "/", with: "-")
        let url = directory.appendingPathComponent(fileName + ".waypoints")
        let text = WaypointFile.format(mission)
        try text.write(to: url, atomically: true, encoding: .utf8)
        inFile = mission
        return url
    }

    func load(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let text: String = String(data: data, encoding: .utf8) ?? (String(data: data, encoding: .isoLatin1) ?? "")
        let parsed = try WaypointFile.parse(text)
        for (i, it) in parsed.enumerated() where i > 0 {
            if !MissionStore.validAltitude(it.z) {
                banner = "Altitude \(it.z) m is out of range (\(MissionStore.rangeText) m) in \(url.lastPathComponent): not loaded"
                return
            }
        }
        setItems(.mission, parsed)
        inFile = mission
        banner = "Loaded \(max(0, parsed.count - 1)) waypoints from \(url.lastPathComponent)"
    }

    func savedFiles() -> [URL] {
        let urls: [URL] = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let allowed: Set<String> = ["waypoints", "txt", "mission"]
        let filtered = urls.filter { allowed.contains($0.pathExtension.lowercased()) }
        return filtered.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}
