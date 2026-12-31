// The logs in Documents/logs (and logs/dataflash), read only, and a short summary of one of them.
// Formats: .tlog as documented for MAVLink logs (MAVLinkKit TLogReader), .bin through MAVLinkKit's DataFlashLog.

import Foundation
import MAVLinkKit

struct FlightLogFolder {
    struct Entry {
        var name: String
        var kind: String
        var size: Int
        var modified: Date?
        var url: URL
    }

    struct Failure: Error {
        var message: String
    }

    var directory: URL
    var maxTlogBytes = 64 * 1_048_576
    var maxBinBytes = 32 * 1_048_576
    var timeLimit: TimeInterval = 10

    /// Plain files only (no links, no folders), newest name first.
    func list() -> [Entry] {
        var out: [Entry] = []
        var seen = Set<String>()
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        for dir in [directory, directory.appendingPathComponent("dataflash", isDirectory: true)] {
            let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys,
                                                                     options: [.skipsHiddenFiles])) ?? []
            for url in urls {
                let kind = url.pathExtension.lowercased()
                guard kind == "tlog" || kind == "bin", let v = try? url.resourceValues(forKeys: Set(keys)),
                      v.isRegularFile == true, v.isSymbolicLink != true, !seen.contains(url.lastPathComponent) else { continue }
                seen.insert(url.lastPathComponent)
                out.append(Entry(name: url.lastPathComponent, kind: kind, size: v.fileSize ?? 0,
                                 modified: v.contentModificationDate, url: url))
            }
        }
        return out.sorted { $0.name > $1.name }
    }

    /// Only a name that `list()` returns: paths never reach the file system.
    func entry(named name: String) -> Entry? {
        guard !name.contains("/"), !name.contains("\\"), !name.contains("\0"), name != "..", name != "." else { return nil }
        return list().first { $0.name.utf8.elementsEqual(name.utf8) }
    }

    func summary(of entry: Entry) throws -> [String: Any] {
        var d = entry.kind == "bin" ? try binSummary(entry) : try tlogSummary(entry)
        d["name"] = entry.name
        d["kind"] = entry.kind
        d["size_bytes"] = entry.size
        return d
    }

    private func tlogSummary(_ entry: Entry) throws -> [String: Any] {
        guard let handle = try? FileHandle(forReadingFrom: entry.url) else { throw Failure(message: "The log could not be opened.") }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: maxTlogBytes)) ?? Data()
        let started = ProcessInfo.processInfo.systemUptime
        var partial: String? = entry.size > maxTlogBytes ? "only the first \(maxTlogBytes / 1_048_576) MB were read" : nil

        var first: Date?, last: Date?
        var vehicle: (system: UInt8, component: UInt8, type: UInt8)?
        var armed: Bool?, mode: UInt32?
        var armedSince: Date?
        var armedTime: TimeInterval = 0
        var modes: [[String: Any]] = [], arming: [[String: Any]] = [], warnings: [[String: Any]] = []
        var modeCount = 0, armCount = 0, warningCount = 0, packets = 0
        var maxAlt: Double?, maxGround: Double?, maxAir: Double?, minVolt: Double?, maxAmps: Double?
        func high(_ a: inout Double?, _ b: Double) { if b.isFinite { a = max(a ?? b, b) } }
        func seconds(_ date: Date) -> Any { MCPJSON.rounded(date.timeIntervalSince(first ?? date), 1) }

        for record in TLogReader(bytes: [UInt8](data)) {
            packets += 1
            if packets % 2000 == 0 && ProcessInfo.processInfo.systemUptime - started > timeLimit {
                partial = "stopped after \(Int(timeLimit)) s"
                break
            }
            if first == nil { first = record.date }
            last = max(last ?? record.date, record.date) // a clock step must not shorten the flight
            let p = record.packet
            if p.messageID == MAV.Heartbeat.mavInfo.id {
                guard let hb = p.decode(MAV.Heartbeat.self), VehicleModel.isVehicleAutopilot(hb) else { continue }
                if vehicle == nil { vehicle = (p.systemID, p.componentID, hb.type) }
                guard vehicle?.system == p.systemID, vehicle?.component == p.componentID else { continue }
                if mode != hb.customMode {
                    mode = hb.customMode
                    modeCount += 1
                    if modes.count < 200 {
                        modes.append(["at_s": seconds(record.date), "mode": ArduPilotModes.name(customMode: hb.customMode, vehicleType: hb.type)])
                    }
                }
                let now = hb.baseMode & MAVModeFlag.safetyArmed != 0
                if armed != now {
                    // A log that starts armed counts from its first record.
                    if now { armedSince = record.date }
                    if !now, let since = armedSince { armedTime += max(0, record.date.timeIntervalSince(since)); armedSince = nil }
                    if armed != nil || now {
                        armCount += 1
                        if arming.count < 100 { arming.append(["at_s": seconds(record.date), "event": now ? "armed" : "disarmed"]) }
                    }
                    armed = now
                }
                continue
            }
            guard let locked = vehicle, p.systemID == locked.system else { continue }
            switch p.messageID {
            case MAV.GlobalPositionInt.mavInfo.id:
                if let m = p.decode(MAV.GlobalPositionInt.self), abs(Int64(m.relativeAlt)) <= 100_000_000 {
                    high(&maxAlt, Double(m.relativeAlt) / 1000)
                }
            case MAV.VfrHud.mavInfo.id:
                if let m = p.decode(MAV.VfrHud.self) {
                    if VehicleModel.plausible(m.groundspeed, 1000) { high(&maxGround, Double(m.groundspeed)) }
                    if VehicleModel.plausible(m.airspeed, 1000) { high(&maxAir, Double(m.airspeed)) }
                }
            case MAV.SysStatus.mavInfo.id:
                if let m = p.decode(MAV.SysStatus.self) {
                    if m.voltageBattery != 65535 && m.voltageBattery > 0 {
                        let volts = Double(m.voltageBattery) / 1000
                        minVolt = min(minVolt ?? volts, volts)
                    }
                    if m.currentBattery >= 0 { high(&maxAmps, Double(m.currentBattery) / 100) }
                }
            case MAV.Statustext.mavInfo.id:
                if let m = p.decode(MAV.Statustext.self), m.severity <= MAVSeverity.warning.rawValue {
                    warningCount += 1
                    if warnings.count < 100 {
                        warnings.append(["at_s": seconds(record.date), "severity": MAVSeverity(rawValue: m.severity)?.label ?? "",
                                         "text": MAVString.decode(m.text)])
                    }
                }
            default:
                break
            }
        }
        if let since = armedSince, let last { armedTime += max(0, last.timeIntervalSince(since)) }
        guard packets > 0, let first, let last else { throw Failure(message: "No MAVLink records were found in this file.") }
        return [
            "partial": partial != nil, "partial_reason": MCPJSON.value(partial), "packets": packets,
            "start_time": MCPJSON.time(first), "duration_s": MCPJSON.rounded(max(0, last.timeIntervalSince(first)), 1),
            "vehicle_found": vehicle != nil, "armed_time_s": MCPJSON.rounded(armedTime, 1),
            "mode_changes": modes, "mode_change_count": modeCount, "arm_events": arming, "arm_event_count": armCount,
            "max_relative_altitude_m": MCPJSON.rounded(maxAlt, 2), "max_groundspeed_m_s": MCPJSON.rounded(maxGround, 2),
            "max_airspeed_m_s": MCPJSON.rounded(maxAir, 2), "min_battery_voltage_v": MCPJSON.rounded(minVolt, 2),
            "max_battery_current_a": MCPJSON.rounded(maxAmps, 2), "warnings": warnings, "warning_count": warningCount,
        ]
    }

    private func binSummary(_ entry: Entry) throws -> [String: Any] {
        guard entry.size <= maxBinBytes else {
            throw Failure(message: "This .bin log is larger than \(maxBinBytes / 1_048_576) MB. Open it in the app or on a computer.")
        }
        guard let data = try? Data(contentsOf: entry.url) else { throw Failure(message: "The log could not be opened.") }
        let log: DataFlashLog
        do { log = try DataFlashLog.parse(data, maxRecords: 1_000_000) } catch { throw Failure(message: "\(error)") }
        func rel(_ t: Double) -> Any { MCPJSON.rounded(t - log.startTime, 1) }
        let copter = log.texts.contains { $0.text.hasPrefix("ArduCopter") }
        let events = log.values(message: "EV", column: "Id")
        var arming: [[String: Any]] = []
        for (t, id) in zip(events.t, events.v) where (id == 10 || id == 11) && arming.count < 100 {
            arming.append(["at_s": rel(t), "event": id == 10 ? "armed" : "disarmed"])
        }
        func top(_ m: String, _ c: String) -> Double? { log.values(message: m, column: c).v.filter { $0.isFinite }.max() }
        let volts = log.values(message: "BAT", column: "Volt").v.filter { $0.isFinite && $0 > 0 }.min()
        return [
            "partial": log.recordCount >= 1_000_000, "records": log.recordCount,
            "duration_s": MCPJSON.rounded(log.endTime - log.startTime, 1),
            "mode_changes": log.modeChanges.prefix(200).map {
                ["at_s": rel($0.time), "mode_number": $0.mode, "mode": copter ? $0.name as Any : NSNull()] as [String: Any]
            },
            "mode_change_count": log.modeChanges.count, "arm_events": arming,
            "max_relative_altitude_m": MCPJSON.rounded(top("POS", "RelHomeAlt"), 2),
            "max_groundspeed_m_s": MCPJSON.rounded(top("GPS", "Spd"), 2),
            "min_battery_voltage_v": MCPJSON.rounded(volts, 2),
            "max_battery_current_a": MCPJSON.rounded(top("BAT", "Curr"), 2),
            "messages": log.texts.prefix(100).map { ["at_s": rel($0.time), "text": $0.text] as [String: Any] },
        ]
    }
}
