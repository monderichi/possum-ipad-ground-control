# B-6/B2: App/Vehicle/CalibrationStore.swift

Role: drives the flight-controller calibrations and tests that the Setup screens offer: 6-position accelerometer calibration (with the vehicle-initiated
position handshake), level, gyro, barometer, airspeed, fixed-yaw compass, onboard compass calibration, motor test and pre-arm checks. It builds the
MAVLink commands and tracks the state the screens show. It does not own a link: all commands go through `CommandCenter` (`sendOnce` for commands that must not be repeated, `command` for ones that may be retried).

Public sources: `common.xml` `MAV_CMD_PREFLIGHT_CALIBRATION` (241), `MAV_CMD_ACCELCAL_VEHICLE_POS` (42429, ArduPilot dialect) with `ACCELCAL_VEHICLE_POS`
(LEVEL 1, LEFT 2, RIGHT 3, NOSEDOWN 4, NOSEUP 5, BACK 6, SUCCESS 16777215, FAILED 16777216), `MAV_CMD_DO_START_MAG_CAL` (42424), `MAV_CMD_DO_ACCEPT_MAG_CAL` (42425),
`MAV_CMD_DO_CANCEL_MAG_CAL` (42426), `MAV_CMD_FIXED_MAG_CAL_YAW` (42006), `MAV_CMD_DO_MOTOR_TEST` (209), `MAV_CMD_RUN_PREARM_CHECKS` (401), `MAG_CAL_STATUS`; ArduPilot wiki "Accelerometer Calibration" and "Compass Calibration" (onboard).
The vehicle drives the accelerometer calibration: after the start command it sends COMMAND_LONG 42429 to the GCS with the wanted position in param1, the GCS answers with the same command (param1 = position) once the user placed the vehicle.

## 1. Public interface

```
enum AccelCalCmd {                                            // App
    static let preflightCalibration: UInt16                   // 241
    static let vehiclePos: UInt16                             // 42429
    static let success: UInt32                                // 16_777_215
    static let failed: UInt32                                 // 16_777_216
}

final class CalibrationStore: ObservableObject {              // App (LinkManager owns `calibration`; Setup views); harness (via LinkManager)
    enum AccelState: Equatable {
        case idle
        case starting
        case place(position: UInt32)
        case success
        case failed
    }
    @Published private(set) var accel: AccelState             // .idle
    @Published private(set) var compassRunning: Bool          // false
    weak var commands: CommandCenter?                         // set by LinkManager
    weak var vehicle: VehicleModel?                           // set by LinkManager
    var blockedReason: () -> String?                          // { nil }; non-nil while a log/demo replay is active
    static func positionName(_ p: UInt32) -> String
    static func positionHelp(_ p: UInt32) -> String
    static func magStatus(_ s: UInt8) -> String
    static func motorLetter(_ motor: Int) -> String
    func startAccel()
    func tick()                                               // called about 4 Hz by LinkManager
    func confirmPosition()
    func noteStatusText(_ text: String)                       // called by LinkManager for every STATUSTEXT
    func calibrateLevel()
    func resetAccel()
    func calibrateGyro()
    func calibrateBaro()
    func calibrateAirspeed()
    func calibrateFixedYaw(heading: Float)
    func handle(_ cmd: MAV.CommandLong)                       // COMMAND_LONGs sent by the vehicle to the GCS
    func startCompass()
    func acceptCompass()
    func cancelCompass()
    func motorTest(motor: Int, throttle: Float, duration: Float, count: Int = 0)
    func runPrearmChecks()
}

enum SensorBits {                                             // App (SetupView)
    static let names: [(bit: Int, name: String)]              // see 2.7
}
```
`CommandCenter` (separate component, not specified here) offers `sendOnce(_ command: UInt16, params: [Float], label: String)` (one COMMAND_LONG, no retry, no ACK-driven resend),
`command(_ command: UInt16, params: [Float], label: String)` (retried until ACK or time-out, result text shown in the UI) and `var lastResult: String?`. Param arrays are param1, param2, ... in order; a missing tail is 0.

## 2. Behaviour

### 2.1 Accelerometer calibration state machine
States: `.idle` -> `.starting` -> `.place(position)` (repeatedly) -> `.success` | `.failed`; `resetAccel()` returns to `.idle` from anywhere.
- `startAccel()`: refused (no state change, no command) when `blockedReason()` returns non-nil (FA-02: no calibration from a replay or the demo). Otherwise state `.starting`, remember the start time, set the start-attempt counter to 1, and
  `sendOnce(241, [0, 0, 0, 0, 1, 0, 0], "Accelerometer calibration")` (param5 = 1 means full 6-axis accelerometer calibration).
  **BUG-021**: the start is sent **once** (a repeat would restart a running calibration).
- `tick()` (about 4 Hz): while `.starting` and more than 5 s passed since the last start send: ArduPilot requests position 1 every second once started, so silence for 5 s means the start was lost.
  If 3 attempts were already sent, set `.failed`, and set `commands.lastResult` to `"Accelerometer calibration: no answer from the vehicle"`. Otherwise count the attempt, restart the 5 s clock and
  `sendOnce(241, [0,0,0,0,1,0,0], "Accelerometer calibration (resent)")`. (3 sends in total, then fail, i.e. about 15 s.) No effect in any other state.
- `handle(cmd)` (COMMAND_LONG from the vehicle): only command 42429 matters, everything else is ignored. **BUG-009** (a NaN, negative or huge float converted with a trapping integer conversion crashed the app):
  param1 must be exactly representable as `UInt32` (finite, integral, in range); otherwise ignore the packet. Then:
  - 16777215 -> `.success`, forget the last confirm; 16777216 -> `.failed`, forget the last confirm.
  - 1...6 -> position request. **BUG-021** (a lost confirm stalled the calibration on lossy links): if the state is already `.place(p)` for the same p, the user confirmed p earlier, and that confirm is more than 2 s old,
    resend it with `sendOnce(42429, [Float(p)], "<positionName(p)> done (resent)")` and restart the confirm clock. Then set state `.place(position: p)` (assign only on change).
  - any other value (0, 7...) -> ignored.
- `confirmPosition()`: only in `.place(p)`: remember (p, now) as the last confirm and `sendOnce(42429, [Float(p)], "<positionName(p)> done")`.
- `noteStatusText(text)` (**BUG-021**: the final COMMAND_LONG can be lost): only while `.starting` or `.place`: lower-cased text containing "calibration successful" -> `.success`; containing "calibration failed" -> `.failed`; both forget the last confirm.
- `calibrateLevel()`: `sendOnce(241, [0,0,0,0,2,0,0], "Level calibration")` (param5 = 2: level horizon / AHRS trim). Not blocked by `blockedReason` and does not change `accel`.

### 2.2 Other one-shot calibrations (all `sendOnce`, command 241, not blocked by replay)
| Function | params | label |
|---|---|---|
| `calibrateGyro` | [1,0,0,0,0,0,0] (param1 = 1 gyro) | "Gyro calibration" |
| `calibrateBaro` | [0,0,1,0,0,0,0] (param3 = 1 ground pressure) | "Barometer calibration" |
| `calibrateAirspeed` | [0,0,1,0,0,0,0] (ArduPilot zeros airspeed inside the ground-pressure calibration) | "Airspeed calibration" |

`calibrateFixedYaw(heading:)`: `command(42006, [heading, 0, 0, 0], "Large-vehicle compass calibration")` (param1 = true heading in degrees, param2 = compass mask 0 = all, param3/param4 = lat/lon 0 = vehicle position).

### 2.3 Onboard compass calibration
- `startCompass()`: refused when `blockedReason()` is non-nil. Else `vehicle?.resetMagCal()`, `compassRunning = true`, `command(42424, [0, 1, 1, 0, 0], "Compass calibration")` (mask 0 = all compasses, retry on failure, autosave, no delay, no auto-reboot).
- `acceptCompass()`: `command(42425, [0], "Accept compass calibration")`; `compassRunning = false`.
- `cancelCompass()`: `command(42426, [0], "Cancel compass calibration")`; `compassRunning = false`.
- Progress and reports arrive as MAG_CAL_PROGRESS / MAG_CAL_REPORT into `VehicleModel` (see [App-VehicleModel.md](App-VehicleModel.md)); this store does not read them.
- `magStatus(s)` text: 0 "Not started", 1 "Waiting to start", 2 "Step 1: rotate", 3 "Step 2: rotate", 4 "Success", 5 "Failed", 6 "Bad orientation", 7 "Bad radius", else "Status <s>".

### 2.4 Motor test and pre-arm
- `motorTest(motor:throttle:duration:count:)`: `motor` is the 1-based test-order index (A = 1). `command(209, [Float(motor), 0, throttle, duration, Float(count), 0], label)` where param2 = 0 (throttle type: percent),
  label `"Motor test, all <count> in sequence"` when `count > 1`, else `"Motor <letter> test"`.
- `motorLetter(m)`: "A"..."L" for 1...12, else the decimal number.
- `runPrearmChecks()`: `command(401, [], "Pre-arm check")`.

### 2.5 Position texts (exact)
`positionName`: 1 "Level", 2 "On its LEFT side", 3 "On its RIGHT side", 4 "Nose DOWN", 5 "Nose UP", 6 "On its BACK (upside down)", else "Position <p>".
`positionHelp`: 1 "Place the vehicle level on a flat surface.", 2 "Roll the vehicle so its left side faces down.", 3 "Roll the vehicle so its right side faces down.", 4 "Point the nose straight down.",
5 "Point the nose straight up.", 6 "Turn the vehicle upside down.", else "" (empty).

### 2.6 Why `sendOnce`
`PREFLIGHT_CALIBRATION` and the position reply are not idempotent from the vehicle's point of view (a repeat of the start restarts the calibration); retries are decided here (the 5 s start timer, the 2 s confirm timer), never by the command layer.

### 2.7 `SensorBits.names` (MAV_SYS_STATUS_SENSOR bit number -> label, in this order)
0 "Gyro", 1 "Accelerometer", 2 "Compass", 3 "Barometer", 4 "Airspeed", 5 "GPS", 6 "Optical flow", 7 "Vision position", 8 "Laser position", 10 "Rate control", 11 "Attitude stabilisation", 12 "Yaw position",
13 "Altitude control", 14 "XY position control", 15 "Motor outputs", 16 "RC receiver", 17 "Gyro 2", 18 "Accelerometer 2", 19 "Compass 2", 20 "Geofence", 21 "AHRS", 22 "Terrain", 23 "Reverse motor", 24 "Logging",
25 "Battery", 26 "Proximity", 27 "Satcom", 28 "Pre-arm check", 29 "Obstacle avoidance", 30 "Propulsion". (Bit 9, "ground truth", is intentionally absent.)

## 3. Tests that pin it

- No MAVLinkKit unit tests. Harness scenario keys: `accel_cal`, `accel_cal_fail`, `accel_cal_lossy`, `accel_cal_lossy_retap` (BUG-021), `accelcal_live_nan`, `probe:accelcal_nan`, `probe:accelcal_neg`, `probe:accelcal_huge` (BUG-009),
  `compass_cal`, `compass_cal_fail` (BUG-028), `motor_test`, `prearm_check`, `probe:fuzz_pipeline`; SITL `sitl_accel_probe`, `sitl_prearm_check`.
- Catalyst UI: `test_D1_prearmButton`, `test_D6_motorTestLockouts`, `test_SC16_everySetupPage_copter`.
