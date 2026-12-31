// Clean-room reimplementation from public specifications (MAVLink XML minimal.xml / common.xml / ardupilotmega.xml at
// ArduPilot/mavlink commit 288b907c384a892c8519bfe271682424b1e1a3a0 and upstream mavlink/mavlink for MAV_RESULT_CANCELLED
// and the MAV_TYPE 22-24 names; ArduPilot parameter docs FLTMODE1 / MODE1 https://ardupilot.org/copter/docs/parameters.html,
// https://ardupilot.org/plane/docs/parameters.html, https://ardupilot.org/rover/docs/parameters.html,
// https://www.ardusub.com/; docs/cleanroom/ArduPilotConstants.md); see docs/CLEANROOM_LOG.md. Not derived from Mission Planner.

import Foundation

/// MAV_TYPE (minimal.xml).
public enum MAVType: UInt8 {
    case generic = 0, fixedWing = 1, quadrotor = 2, coaxial = 3, helicopter = 4, antennaTracker = 5, gcs = 6
    case airship = 7, freeBalloon = 8, rocket = 9, groundRover = 10, surfaceBoat = 11, submarine = 12
    case hexarotor = 13, octorotor = 14, tricopter = 15, flappingWing = 16, kite = 17, onboardController = 18
    case vtolTailsitterDuorotor = 19, vtolTailsitterQuadrotor = 20, vtolTiltrotor = 21, vtolFixedrotor = 22
    case vtolTailsitter = 23, vtolTiltwing = 24, vtolReserved5 = 25, gimbal = 26, adsb = 27, parafoil = 28
    case dodecarotor = 29, camera = 30, chargingStation = 31, flarm = 32, servo = 33, odid = 34
    case decarotor = 35, battery = 36, parachute = 37, log = 38, osd = 39, imu = 40, gps = 41, winch = 42

    /// The ArduPilot firmware family that reports this vehicle type in its heartbeat.
    public enum Firmware { case copter, plane, rover, sub, tracker, other }

    public var firmware: Firmware {
        switch self {
        case .quadrotor, .coaxial, .helicopter, .hexarotor, .octorotor, .tricopter, .dodecarotor, .decarotor:
            return .copter
        case .fixedWing, .vtolTailsitterDuorotor, .vtolTailsitterQuadrotor, .vtolTiltrotor, .vtolFixedrotor,
             .vtolTailsitter, .vtolTiltwing, .vtolReserved5:
            return .plane
        case .groundRover, .surfaceBoat:
            return .rover
        case .submarine:
            return .sub
        case .antennaTracker:
            return .tracker
        default:
            return .other
        }
    }
}

/// MAV_AUTOPILOT values used by the app (minimal.xml).
public enum MAVAutopilot {
    public static let generic: UInt8 = 0
    public static let ardupilotmega: UInt8 = 3
    public static let invalid: UInt8 = 8
}

/// MAV_MODE_FLAG bits used by the app (minimal.xml).
public enum MAVModeFlag {
    public static let customModeEnabled: UInt8 = 1
    public static let safetyArmed: UInt8 = 128
}

/// MAV_STATE (minimal.xml).
public enum MAVState: UInt8 {
    case uninit = 0, boot, calibrating, standby, active, critical, emergency, poweroff, flightTermination
}

/// MAV_SEVERITY (common.xml).
public enum MAVSeverity: UInt8, CaseIterable {
    case emergency = 0, alert, critical, error, warning, notice, info, debug

    public var label: String {
        switch self {
        case .emergency: return "EMERGENCY"
        case .alert: return "ALERT"
        case .critical: return "CRITICAL"
        case .error: return "ERROR"
        case .warning: return "WARNING"
        case .notice: return "NOTICE"
        case .info: return "INFO"
        case .debug: return "DEBUG"
        }
    }
}

/// MAV_CMD values used by the app (common.xml).
public enum MAVCmd {
    public static let componentArmDisarm: UInt16 = 400
    public static let setMessageInterval: UInt16 = 511
    public static let requestMessage: UInt16 = 512
    public static let preflightCalibration: UInt16 = 241
    public static let preflightRebootShutdown: UInt16 = 246
    public static let doSetMode: UInt16 = 176
}

/// MAV_RESULT (common.xml; CANCELLED = 6 from upstream mavlink/mavlink).
public enum MAVResult: UInt8 {
    case accepted = 0, temporarilyRejected, denied, unsupported, failed, inProgress, cancelled
}

/// MAV_DATA_STREAM (common.xml, deprecated but still used for ArduPilot's stream-rate requests).
public enum MAVDataStream: UInt8, CaseIterable {
    case all = 0, rawSensors = 1, extendedStatus = 2, rcChannels = 3, rawController = 4
    case position = 6, extra1 = 10, extra2 = 11, extra3 = 12
}

/// ArduPilot custom_mode numbers and their display names (ardupilotmega.xml COPTER_MODE / PLANE_MODE / ROVER_MODE /
/// SUB_MODE / TRACKER_MODE; names as in the FLTMODE / MODE parameter documentation).
public enum ArduPilotModes {
    public static let copter: [UInt32: String] = [
        0: "Stabilize", 1: "Acro", 2: "AltHold", 3: "Auto", 4: "Guided", 5: "Loiter", 6: "RTL", 7: "Circle",
        9: "Land", 11: "Drift", 13: "Sport", 14: "Flip", 15: "AutoTune", 16: "PosHold", 17: "Brake", 18: "Throw",
        19: "Avoid_ADSB", 20: "Guided_NoGPS", 21: "Smart_RTL", 22: "FlowHold", 23: "Follow", 24: "ZigZag",
        25: "SystemID", 26: "Heli_Autorotate", 27: "Auto RTL", 28: "Turtle",
    ]

    public static let plane: [UInt32: String] = [
        0: "Manual", 1: "Circle", 2: "Stabilize", 3: "Training", 4: "Acro", 5: "FBWA", 6: "FBWB", 7: "Cruise",
        8: "Autotune", 10: "Auto", 11: "RTL", 12: "Loiter", 13: "Takeoff", 14: "Avoid_ADSB", 15: "Guided",
        17: "QStabilize", 18: "QHover", 19: "QLoiter", 20: "QLand", 21: "QRTL", 22: "QAutotune", 23: "QAcro",
        24: "Thermal", 25: "Loiter to QLand", 26: "Autoland",
    ]

    public static let rover: [UInt32: String] = [
        0: "Manual", 1: "Acro", 3: "Steering", 4: "Hold", 5: "Loiter", 6: "Follow", 7: "Simple", 8: "Dock",
        9: "Circle", 10: "Auto", 11: "RTL", 12: "SmartRTL", 15: "Guided",
    ]

    public static let sub: [UInt32: String] = [
        0: "Stabilize", 1: "Acro", 2: "Depth Hold", 3: "Auto", 4: "Guided", 7: "Circle", 9: "Surface",
        16: "PosHold", 19: "Manual", 20: "Motor Detect", 21: "SurfTrak",
    ]

    public static let tracker: [UInt32: String] = [
        0: "Manual", 1: "Stop", 2: "Scan", 3: "Servo Test", 4: "Guided", 10: "Auto", 16: "Initialising",
    ]

    public static func table(for type: MAVType?) -> [UInt32: String] {
        guard let type else { return [:] }
        switch type.firmware {
        case .copter: return copter
        case .plane: return plane
        case .rover: return rover
        case .sub: return sub
        case .tracker: return tracker
        case .other: return [:]
        }
    }

    /// The custom_mode of the Guided mode for a raw heartbeat type, or nil when the firmware has none known here.
    public static func guided(for vehicleType: UInt8) -> UInt32? {
        switch MAVType(rawValue: vehicleType)?.firmware {
        case .copter?, .sub?: return 4
        case .plane?, .rover?: return 15
        default: return nil
        }
    }

    /// The one-tap mode buttons of the Actions tab, in display order.
    public static func quickModes(for vehicleType: UInt8) -> [UInt32] {
        switch MAVType(rawValue: vehicleType)?.firmware {
        case .copter?: return [5, 2, 6, 9, 3, 4, 17, 0]
        case .plane?: return [11, 12, 10, 5, 15, 0]
        case .rover?: return [4, 11, 10, 15, 0]
        case .sub?: return [2, 0, 19, 16]
        default: return []
        }
    }

    public static func name(customMode: UInt32, vehicleType: UInt8) -> String {
        if let n = table(for: MAVType(rawValue: vehicleType))[customMode] { return n }
        return "Mode \(customMode)"
    }
}
