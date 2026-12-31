// Clean-room reimplementation from docs/cleanroom/App-TelemetryHistory.md and public sources (Foundation Timer / RunLoop / UserDefaults docs, Combine ObservableObject); see docs/CLEANROOM_LOG.md

import Foundation
import Combine
import MAVLinkKit

struct TelemetrySeriesDef: Identifiable {
    let id: String
    let label: String
    let unit: String
    let value: (VehicleModel) -> Double
}

enum TelemetryCatalogue {
    static let waypointDistanceID: String = "wpdist"

    static let all: [TelemetrySeriesDef] = buildAll()

    static let waypointDistance: TelemetrySeriesDef = TelemetrySeriesDef(
        id: "wpdist", label: "Dist to WP", unit: "m",
        value: { (v: VehicleModel) -> Double in return v.waypointDistance })

    static func def(_ id: String) -> TelemetrySeriesDef? {
        for d in all {
            if d.id == id { return d }
        }
        if id == waypointDistanceID { return waypointDistance }
        return nil
    }

    static var quickChoices: [TelemetrySeriesDef] {
        return all + [waypointDistance]
    }

    static func pwm(_ a: [UInt16], _ i: Int) -> Double {
        if i < 0 || i >= a.count { return 0 }
        return Double(a[i])
    }

    static func rpm(_ v: VehicleModel, _ i: Int) -> Double {
        let e = v.escs
        if i < 0 || i >= e.count { return 0 }
        return Double(e[i].rpm)
    }

    static func vib(_ v: VehicleModel, _ i: Int) -> Double {
        let a = v.vibration
        if i < 0 || i >= a.count { return 0 }
        return a[i]
    }

    private static func make(_ id: String, _ label: String, _ unit: String,
                             _ value: @escaping (VehicleModel) -> Double) -> TelemetrySeriesDef {
        return TelemetrySeriesDef(id: id, label: label, unit: unit, value: value)
    }

    private static func buildAll() -> [TelemetrySeriesDef] {
        var list: [TelemetrySeriesDef] = []
        list.append(make("roll", "Roll", "deg", { (v: VehicleModel) -> Double in return v.roll }))
        list.append(make("pitch", "Pitch", "deg", { (v: VehicleModel) -> Double in return v.pitch }))
        list.append(make("yaw", "Yaw", "deg", { (v: VehicleModel) -> Double in return v.yaw }))
        list.append(make("alt", "Altitude", "m", { (v: VehicleModel) -> Double in return v.relativeAltitude }))
        list.append(make("climb", "Vertical speed", "m/s", { (v: VehicleModel) -> Double in return v.climbRate }))
        list.append(make("depth", "Depth", "m", { (v: VehicleModel) -> Double in return v.depth }))
        list.append(make("wtemp", "Water temp", "C", { (v: VehicleModel) -> Double in return v.waterTemperature ?? 0 }))
        list.append(make("gs", "Ground speed", "m/s", { (v: VehicleModel) -> Double in return v.groundspeed }))
        list.append(make("as", "Airspeed", "m/s", { (v: VehicleModel) -> Double in return v.airspeed }))
        list.append(make("thr", "Throttle", "%", { (v: VehicleModel) -> Double in return Double(v.throttle) }))
        list.append(make("batv", "Battery", "V", { (v: VehicleModel) -> Double in return v.batteryVoltage }))
        list.append(make("bati", "Battery current", "A", { (v: VehicleModel) -> Double in return v.batteryCurrent }))
        let axes: [String] = ["X", "Y", "Z"]
        for k in 0..<3 {
            list.append(make("vib" + axes[k].lowercased(), "Vibration " + axes[k], "m/s/s",
                             { (v: VehicleModel) -> Double in return TelemetryCatalogue.vib(v, k) }))
        }
        list.append(make("sats", "Satellites", "", { (v: VehicleModel) -> Double in return Double(v.satellites) }))
        list.append(make("hdop", "HDOP", "", { (v: VehicleModel) -> Double in return v.hdop }))
        for k in 0..<4 {
            list.append(make("rc\(k + 1)", "RC\(k + 1)", "us",
                             { (v: VehicleModel) -> Double in return TelemetryCatalogue.pwm(v.rcChannels, k) }))
        }
        for k in 0..<4 {
            list.append(make("sv\(k + 1)", "Servo\(k + 1)", "us",
                             { (v: VehicleModel) -> Double in return TelemetryCatalogue.pwm(v.servoOutputs, k) }))
        }
        for k in 0..<4 {
            list.append(make("esc\(k + 1)", "ESC\(k + 1) rpm", "rpm",
                             { (v: VehicleModel) -> Double in return TelemetryCatalogue.rpm(v, k) }))
        }
        return list
    }
}

struct TelemetrySample: Identifiable {
    let id: Int
    let time: Date
    let value: Double
}

final class TelemetryHistory: ObservableObject {
    static let windowSeconds: Double = 120
    static let maxSelected: Int = 6

    private static let defaultsKey = "graph.series"
    private static let diagnosticIDs: [String] = ["roll", "pitch", "alt", "batv", "bati"]

    @Published private(set) var selected: [String] = []
    @Published private(set) var revision: Int = 0
    @Published var paused: Bool = false

    private weak var vehicle: VehicleModel?
    private var timer: Timer?
    private var buffers: [String: [TelemetrySample]] = [:]
    private var nextSampleID: Int = 0

    init() {
        let saved = UserDefaults.standard.stringArray(forKey: TelemetryHistory.defaultsKey) ?? []
        var keep: [String] = []
        for id in saved {
            if TelemetryCatalogue.def(id) != nil && id != TelemetryCatalogue.waypointDistanceID {
                keep.append(id)
            }
        }
        if keep.count > TelemetryHistory.maxSelected {
            keep = Array(keep.prefix(TelemetryHistory.maxSelected))
        }
        if keep.isEmpty { keep = ["roll", "pitch"] }
        self.selected = keep
    }

    deinit {
        timer?.invalidate()
    }

    func start(vehicle: VehicleModel) {
        self.vehicle = vehicle
        timer?.invalidate()
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.sample()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func isSelected(_ id: String) -> Bool {
        return selected.contains(id)
    }

    func toggle(_ id: String) {
        if let index = selected.firstIndex(of: id) {
            selected.remove(at: index)
            if !TelemetryHistory.diagnosticIDs.contains(id) {
                buffers[id] = nil
            }
        } else {
            if selected.count >= TelemetryHistory.maxSelected { return }
            selected.append(id)
        }
        UserDefaults.standard.set(selected, forKey: TelemetryHistory.defaultsKey)
        revision += 1
    }

    func clear() {
        buffers.removeAll()
        revision += 1
    }

    func samples(for id: String) -> [TelemetrySample] {
        return buffers[id] ?? []
    }

    private func sample() {
        if paused { return }
        guard let v = vehicle else { return }
        let now = Date()
        var ids = selected
        for d in TelemetryHistory.diagnosticIDs {
            if !ids.contains(d) { ids.append(d) }
        }
        let cutoff = now.addingTimeInterval(-TelemetryHistory.windowSeconds)
        for id in ids {
            guard let def = TelemetryCatalogue.def(id) else { continue }
            var buf = buffers[id] ?? []
            buf.append(TelemetrySample(id: nextSampleID, time: now, value: def.value(v)))
            nextSampleID += 1
            var drop = 0
            while drop < buf.count && buf[drop].time < cutoff { drop += 1 }
            if drop > 0 { buf.removeFirst(drop) }
            buffers[id] = buf
        }
        revision += 1
    }
}
