// Design source: gui.md section 7, tab 5 (buildAgentReviewMarkdown): a Markdown brief for an AI agent that
// reviews the drone setup, the AutoTune result and the latest flight.
// Reads app state only; nothing is sent to the vehicle.

import Foundation
import MAVLinkKit

enum AgentReportExporter {
    static let autoTuneGainNames: [String] = [
        "ATC_RAT_RLL_P", "ATC_RAT_RLL_I", "ATC_RAT_RLL_D",
        "ATC_RAT_PIT_P", "ATC_RAT_PIT_I", "ATC_RAT_PIT_D",
        "ATC_RAT_YAW_P", "ATC_RAT_YAW_I",
        "ATC_ANG_RLL_P", "ATC_ANG_PIT_P",
    ]

    /// Builds the Markdown text. `before` is an optional snapshot of the ATC_* gains taken before an AutoTune.
    static func markdown(vehicle: VehicleModel, params: ParameterStore, history: TelemetryHistory,
                         before: [String: Float]? = nil, now: Date = Date()) -> String {
        let p = params.params
        var s = ""
        s += "# ArduPilot drone check report\n\n"
        s += "Generated: \(isoString(now))\n\n"

        s += "## 1. Questions for the AI agent\n\n"
        s += "1. Are the PID D-gains and filters (ATC_RAT_*_D, *_FLTD/FLTT, INS_GYRO_FILTER) safe for this build? Look for signs of oscillation.\n"
        s += "2. Are the battery and geofence guardrails (BATT_*, MOT_BAT_VOLT_*, FENCE_*) sensible for a novice pilot?\n"
        s += "3. Do the attached flight log and STATUSTEXT messages show any anomaly (vibration, EKF, GPS, power, failsafe)?\n"
        s += "4. What should I change before the next flight? List parameter names with the suggested values.\n\n"

        s += "## 2. Drone setup and radio link\n\n"
        let sysText: String = vehicle.systemID.map { String($0) } ?? "unknown"
        s += "- Vehicle: \(vehicle.vehicleTypeName) (system \(sysText))\n"
        s += "- Firmware: \(params.firmware ?? "unknown")\n"
        s += "- Mode: \(vehicle.modeName), \(vehicle.armed ? "ARMED" : "disarmed")\n"
        s += "- GPS: \(vehicle.gpsFixName), \(vehicle.satellites) satellites, HDOP \(String(format: "%.1f", vehicle.hdop))\n"
        s += "- Battery: \(String(format: "%.2f", vehicle.batteryVoltage)) V, \(String(format: "%.1f", vehicle.batteryCurrent)) A\n"
        if let rssi = vehicle.radioRSSI { s += "- Radio RSSI: \(rssi)\n" }
        if let rr = vehicle.radioRemoteRSSI { s += "- Remote RSSI: \(rr)\n" }
        let variances: [String] = vehicle.ekfVariances.map { String(format: "%.2f", $0) }
        s += "- EKF variances (vel, posH, posV, compass, terrain): \(variances.joined(separator: ", "))\n"
        var modes: [String] = []
        for i in 1...6 {
            if let v = p["FLTMODE\(i)"] { modes.append("FLTMODE\(i)=\(fmt(v.value))") }
        }
        s += "- Flight modes: \(modes.isEmpty ? "not available (parameters not downloaded)" : modes.joined(separator: ", "))\n"
        let guards: [String] = ["FRAME_CLASS", "FRAME_TYPE", "FENCE_ENABLE", "FENCE_ALT_MAX", "FENCE_RADIUS", "FENCE_ACTION",
                                "BATT_ARM_VOLT", "BATT_LOW_VOLT", "BATT_CRT_VOLT", "BATT_FS_LOW_ACT", "BATT_FS_CRT_ACT"]
        var guardLines: [String] = []
        for n in guards {
            if let v = p[n] { guardLines.append("\(n)=\(fmt(v.value))") }
        }
        s += "- Guardrails: \(guardLines.isEmpty ? "not available" : guardLines.joined(separator: ", "))\n\n"

        s += "## 3. AutoTune session summary\n\n"
        if p["AUTOTUNE_AXES"] != nil || p["AUTOTUNE_AGGR"] != nil {
            let axes = p["AUTOTUNE_AXES"].map { fmt($0.value) } ?? "?"
            let aggr = p["AUTOTUNE_AGGR"].map { fmt($0.value) } ?? "?"
            s += "AUTOTUNE_AXES=\(axes), AUTOTUNE_AGGR=\(aggr)\n\n"
        }
        let haveGains = autoTuneGainNames.contains { p[$0] != nil }
        if haveGains {
            if let before = before {
                s += "| Parameter | Before | After | Delta % |\n|---|---|---|---|\n"
                for n in autoTuneGainNames {
                    guard let cur = p[n]?.value else { continue }
                    if let b = before[n] {
                        s += "| \(n) | \(fmt(b)) | \(fmt(cur)) | \(deltaPercent(Double(b), Double(cur))) |\n"
                    } else {
                        s += "| \(n) | n/a | \(fmt(cur)) | n/a |\n"
                    }
                }
            } else {
                s += "No before snapshot was taken, so only the current gains are listed.\n\n"
                s += "| Parameter | Current |\n|---|---|\n"
                for n in autoTuneGainNames {
                    if let v = p[n]?.value { s += "| \(n) | \(fmt(v)) |\n" }
                }
            }
            s += "\n"
        } else {
            s += "Parameters are not downloaded, so no gains are known.\n\n"
        }

        s += "## 4. Flight telemetry summary\n\n"
        s += "Source: the in-app graph history (last \(Int(TelemetryHistory.windowSeconds)) s of the selected series).\n\n"
        s += "- Max roll: \(extreme(history, "roll", useAbs: true, unit: "deg"))\n"
        s += "- Max pitch: \(extreme(history, "pitch", useAbs: true, unit: "deg"))\n"
        s += "- Peak altitude: \(extreme(history, "alt", useAbs: false, unit: "m"))\n"
        s += "- Min battery voltage: \(minimum(history, "batv", unit: "V"))\n"
        s += "- Peak current: \(extreme(history, "bati", useAbs: false, unit: "A"))\n\n"

        s += "## 5. Recent STATUSTEXT messages\n\n"
        let recent: [StatusMessage] = Array(vehicle.messages.prefix(30).reversed())
        if recent.isEmpty {
            s += "None received.\n\n"
        } else {
            for m in recent {
                s += "- \(timeString(m.date)) [\(m.severity.label)] \(m.text)\n"
            }
            s += "\n"
        }

        s += "## 6. Parameter snapshot\n\n"
        if p.isEmpty {
            s += "Parameters are not downloaded.\n"
        } else {
            s += "```\n"
            for name in p.keys.sorted() {
                if let e = p[name] { s += "\(name),\(fmt(e.value))\n" }
            }
            s += "```\n"
        }
        return s
    }

    /// Writes the report into Documents/logs and returns its URL.
    static func create(vehicle: VehicleModel, params: ParameterStore, history: TelemetryHistory,
                       before: [String: Float]? = nil) throws -> URL {
        let text = markdown(vehicle: vehicle, params: params, history: history, before: before)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let url = DocumentsStore.shared.tlogs.appendingPathComponent("agent-drone-check-\(f.string(from: Date())).md")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The tlog being recorded now, else the newest one on disk.
    static func latestTlog(current: URL?) -> URL? {
        if let current = current, FileManager.default.fileExists(atPath: current.path) { return current }
        return DocumentsStore.shared.tlogFiles().first
    }

    // MARK: helpers

    static func fmt(_ v: Float) -> String {
        if v.isFinite && v == v.rounded() && abs(v) < 1e9 { return String(Int(v)) }
        return String(format: "%.6g", Double(v))
    }

    static func deltaPercent(_ before: Double, _ after: Double) -> String {
        guard before != 0 else { return after == 0 ? "0.0" : "n/a" }
        return String(format: "%+.1f", (after - before) / abs(before) * 100)
    }

    private static func extreme(_ h: TelemetryHistory, _ id: String, useAbs: Bool, unit: String) -> String {
        let samples = h.samples(for: id)
        guard !samples.isEmpty else { return "not recorded" }
        let values: [Double] = samples.map { useAbs ? Swift.abs($0.value) : $0.value }
        let top: Double = values.max() ?? 0
        return String(format: "%.1f %@", top, unit)
    }

    private static func minimum(_ h: TelemetryHistory, _ id: String, unit: String) -> String {
        let samples = h.samples(for: id)
        guard !samples.isEmpty else { return "not recorded" }
        let low: Double = samples.map { $0.value }.min() ?? 0
        return String(format: "%.2f %@", low, unit)
    }

    private static func isoString(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        return f.string(from: d)
    }

    private static func timeString(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: d)
    }
}
