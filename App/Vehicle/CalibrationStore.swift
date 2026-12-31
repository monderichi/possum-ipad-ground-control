// Clean-room reimplementation from docs/cleanroom/App-CalibrationStore.md and public sources (common.xml MAV_CMD_PREFLIGHT_CALIBRATION / MAV_CMD_ACCELCAL_VEHICLE_POS / MAV_CMD_DO_START_MAG_CAL / MAV_CMD_DO_MOTOR_TEST, mavlink.io, ArduPilot wiki accelerometer and compass calibration pages); see docs/CLEANROOM_LOG.md

import Foundation
import Combine
import MAVLinkKit

enum AccelCalCmd {
    static let preflightCalibration: UInt16 = 241
    static let vehiclePos: UInt16 = 42429
    static let success: UInt32 = 16_777_215
    static let failed: UInt32 = 16_777_216
}

final class CalibrationStore: ObservableObject {
    enum AccelState: Equatable {
        case idle
        case starting
        case place(position: UInt32)
        case success
        case failed
    }

    @Published private(set) var accel: AccelState = .idle
    @Published private(set) var compassRunning: Bool = false
    weak var commands: CommandCenter?
    weak var vehicle: VehicleModel?
    var blockedReason: () -> String? = { nil }

    private var startTime: TimeInterval = 0
    private var startAttempts: Int = 0
    private var lastConfirmPosition: UInt32?
    private var lastConfirmTime: TimeInterval = 0

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // MARK: texts

    static func positionName(_ p: UInt32) -> String {
        switch p {
        case 1: return "Level"
        case 2: return "On its LEFT side"
        case 3: return "On its RIGHT side"
        case 4: return "Nose DOWN"
        case 5: return "Nose UP"
        case 6: return "On its BACK (upside down)"
        default: return "Position \(p)"
        }
    }

    static func positionHelp(_ p: UInt32) -> String {
        switch p {
        case 1: return "Place the vehicle level on a flat surface."
        case 2: return "Roll the vehicle so its left side faces down."
        case 3: return "Roll the vehicle so its right side faces down."
        case 4: return "Point the nose straight down."
        case 5: return "Point the nose straight up."
        case 6: return "Turn the vehicle upside down."
        default: return ""
        }
    }

    static func magStatus(_ s: UInt8) -> String {
        switch s {
        case 0: return "Not started"
        case 1: return "Waiting to start"
        case 2: return "Step 1: rotate"
        case 3: return "Step 2: rotate"
        case 4: return "Success"
        case 5: return "Failed"
        case 6: return "Bad orientation"
        case 7: return "Bad radius"
        default: return "Status \(s)"
        }
    }

    static func motorLetter(_ motor: Int) -> String {
        if motor >= 1 && motor <= 12 {
            let letters = Array("ABCDEFGHIJKL")
            return String(letters[motor - 1])
        }
        return String(motor)
    }

    // MARK: accelerometer

    func startAccel() {
        if blockedReason() != nil { return }
        accel = .starting
        startTime = now
        startAttempts = 1
        commands?.sendOnce(AccelCalCmd.preflightCalibration, params: [0, 0, 0, 0, 1, 0, 0], label: "Accelerometer calibration")
    }

    func tick() {
        guard accel == .starting else { return }
        if now - startTime <= 5 { return }
        if startAttempts >= 3 {
            accel = .failed
            commands?.lastResult = "Accelerometer calibration: no answer from the vehicle"
        } else {
            startAttempts += 1
            startTime = now
            commands?.sendOnce(AccelCalCmd.preflightCalibration, params: [0, 0, 0, 0, 1, 0, 0], label: "Accelerometer calibration (resent)")
        }
    }

    func confirmPosition() {
        guard case .place(let p) = accel else { return }
        lastConfirmPosition = p
        lastConfirmTime = now
        commands?.sendOnce(AccelCalCmd.vehiclePos, params: [Float(p)], label: "\(CalibrationStore.positionName(p)) done")
    }

    func noteStatusText(_ text: String) {
        var active = false
        if accel == .starting { active = true }
        if case .place = accel { active = true }
        if !active { return }
        let lower = text.lowercased()
        if lower.contains("calibration successful") {
            accel = .success
            lastConfirmPosition = nil
        } else if lower.contains("calibration failed") {
            accel = .failed
            lastConfirmPosition = nil
        }
    }

    func calibrateLevel() {
        commands?.sendOnce(AccelCalCmd.preflightCalibration, params: [0, 0, 0, 0, 2, 0, 0], label: "Level calibration")
    }

    func resetAccel() {
        accel = .idle
        lastConfirmPosition = nil
    }

    func calibrateGyro() {
        commands?.sendOnce(AccelCalCmd.preflightCalibration, params: [1, 0, 0, 0, 0, 0, 0], label: "Gyro calibration")
    }

    func calibrateBaro() {
        commands?.sendOnce(AccelCalCmd.preflightCalibration, params: [0, 0, 1, 0, 0, 0, 0], label: "Barometer calibration")
    }

    func calibrateAirspeed() {
        commands?.sendOnce(AccelCalCmd.preflightCalibration, params: [0, 0, 1, 0, 0, 0, 0], label: "Airspeed calibration")
    }

    func calibrateFixedYaw(heading: Float) {
        commands?.command(42006, params: [heading, 0, 0, 0], label: "Large-vehicle compass calibration")
    }

    func handle(_ cmd: MAV.CommandLong) {
        guard cmd.command == AccelCalCmd.vehiclePos else { return }
        guard let value = UInt32(exactly: cmd.param1) else { return }
        if value == AccelCalCmd.success {
            accel = .success
            lastConfirmPosition = nil
            return
        }
        if value == AccelCalCmd.failed {
            accel = .failed
            lastConfirmPosition = nil
            return
        }
        guard value >= 1 && value <= 6 else { return }
        if case .place(let current) = accel, current == value,
           let confirmed = lastConfirmPosition, confirmed == value,
           now - lastConfirmTime > 2 {
            lastConfirmTime = now
            commands?.sendOnce(AccelCalCmd.vehiclePos, params: [Float(value)],
                               label: "\(CalibrationStore.positionName(value)) done (resent)")
        }
        let target = AccelState.place(position: value)
        if accel != target { accel = target }
    }

    // MARK: compass

    func startCompass() {
        if blockedReason() != nil { return }
        vehicle?.resetMagCal()
        compassRunning = true
        commands?.command(42424, params: [0, 1, 1, 0, 0], label: "Compass calibration")
    }

    func acceptCompass() {
        commands?.command(42425, params: [0], label: "Accept compass calibration")
        compassRunning = false
    }

    func cancelCompass() {
        commands?.command(42426, params: [0], label: "Cancel compass calibration")
        compassRunning = false
    }

    // MARK: motor test, pre-arm

    func motorTest(motor: Int, throttle: Float, duration: Float, count: Int = 0) {
        let label: String
        if count > 1 {
            label = "Motor test, all \(count) in sequence"
        } else {
            label = "Motor \(CalibrationStore.motorLetter(motor)) test"
        }
        // Once, never repeated: with only the ACK lost, a second try would spin the motor again.
        commands?.sendOnce(209, params: [Float(motor), 0, throttle, duration, Float(count), 0], label: label, answerWithin: 4)
    }

    func runPrearmChecks() {
        commands?.command(401, params: [], label: "Pre-arm check")
    }
}

enum SensorBits {
    static let names: [(bit: Int, name: String)] = [
        (0, "Gyro"), (1, "Accelerometer"), (2, "Compass"), (3, "Barometer"), (4, "Airspeed"),
        (5, "GPS"), (6, "Optical flow"), (7, "Vision position"), (8, "Laser position"),
        (10, "Rate control"), (11, "Attitude stabilisation"), (12, "Yaw position"),
        (13, "Altitude control"), (14, "XY position control"), (15, "Motor outputs"), (16, "RC receiver"),
        (17, "Gyro 2"), (18, "Accelerometer 2"), (19, "Compass 2"), (20, "Geofence"), (21, "AHRS"),
        (22, "Terrain"), (23, "Reverse motor"), (24, "Logging"), (25, "Battery"), (26, "Proximity"),
        (27, "Satcom"), (28, "Pre-arm check"), (29, "Obstacle avoidance"), (30, "Propulsion")
    ]
}
