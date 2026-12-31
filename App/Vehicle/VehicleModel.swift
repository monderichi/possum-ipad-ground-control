// Clean-room reimplementation from docs/cleanroom/App-VehicleModel.md and public sources (MAVLink common.xml / ardupilotmega.xml message definitions, mavlink.io, ArduPilot wiki, Apple Foundation and Combine docs); see docs/CLEANROOM_LOG.md

import Foundation
import Combine
import MAVLinkKit

struct StatusMessage: Identifiable {
    let id = UUID()
    let date: Date
    let severity: MAVSeverity
    let text: String
}

/// The single-vehicle telemetry model. `LinkManager` feeds it every decoded packet and ticks it about once a second.
final class VehicleModel: ObservableObject {
    /// High-rate fields (BUG-037): views that show them observe this object instead of the whole model.
    let fast = FastTelemetry()

    // MARK: identity / heartbeat

    @Published private(set) var systemID: UInt8? = nil
    @Published private(set) var componentID: UInt8 = 1
    @Published private(set) var vehicleType: UInt8 = 0
    @Published private(set) var autopilot: UInt8 = 0
    @Published private(set) var armed: Bool = false
    @Published private(set) var customMode: UInt32 = 0
    @Published private(set) var systemStatus: UInt8 = 0
    private(set) var lastHeartbeat: Date? = nil
    @Published private(set) var heartbeatAlive: Bool = false

    // MARK: forwarders to `fast`

    var roll: Double { fast.roll }
    var pitch: Double { fast.pitch }
    var yaw: Double { fast.yaw }
    var airspeed: Double { fast.airspeed }
    var groundspeed: Double { fast.groundspeed }
    var heading: Double { fast.heading }
    var throttle: Int { fast.throttle }
    var altitudeMSL: Double { fast.altitudeMSL }
    var climbRate: Double { fast.climbRate }
    var latitude: Double? { fast.latitude }
    var longitude: Double? { fast.longitude }
    var relativeAltitude: Double { fast.relativeAltitude }
    var vibration: [Double] { fast.vibration }
    var clipping: [UInt32] { fast.clipping }
    var trail: [GeoPoint] { fast.trail }
    var rcChannels: [UInt16] { fast.rcChannels }
    var rcChannelCount: Int { fast.rcChannelCount }
    var servoOutputs: [UInt16] { fast.servoOutputs }
    var escs: [ESCInfo] { fast.escs }
    var escCount: Int { fast.escCount }
    var position: GeoPoint? { fast.position }
    /// GLOBAL_POSITION_INT ground velocity in m/s. Not published: read by the once-a-second NFZ check.
    private(set) var velocityNorth: Double = 0
    private(set) var velocityEast: Double = 0

    // MARK: GPS_RAW_INT

    @Published private(set) var gpsFixType: UInt8 = 0
    @Published private(set) var satellites: UInt8 = 0
    @Published private(set) var hdop: Double = 0

    // MARK: SYS_STATUS

    @Published private(set) var batteryVoltage: Double = 0
    @Published private(set) var batteryCurrent: Double = 0
    @Published private(set) var batteryRemaining: Int = -1
    @Published private(set) var sensorsPresent: UInt32 = 0
    @Published private(set) var sensorsEnabled: UInt32 = 0
    @Published private(set) var sensorsHealthy: UInt32 = 0

    // MARK: navigation

    @Published private(set) var waypointDistance: Double = 0
    @Published private(set) var currentWaypoint: Int = 0
    @Published private(set) var lastReachedWaypoint: Int? = nil

    // MARK: EKF

    @Published private(set) var ekfFlags: UInt16 = 0
    @Published private(set) var ekfVariances: [Double] = [0, 0, 0, 0, 0]

    // MARK: radio

    @Published private(set) var radioRSSI: Int? = nil
    @Published private(set) var radioRemoteRSSI: Int? = nil

    // MARK: ArduSub

    @Published private(set) var waterTemperature: Double? = nil
    @Published private(set) var leakDetected: Bool = false

    // MARK: STATUSTEXT

    @Published private(set) var messages: [StatusMessage] = []
    @Published private(set) var messageSequence: Int = 0
    private(set) var messageCounts: [String: Int] = [:]
    static let messagesPublishInterval: TimeInterval = 0.5
    static let maxMessages: Int = 300

    // MARK: home

    @Published private(set) var homeLatitude: Double? = nil
    @Published private(set) var homeLongitude: Double? = nil
    @Published private(set) var homeAltitudeMSL: Double = 0
    var home: GeoPoint? {
        guard let lat = homeLatitude, let lon = homeLongitude else { return nil }
        return GeoPoint(latitude: lat, longitude: lon)
    }

    // MARK: compass calibration

    @Published private(set) var magCalProgress: [UInt8: UInt8] = [:]
    @Published private(set) var magCalReports: [UInt8: MAV.MagCalReport] = [:]

    // MARK: diagnostics

    @Published private(set) var heartbeatSources: [String: String] = [:]
    /// Camera streams announced by the vehicle or its camera (answer to `CommandCenter.requestVideoStreams`).
    @Published private(set) var announcedVideos: [AnnouncedVideo] = []

    // MARK: ESC telemetry

    struct ESCInfo: Equatable {
        var rpm: Int = 0
        var temperature: Int = 0
        var voltage: Double = 0
        var current: Double = 0
    }

    // MARK: BATTERY_STATUS (battery id 0)

    @Published private(set) var batteryConsumedMah: Int? = nil
    @Published private(set) var cellVoltages: [Double] = []

    // MARK: ADS-B

    struct Traffic: Equatable {
        var callsign: String
        var position: GeoPoint
        var altitude: Double
        var heading: Double
        var speed: Double
        var lastSeen: Date
    }

    @Published private(set) var traffic: [UInt32: Traffic] = [:]
    static let trafficTimeout: TimeInterval = 60
    static let maxTraffic: Int = 300

    // MARK: staleness and warnings

    static let maxTrail: Int = 3000
    static let heartbeatTimeout: TimeInterval = 5
    static let attitudeTimeout: TimeInterval = 3
    static let positionTimeout: TimeInterval = 3
    static let alertLifetime: TimeInterval = 15
    @Published private(set) var positionStale: Bool = false
    @Published private(set) var attitudeStale: Bool = false
    @Published private(set) var warning: String? = nil
    @Published private(set) var warningCritical: Bool = false
    static let alertWords: [String] = ["failsafe", "fence", "ekf", "battery", "crash", "leak", "terrain", "vibration", "gps glitch"]

    // MARK: private state

    private var lastAttitude: Date? = nil
    private var lastPositionTime: Date? = nil
    private var lastAlert: (text: String, date: Date)? = nil
    private var pendingMessages: [StatusMessage] = []
    private var pendingMessageCount: Int = 0
    private var lastMessagePublish: Date = Date.distantPast
    private var statusChunks: [UInt16: [UInt8]] = [:]

    // MARK: derived

    var isSub: Bool {
        guard let t = MAVType(rawValue: vehicleType) else { return false }
        return t.firmware == .sub
    }

    /// ArduSub reports its altitude relative to the surface, negative below.
    var depth: Double {
        isSub ? -relativeAltitude : 0
    }

    var modeName: String {
        guard systemID != nil else { return "\u{2014}" }
        return ArduPilotModes.name(customMode: customMode, vehicleType: vehicleType)
    }

    var vehicleTypeName: String {
        guard let t = MAVType(rawValue: vehicleType) else { return "Type \(vehicleType)" }
        switch t.firmware {
        case .copter: return "ArduCopter"
        case .plane: return "ArduPlane"
        case .rover: return "ArduRover"
        case .sub: return "ArduSub"
        case .tracker: return "AntennaTracker"
        case .other: return "\(t)"
        }
    }

    var gpsFixName: String {
        switch gpsFixType {
        case 0: return "No GPS"
        case 1: return "No Fix"
        case 2: return "2D Fix"
        case 3: return "3D Fix"
        case 4: return "3D DGPS"
        case 5: return "RTK Float"
        case 6: return "RTK Fixed"
        case 7: return "Static"
        case 8: return "PPP"
        default: return "Fix \(gpsFixType)"
        }
    }

    // MARK: static helpers

    static func plausibleAngle(_ v: Float) -> Bool {
        v.isFinite && abs(v) <= Float.pi * 4
    }

    static func plausible(_ v: Float, _ limit: Float) -> Bool {
        v.isFinite && abs(v) <= limit
    }

    static func isVehicleAutopilot(_ hb: MAV.Heartbeat) -> Bool {
        if hb.type == MAVType.gcs.rawValue { return false }
        if hb.autopilot == MAVAutopilot.invalid { return false }
        guard let t = MAVType(rawValue: hb.type) else { return false }
        return t.firmware != .other
    }

    static func wrap360(_ deg: Double) -> Double {
        var r = deg.truncatingRemainder(dividingBy: 360)
        if r < 0 { r += 360 }
        if r >= 360 { r = 0 }
        return r
    }

    // MARK: packet handling

    /// Feeds one packet. Returns true when a new vehicle was locked (the caller should request data streams now).
    @discardableResult
    func handle(_ packet: MAVLinkPacket) -> Bool {
        messageCounts[packet.name, default: 0] += 1
        let id = packet.messageID
        let now = Date()

        if id == MAV.Heartbeat.mavInfo.id {
            return handleHeartbeat(packet, now: now)
        }
        if id == MAV.AdsbVehicle.mavInfo.id {
            handleAdsb(packet, now: now)
            return false
        }
        if id == MAV.Statustext.mavInfo.id {
            if systemID == nil || packet.systemID == systemID {
                handleStatusText(packet, now: now)
            }
            return false
        }

        if id == MAV.VideoStreamInformation.mavInfo.id { // from the autopilot or from a camera component
            if let sid = systemID, packet.systemID == sid, let m = packet.decode(MAV.VideoStreamInformation.self) {
                let video = AnnouncedVideo(m, component: packet.componentID)
                if let i = announcedVideos.firstIndex(where: { $0.id == video.id }) {
                    if announcedVideos[i] != video { announcedVideos[i] = video }
                } else if announcedVideos.count < 16 {
                    announcedVideos.append(video)
                }
            }
            return false
        }

        guard let sid = systemID, packet.systemID == sid, packet.componentID == componentID else { return false }

        switch id {
        case MAV.Attitude.mavInfo.id:
            handleAttitude(packet, now: now)
        case MAV.VfrHud.mavInfo.id:
            handleVfrHud(packet)
        case MAV.GlobalPositionInt.mavInfo.id:
            handleGlobalPosition(packet, now: now)
        case MAV.GpsRawInt.mavInfo.id:
            handleGpsRaw(packet)
        case MAV.SysStatus.mavInfo.id:
            handleSysStatus(packet)
        case MAV.ScaledPressure2.mavInfo.id:
            if let m = packet.decode(MAV.ScaledPressure2.self) {
                let t = Double(m.temperature) / 100
                if waterTemperature != t { waterTemperature = t }
            }
        case MAV.NavControllerOutput.mavInfo.id:
            if let m = packet.decode(MAV.NavControllerOutput.self) {
                let d = Double(m.wpDist)
                if waypointDistance != d { waypointDistance = d }
            }
        case MAV.MissionCurrent.mavInfo.id:
            if let m = packet.decode(MAV.MissionCurrent.self) {
                let s = Int(m.seq)
                if currentWaypoint != s { currentWaypoint = s }
            }
        case MAV.MissionItemReached.mavInfo.id:
            if let m = packet.decode(MAV.MissionItemReached.self) {
                let s = Int(m.seq)
                if lastReachedWaypoint != s { lastReachedWaypoint = s }
            }
        case MAV.EkfStatusReport.mavInfo.id:
            handleEkf(packet)
        case MAV.HomePosition.mavInfo.id:
            handleHome(packet)
        case MAV.RcChannels.mavInfo.id:
            handleRcChannels(packet)
        case MAV.ServoOutputRaw.mavInfo.id:
            handleServoOutput(packet)
        case MAV.EscTelemetry1To4.mavInfo.id:
            if let m = packet.decode(MAV.EscTelemetry1To4.self) {
                applyEsc(base: 0, voltage: m.voltage, current: m.current, rpm: m.rpm, temperature: m.temperature)
            }
        case MAV.EscTelemetry5To8.mavInfo.id:
            if let m = packet.decode(MAV.EscTelemetry5To8.self) {
                applyEsc(base: 4, voltage: m.voltage, current: m.current, rpm: m.rpm, temperature: m.temperature)
            }
        case MAV.BatteryStatus.mavInfo.id:
            handleBatteryStatus(packet)
        case MAV.MagCalProgress.mavInfo.id:
            if let m = packet.decode(MAV.MagCalProgress.self) {
                if magCalProgress[m.compassId] != m.completionPct { magCalProgress[m.compassId] = m.completionPct }
            }
        case MAV.MagCalReport.mavInfo.id:
            if let m = packet.decode(MAV.MagCalReport.self) {
                if magCalReports[m.compassId] != m { magCalReports[m.compassId] = m }
                if m.calStatus == 4 && magCalProgress[m.compassId] != 100 { magCalProgress[m.compassId] = 100 }
            }
        case MAV.Vibration.mavInfo.id:
            handleVibration(packet)
        default:
            break
        }
        return false
    }

    /// RADIO_STATUS from any source (radios use their own ids).
    func handleRadio(_ packet: MAVLinkPacket) {
        guard packet.messageID == MAV.RadioStatus.mavInfo.id, let m = packet.decode(MAV.RadioStatus.self) else { return }
        let rssi = Int(m.rssi)
        let rem = Int(m.remrssi)
        if radioRSSI != rssi { radioRSSI = rssi }
        if radioRemoteRSSI != rem { radioRemoteRSSI = rem }
    }

    /// Replay has no link manager to route radio packets, so it does it here.
    func replay(_ packet: MAVLinkPacket) {
        handle(packet)
        if packet.messageID == MAV.RadioStatus.mavInfo.id { handleRadio(packet) }
    }

    // MARK: heartbeat

    private func handleHeartbeat(_ packet: MAVLinkPacket, now: Date) -> Bool {
        guard let hb = packet.decode(MAV.Heartbeat.self) else { return false }
        let sys = packet.systemID
        let comp = packet.componentID

        let key = "\(sys)/\(comp)"
        let typeText: String
        if let t = MAVType(rawValue: hb.type) {
            typeText = "\(t)"
        } else {
            typeText = "type \(hb.type)"
        }
        let desc = "\(typeText), autopilot \(hb.autopilot)"
        if heartbeatSources[key] != desc { heartbeatSources[key] = desc }

        guard VehicleModel.isVehicleAutopilot(hb) else { return false }

        let isLockedSource = (systemID == sys && componentID == comp)
        let wasAlive = heartbeatAlive
        if !isLockedSource {
            var take = false
            if systemID == nil || !heartbeatAlive {
                take = true
            } else if comp == 1 && systemID == sys && componentID != 1 {
                take = true
            }
            if !take { return false }
            if systemID != sys { systemID = sys }
            if componentID != comp { componentID = comp }
        }

        // Heartbeat bookkeeping first, so an arm or disarm during a dropout is still announced.
        lastHeartbeat = now
        if !heartbeatAlive { heartbeatAlive = true }

        if vehicleType != hb.type { vehicleType = hb.type }
        if autopilot != hb.autopilot { autopilot = hb.autopilot }
        let isArmed = (hb.baseMode & MAVModeFlag.safetyArmed) != 0
        if armed != isArmed { armed = isArmed }
        if customMode != hb.customMode { customMode = hb.customMode }
        if systemStatus != hb.systemStatus { systemStatus = hb.systemStatus }

        return !isLockedSource || !wasAlive
    }

    // MARK: fast messages

    private func handleAttitude(_ packet: MAVLinkPacket, now: Date) {
        guard let m = packet.decode(MAV.Attitude.self) else { return }
        guard VehicleModel.plausibleAngle(m.roll), VehicleModel.plausibleAngle(m.pitch),
              VehicleModel.plausibleAngle(m.yaw) else { return }
        lastAttitude = now
        let toDeg = 180.0 / Double.pi
        let r = Double(m.roll) * toDeg
        let p = Double(m.pitch) * toDeg
        let y = VehicleModel.wrap360(Double(m.yaw) * toDeg)
        if fast.roll != r { fast.roll = r }
        if fast.pitch != p { fast.pitch = p }
        if fast.yaw != y { fast.yaw = y }
    }

    private func handleVfrHud(_ packet: MAVLinkPacket) {
        guard let m = packet.decode(MAV.VfrHud.self) else { return }
        if VehicleModel.plausible(m.airspeed, 1000) {
            let v = Double(m.airspeed)
            if fast.airspeed != v { fast.airspeed = v }
        }
        if VehicleModel.plausible(m.groundspeed, 1000) {
            let v = Double(m.groundspeed)
            if fast.groundspeed != v { fast.groundspeed = v }
        }
        if VehicleModel.plausible(m.alt, 100_000) {
            let v = Double(m.alt)
            if fast.altitudeMSL != v { fast.altitudeMSL = v }
        }
        if VehicleModel.plausible(m.climb, 1000) {
            let v = Double(m.climb)
            if fast.climbRate != v { fast.climbRate = v }
        }
        let h = Double(m.heading)
        if fast.heading != h { fast.heading = h }
        let t = Int(m.throttle)
        if fast.throttle != t { fast.throttle = t }
    }

    private func handleGlobalPosition(_ packet: MAVLinkPacket, now: Date) {
        guard let m = packet.decode(MAV.GlobalPositionInt.self) else { return }
        let lat64 = Int64(m.lat)
        let lon64 = Int64(m.lon)
        let noFix = (lat64 == 0 && lon64 == 0)
        if !noFix && abs(lat64) <= 900_000_000 && abs(lon64) <= 1_800_000_000 {
            let lat = Double(m.lat) / 1e7
            let lon = Double(m.lon) / 1e7
            if fast.latitude != lat { fast.latitude = lat }
            if fast.longitude != lon { fast.longitude = lon }
            lastPositionTime = now
            velocityNorth = Double(m.vx) / 100
            velocityEast = Double(m.vy) / 100
            let point = GeoPoint(latitude: lat, longitude: lon)
            var shouldAppend = true
            if let last = fast.trail.last {
                shouldAppend = Geo.distance(last, point) > 1
            }
            if shouldAppend {
                fast.trail.append(point)
                let over = fast.trail.count - VehicleModel.maxTrail
                if over > 0 { fast.trail.removeFirst(over) }
            }
        }
        let rel64 = Int64(m.relativeAlt)
        if abs(rel64) <= 100_000_000 {
            let rel = Double(m.relativeAlt) / 1000
            if fast.relativeAltitude != rel { fast.relativeAltitude = rel }
        }
    }

    private func handleRcChannels(_ packet: MAVLinkPacket) {
        guard let m = packet.decode(MAV.RcChannels.self) else { return }
        let a: [UInt16] = [m.chan1Raw, m.chan2Raw, m.chan3Raw, m.chan4Raw, m.chan5Raw, m.chan6Raw,
                           m.chan7Raw, m.chan8Raw, m.chan9Raw, m.chan10Raw, m.chan11Raw, m.chan12Raw,
                           m.chan13Raw, m.chan14Raw, m.chan15Raw, m.chan16Raw, m.chan17Raw, m.chan18Raw]
        if fast.rcChannels != a { fast.rcChannels = a }
        let n = Int(m.chancount)
        if fast.rcChannelCount != n { fast.rcChannelCount = n }
    }

    private func handleServoOutput(_ packet: MAVLinkPacket) {
        guard let m = packet.decode(MAV.ServoOutputRaw.self), m.port == 0 else { return }
        let a: [UInt16] = [m.servo1Raw, m.servo2Raw, m.servo3Raw, m.servo4Raw, m.servo5Raw, m.servo6Raw,
                           m.servo7Raw, m.servo8Raw, m.servo9Raw, m.servo10Raw, m.servo11Raw, m.servo12Raw,
                           m.servo13Raw, m.servo14Raw, m.servo15Raw, m.servo16Raw]
        if fast.servoOutputs != a { fast.servoOutputs = a }
    }

    private func handleVibration(_ packet: MAVLinkPacket) {
        guard let m = packet.decode(MAV.Vibration.self) else { return }
        let v: [Double] = [Double(m.vibrationX), Double(m.vibrationY), Double(m.vibrationZ)]
        let c: [UInt32] = [m.clipping0, m.clipping1, m.clipping2]
        if fast.vibration != v { fast.vibration = v }
        if fast.clipping != c { fast.clipping = c }
    }

    private func applyEsc(base: Int, voltage: [UInt16], current: [UInt16], rpm: [UInt16], temperature: [UInt8]) {
        guard voltage.count >= 4, current.count >= 4, rpm.count >= 4, temperature.count >= 4 else { return }
        var list = fast.escs
        while list.count < 8 { list.append(ESCInfo()) }
        for i in 0..<4 {
            var info = ESCInfo()
            info.rpm = Int(rpm[i])
            info.temperature = Int(temperature[i])
            info.voltage = Double(voltage[i]) / 100
            info.current = Double(current[i]) / 100
            list[base + i] = info
        }
        if list != fast.escs { fast.escs = list }
        let count = max(fast.escCount, base + 4)
        if fast.escCount != count { fast.escCount = count }
    }

    // MARK: low-rate messages

    private func handleGpsRaw(_ packet: MAVLinkPacket) {
        guard let m = packet.decode(MAV.GpsRawInt.self) else { return }
        if gpsFixType != m.fixType { gpsFixType = m.fixType }
        let sats: UInt8 = (m.satellitesVisible == 255) ? 0 : m.satellitesVisible
        if satellites != sats { satellites = sats }
        let h: Double = (m.eph == 65535) ? 99.99 : Double(m.eph) / 100
        if hdop != h { hdop = h }
    }

    private func handleSysStatus(_ packet: MAVLinkPacket) {
        guard let m = packet.decode(MAV.SysStatus.self) else { return }
        let volts: Double = (m.voltageBattery == 65535) ? 0 : Double(m.voltageBattery) / 1000
        if batteryVoltage != volts { batteryVoltage = volts }
        let amps: Double = (m.currentBattery < 0) ? 0 : Double(m.currentBattery) / 100
        if batteryCurrent != amps { batteryCurrent = amps }
        let remaining = Int(m.batteryRemaining)
        if batteryRemaining != remaining { batteryRemaining = remaining }
        if sensorsPresent != m.onboardControlSensorsPresent { sensorsPresent = m.onboardControlSensorsPresent }
        if sensorsEnabled != m.onboardControlSensorsEnabled { sensorsEnabled = m.onboardControlSensorsEnabled }
        if sensorsHealthy != m.onboardControlSensorsHealth { sensorsHealthy = m.onboardControlSensorsHealth }
    }

    private func handleEkf(_ packet: MAVLinkPacket) {
        guard let m = packet.decode(MAV.EkfStatusReport.self) else { return }
        if ekfFlags != m.flags { ekfFlags = m.flags }
        let v: [Double] = [Double(m.velocityVariance), Double(m.posHorizVariance), Double(m.posVertVariance),
                           Double(m.compassVariance), Double(m.terrainAltVariance)]
        if ekfVariances != v { ekfVariances = v }
    }

    private func handleHome(_ packet: MAVLinkPacket) {
        guard let m = packet.decode(MAV.HomePosition.self) else { return }
        guard abs(Int64(m.latitude)) <= 900_000_000, abs(Int64(m.longitude)) <= 1_800_000_000 else { return }
        let lat = Double(m.latitude) / 1e7
        let lon = Double(m.longitude) / 1e7
        let alt = Double(m.altitude) / 1000
        if homeLatitude != lat { homeLatitude = lat }
        if homeLongitude != lon { homeLongitude = lon }
        if homeAltitudeMSL != alt { homeAltitudeMSL = alt }
    }

    private func handleBatteryStatus(_ packet: MAVLinkPacket) {
        guard let m = packet.decode(MAV.BatteryStatus.self), m.id == 0 else { return }
        let consumed: Int? = (m.currentConsumed >= 0) ? Int(m.currentConsumed) : nil
        if batteryConsumedMah != consumed { batteryConsumedMah = consumed }
        var cells: [Double] = []
        let all: [UInt16] = m.voltages + m.voltagesExt
        for v in all {
            if v == 0 || v == 65535 || v == 65534 { continue }
            cells.append(Double(v) / 1000)
        }
        if cellVoltages != cells { cellVoltages = cells }
    }

    // MARK: ADS-B

    private func handleAdsb(_ packet: MAVLinkPacket, now: Date) {
        guard let m = packet.decode(MAV.AdsbVehicle.self) else { return }
        let lat64 = Int64(m.lat)
        let lon64 = Int64(m.lon)
        if lat64 == 0 && lon64 == 0 { return }
        guard abs(lat64) <= 900_000_000, abs(lon64) <= 1_800_000_000 else { return }
        if traffic[m.ICAOAddress] == nil && traffic.count >= VehicleModel.maxTraffic { return }
        var callsign = MAVString.decode(m.callsign).trimmingCharacters(in: CharacterSet(charactersIn: " "))
        if callsign.isEmpty { callsign = String(format: "%06X", m.ICAOAddress) }
        let entry = Traffic(callsign: callsign,
                            position: GeoPoint(latitude: Double(m.lat) / 1e7, longitude: Double(m.lon) / 1e7),
                            altitude: Double(m.altitude) / 1000,
                            heading: Double(m.heading) / 100,
                            speed: Double(m.horVelocity) / 100,
                            lastSeen: now)
        traffic[m.ICAOAddress] = entry
    }

    // MARK: STATUSTEXT

    private func handleStatusText(_ packet: MAVLinkPacket, now: Date) {
        guard let m = packet.decode(MAV.Statustext.self) else { return }
        var bytes: [UInt8] = m.text
        if m.id != 0 {
            var acc: [UInt8] = statusChunks[m.id] ?? []
            acc.append(contentsOf: m.text)
            let hasNul = m.text.contains(0)
            if hasNul || m.chunkSeq >= 20 {
                statusChunks[m.id] = nil
                bytes = acc
            } else {
                if statusChunks[m.id] == nil && statusChunks.count >= 32 { statusChunks.removeAll() }
                statusChunks[m.id] = acc
                return
            }
        }
        let text = MAVString.decode(bytes)
        let severity = MAVSeverity(rawValue: m.severity) ?? .info

        let lower = text.lowercased()
        if lower.contains("leak") {
            let leak = !lower.contains("clear")
            if leakDetected != leak { leakDetected = leak }
        }

        pendingMessages.insert(StatusMessage(date: now, severity: severity, text: text), at: 0)
        if pendingMessages.count > VehicleModel.maxMessages {
            pendingMessages.removeLast(pendingMessages.count - VehicleModel.maxMessages)
        }
        pendingMessageCount += 1
        flushMessages(force: false)

        if severity.rawValue <= MAVSeverity.warning.rawValue {
            for word in VehicleModel.alertWords where lower.contains(word) {
                lastAlert = (text: text, date: now)
                updateWarning(now: now)
                break
            }
        }
    }

    /// Publishes pending STATUSTEXT messages, at most every `messagesPublishInterval` unless forced.
    func flushMessages(force: Bool) {
        guard !pendingMessages.isEmpty else { return }
        let now = Date()
        if !force && now.timeIntervalSince(lastMessagePublish) < VehicleModel.messagesPublishInterval { return }
        var merged: [StatusMessage] = pendingMessages + messages
        if merged.count > VehicleModel.maxMessages {
            merged.removeLast(merged.count - VehicleModel.maxMessages)
        }
        messages = merged
        messageSequence += pendingMessageCount
        pendingMessages.removeAll()
        pendingMessageCount = 0
        lastMessagePublish = now
    }

    // MARK: tick

    func tick(now: Date = Date()) {
        flushMessages(force: true)

        var alive = false
        if let last = lastHeartbeat {
            alive = now.timeIntervalSince(last) < VehicleModel.heartbeatTimeout
        }
        if heartbeatAlive != alive { heartbeatAlive = alive }

        var attStale = false
        if alive {
            if let la = lastAttitude {
                attStale = now.timeIntervalSince(la) > VehicleModel.attitudeTimeout
            } else {
                attStale = true
            }
        }
        if attitudeStale != attStale { attitudeStale = attStale }

        var posStale = false
        if fast.position != nil {
            if gpsFixType < 2 {
                posStale = true
            } else if let lp = lastPositionTime {
                posStale = now.timeIntervalSince(lp) > VehicleModel.positionTimeout
            } else {
                posStale = true
            }
        }
        if positionStale != posStale { positionStale = posStale }

        updateWarning(now: now)

        var anyOld = false
        for (_, t) in traffic where now.timeIntervalSince(t.lastSeen) > VehicleModel.trafficTimeout {
            anyOld = true
            break
        }
        if anyOld {
            var kept: [UInt32: Traffic] = [:]
            for (k, t) in traffic where now.timeIntervalSince(t.lastSeen) <= VehicleModel.trafficTimeout {
                kept[k] = t
            }
            traffic = kept
        }
    }

    // MARK: warning banner

    private func updateWarning(now: Date) {
        var text: String? = nil
        var critical = false
        if let alert = lastAlert, now.timeIntervalSince(alert.date) < VehicleModel.alertLifetime {
            text = alert.text.uppercased()
            critical = true
        } else if systemID != nil && heartbeatAlive && batteryRemaining >= 0 && batteryRemaining <= 20 {
            if batteryRemaining <= 10 {
                text = "BATTERY CRITICAL \(batteryRemaining)%"
                critical = true
            } else {
                text = "BATTERY LOW \(batteryRemaining)%"
            }
        }
        if warning != text { warning = text }
        if warningCritical != critical { warningCritical = critical }
    }

    // MARK: reset

    func reset() {
        flushMessages(force: true)

        if systemID != nil { systemID = nil }
        if heartbeatAlive { heartbeatAlive = false }
        lastHeartbeat = nil
        if fast.latitude != nil { fast.latitude = nil }
        if fast.longitude != nil { fast.longitude = nil }
        messageCounts = [:]
        messageSequence = 0
        pendingMessageCount = 0
        statusChunks = [:]
        if homeLatitude != nil { homeLatitude = nil }
        if homeLongitude != nil { homeLongitude = nil }
        if !fast.trail.isEmpty { fast.trail = [] }
        if fast.rcChannelCount != 0 { fast.rcChannelCount = 0 }
        if !magCalProgress.isEmpty { magCalProgress = [:] }
        if !magCalReports.isEmpty { magCalReports = [:] }
        if lastReachedWaypoint != nil { lastReachedWaypoint = nil }
        lastAttitude = nil
        if attitudeStale { attitudeStale = false }
        if !heartbeatSources.isEmpty { heartbeatSources = [:] }
        if !announcedVideos.isEmpty { announcedVideos = [] }
        if !traffic.isEmpty { traffic = [:] }

        // BUG-012: nothing may look live after a disconnect.
        if armed { armed = false }
        if customMode != 0 { customMode = 0 }
        if fast.roll != 0 { fast.roll = 0 }
        if fast.pitch != 0 { fast.pitch = 0 }
        if fast.yaw != 0 { fast.yaw = 0 }
        if fast.groundspeed != 0 { fast.groundspeed = 0 }
        if fast.airspeed != 0 { fast.airspeed = 0 }
        if fast.climbRate != 0 { fast.climbRate = 0 }
        if fast.relativeAltitude != 0 { fast.relativeAltitude = 0 }
        if batteryVoltage != 0 { batteryVoltage = 0 }
        if batteryCurrent != 0 { batteryCurrent = 0 }
        if batteryRemaining != -1 { batteryRemaining = -1 }
        if gpsFixType != 0 { gpsFixType = 0 }
        if satellites != 0 { satellites = 0 }
        lastPositionTime = nil
        velocityNorth = 0
        velocityEast = 0
        if positionStale { positionStale = false }
        if warning != nil { warning = nil }
        if warningCritical { warningCritical = false }
        lastAlert = nil
        if leakDetected { leakDetected = false }
        if waterTemperature != nil { waterTemperature = nil }
    }

    func clearTrail() {
        if !fast.trail.isEmpty { fast.trail = [] }
    }

    func clearLeak() {
        if leakDetected { leakDetected = false }
    }

    func resetMagCal() {
        if !magCalProgress.isEmpty { magCalProgress = [:] }
        if !magCalReports.isEmpty { magCalReports = [:] }
    }
}
