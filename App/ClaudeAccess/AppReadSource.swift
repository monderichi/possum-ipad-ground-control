// The one place where Claude access reads the app: LinkManager and its stores, getters only, on the main thread.
// Nothing here may call a method that sends, writes, downloads or changes state.
// Link addresses, camera addresses, API keys and backpack details are deliberately not read.

import Foundation
import MAVLinkKit

extension LinkManager: ClaudeReadSource {
    private var claudeVehicleConnected: Bool { !isReplaying && vehicle.systemID != nil && vehicle.heartbeatAlive }

    func claudeStatus() -> [String: Any] {
        let v = vehicle
        let now = Date()
        let linkState: String
        switch state {
        case .disconnected: linkState = "disconnected"
        case .connecting: linkState = "connecting"
        case .open: linkState = "open"
        case .failed: linkState = "failed"
        }
        let source = isDemo ? "demo" : isReplaying ? "replay" : (state.isActive || v.systemID != nil) ? "live" : "none"
        let known = v.systemID != nil
        let stale = known && (!v.heartbeatAlive || !state.isActive)
        let heartbeatAge = v.lastHeartbeat.map { now.timeIntervalSince($0) }
        let messageAge = inspector.entries.filter { $0.sysID == v.systemID }.map { $0.lastDate }.max().map { now.timeIntervalSince($0) }

        let summary: String
        if !known {
            summary = source == "none" ? "No vehicle is connected." : "No vehicle has been heard yet (\(source), link \(linkState))."
        } else if source == "demo" || source == "replay" {
            summary = "These values come from a recorded log (\(source)), not from a vehicle that is connected now."
                + (stale ? " The replay is paused or ended, so they are old." : "")
        } else if stale {
            summary = "STALE: the vehicle has not been heard for \(heartbeatAge.map { String(Int($0)) } ?? "?") s. Values are the last ones received."
        } else {
            summary = "A vehicle is connected and the values are current."
        }

        var d: [String: Any] = [
            "summary": summary, "vehicle_connected": claudeVehicleConnected, "data_source": source, "link_state": linkState,
            "data_stale": stale, "heartbeat_age_s": MCPJSON.rounded(heartbeatAge, 1),
            "last_message_age_s": MCPJSON.rounded(messageAge, 1), "snapshot_time": MCPJSON.time(now),
        ]
        guard known else { return d }

        let seen = { (name: String) -> Bool in (v.messageCounts[name] ?? 0) > 0 }
        d["vehicle_type"] = v.vehicleTypeName
        d["system_id"] = Int(v.systemID ?? 0)
        d["flight_mode"] = v.modeName
        d["armed"] = v.armed
        if let position = v.position {
            d["position"] = ["latitude_deg": MCPJSON.number(position.latitude), "longitude_deg": MCPJSON.number(position.longitude),
                             "relative_altitude_m": MCPJSON.rounded(v.relativeAltitude, 2), "stale": v.positionStale] as [String: Any]
        } else {
            d["position"] = NSNull()
        }
        if let home = v.home {
            d["home"] = ["latitude_deg": MCPJSON.number(home.latitude), "longitude_deg": MCPJSON.number(home.longitude),
                         "altitude_msl_m": MCPJSON.rounded(v.homeAltitudeMSL, 2)] as [String: Any]
        } else {
            d["home"] = NSNull()
        }
        d["altitude_msl_m"] = seen("VFR_HUD") ? MCPJSON.rounded(v.altitudeMSL, 2) : NSNull()
        if v.isSub { d["depth_m"] = MCPJSON.rounded(v.depth, 2) }
        d["speeds"] = seen("VFR_HUD") ? ["groundspeed_m_s": MCPJSON.rounded(v.groundspeed, 2), "airspeed_m_s": MCPJSON.rounded(v.airspeed, 2),
                                         "climb_rate_m_s": MCPJSON.rounded(v.climbRate, 2), "throttle_pct": v.throttle] as [String: Any] : NSNull()
        d["attitude"] = seen("ATTITUDE") ? ["roll_deg": MCPJSON.rounded(v.roll, 1), "pitch_deg": MCPJSON.rounded(v.pitch, 1),
                                            "yaw_deg": MCPJSON.rounded(v.yaw, 1), "stale": v.attitudeStale] as [String: Any] : NSNull()
        d["battery"] = [
            "voltage_v": v.batteryVoltage > 0 ? MCPJSON.rounded(v.batteryVoltage, 2) : NSNull(),
            "current_a": seen("SYS_STATUS") ? MCPJSON.rounded(v.batteryCurrent, 2) : NSNull(),
            "remaining_pct": v.batteryRemaining >= 0 ? v.batteryRemaining as Any : NSNull(),
            "consumed_mah": MCPJSON.value(v.batteryConsumedMah),
            "cell_voltages_v": v.cellVoltages.map { MCPJSON.rounded($0, 3) },
        ] as [String: Any]
        d["gps"] = seen("GPS_RAW_INT") ? ["fix_type": Int(v.gpsFixType), "fix_name": v.gpsFixName, "satellites": Int(v.satellites),
                                          "hdop": MCPJSON.rounded(v.hdop, 2)] as [String: Any] : NSNull()
        if seen("EKF_STATUS_REPORT") {
            let e = v.ekfVariances
            d["ekf"] = ["flags": Int(v.ekfFlags), "velocity_variance": MCPJSON.rounded(e[0], 3), "horizontal_position_variance": MCPJSON.rounded(e[1], 3),
                        "vertical_position_variance": MCPJSON.rounded(e[2], 3), "compass_variance": MCPJSON.rounded(e[3], 3),
                        "terrain_variance": MCPJSON.rounded(e[4], 3)] as [String: Any]
        } else {
            d["ekf"] = NSNull()
        }
        d["radio"] = [
            "rssi_raw": MCPJSON.value(v.radioRSSI), "remote_rssi_raw": MCPJSON.value(v.radioRemoteRSSI),
            "link_quality_pct": MCPJSON.rounded(linkQualityPct, 0), "packets_received": stats.packetsReceived,
            "packets_lost": stats.packetsLost, "using_backup_link": backupStatus == .inUse,
        ] as [String: Any]
        d["vibration_m_s2"] = seen("VIBRATION") ? v.vibration.map { MCPJSON.rounded($0, 2) } as Any : NSNull()
        d["current_waypoint"] = v.currentWaypoint
        d["distance_to_waypoint_m"] = MCPJSON.rounded(v.waypointDistance, 1)
        d["banner_warning"] = MCPJSON.value(v.warning)

        // MAV_SYS_STATUS_SENSOR bits (MAVLink common.xml).
        let names: [(UInt32, String)] = [(0x01, "gyro"), (0x02, "accelerometer"), (0x04, "compass"), (0x08, "barometer"),
                                         (0x20, "gps"), (0x10000, "rc_receiver"), (0x100000, "geofence"), (0x200000, "ahrs"),
                                         (0x1000000, "logging"), (0x2000000, "battery"), (0x10000000, "prearm_check")]
        let bad = v.sensorsPresent & v.sensorsEnabled & ~v.sensorsHealthy
        let prearmKnown = v.sensorsPresent & v.sensorsEnabled & 0x10000000 != 0
        d["prearm"] = [
            "check_healthy": prearmKnown ? (bad & 0x10000000 == 0) as Any : NSNull(),
            "unhealthy_sensors": seen("SYS_STATUS") ? names.filter { bad & $0.0 != 0 }.map { $0.1 } as Any : NSNull(),
            "recent_messages": v.messages.filter { $0.text.hasPrefix("PreArm") && now.timeIntervalSince($0.date) < 120 }
                .prefix(10).map { $0.text },
        ] as [String: Any]
        return d
    }

    func claudeMessages() -> ClaudeMessageList {
        ClaudeMessageList(vehicleConnected: claudeVehicleConnected,
                          messages: vehicle.messages.map { .init(date: $0.date, severity: $0.severity.label, text: $0.text) })
    }

    func claudeParameters() -> ClaudeParameterList {
        let download: String
        var expected: Int?
        switch params.downloadState {
        case .idle: download = "none"
        case .downloading(_, let total): download = "downloading"; expected = total
        case .complete(let total): download = "complete"; expected = total
        case .failed(_, let total): download = "incomplete"; expected = total
        }
        // After a disconnect or during a replay the store still holds the previous vehicle's values.
        return ClaudeParameterList(values: params.params, documentation: params.metadata, download: download, expected: expected,
                                   fromConnectedVehicle: claudeVehicleConnected && params.isAttached, firmware: params.firmware)
    }

    func claudeMission(_ type: MissionType) -> ClaudeMission {
        let vehicleType = mission.vehicleType
        return ClaudeMission(items: mission.items(type).map { .init(command: MissionCommandCatalog.name($0.command, vehicleType: vehicleType), item: $0) },
                             knownToMatchVehicle: claudeVehicleConnected && mission.matchesVehicle(type),
                             transferRunning: mission.busy != nil, vehicleConnected: claudeVehicleConnected,
                             currentWaypoint: vehicle.currentWaypoint)
    }

    func claudeHistory() -> ClaudeHistory {
        var series: [ClaudeHistory.Series] = []
        for def in TelemetryCatalogue.quickChoices {
            let samples = history.samples(for: def.id)
            if samples.isEmpty { continue }
            series.append(.init(id: def.id, label: def.label, unit: def.unit, times: samples.map { $0.time }, values: samples.map { $0.value }))
        }
        return ClaudeHistory(series: series, windowSeconds: TelemetryHistory.windowSeconds, paused: history.paused,
                             vehicleConnected: claudeVehicleConnected)
    }

    func claudeCheckReport() -> String {
        AgentReportExporter.markdown(vehicle: vehicle, params: params, history: history)
    }
}
