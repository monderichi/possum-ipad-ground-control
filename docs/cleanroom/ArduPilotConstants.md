# B-5: ArduPilotConstants (MAVLink enums used by the app, ArduPilot mode tables)

File: `Packages/MAVLinkKit/Sources/MAVLinkKit/ArduPilotConstants.swift`.

Public sources for every number below: the MAVLink XML (`minimal.xml` MAV_TYPE, MAV_AUTOPILOT, MAV_MODE_FLAG,
MAV_STATE; `common.xml` MAV_SEVERITY, MAV_CMD, MAV_RESULT, MAV_DATA_STREAM; `ardupilotmega.xml` COPTER_MODE,
PLANE_MODE, ROVER_MODE, SUB_MODE, TRACKER_MODE) at the commit pinned in [Messages.md](Messages.md) §2, or
upstream github.com/mavlink/mavlink, plus the ArduPilot parameter documentation for `FLTMODE1`/`MODE1` (Copter, Plane,
Rover, Sub), which lists the mode numbers with the display names used below. Only the values the app uses are present;
do not add cases (adding a `MAVType` case changes which vehicles get a mode table).

## 1. Public interface (all *App*; tests use `MAVType`, `MAVAutopilot`, `MAVSeverity`, `MAVCmd`, `MAVResult`, `ArduPilotModes.name`)

```
public enum MAVType: UInt8 {
    case generic = 0, fixedWing = 1, quadrotor = 2, coaxial = 3, helicopter = 4, antennaTracker = 5, gcs = 6
    case airship = 7, freeBalloon = 8, rocket = 9, groundRover = 10, surfaceBoat = 11, submarine = 12
    case hexarotor = 13, octorotor = 14, tricopter = 15, flappingWing = 16, kite = 17, onboardController = 18
    case vtolTailsitterDuorotor = 19, vtolTailsitterQuadrotor = 20, vtolTiltrotor = 21, vtolFixedrotor = 22
    case vtolTailsitter = 23, vtolTiltwing = 24, vtolReserved5 = 25, gimbal = 26, adsb = 27, parafoil = 28
    case dodecarotor = 29, camera = 30, chargingStation = 31, flarm = 32, servo = 33, odid = 34
    case decarotor = 35, battery = 36, parachute = 37, log = 38, osd = 39, imu = 40, gps = 41, winch = 42

    public enum Firmware { case copter, plane, rover, sub, tracker, other }
    public var firmware: Firmware { get }
}

public enum MAVAutopilot {
    public static let generic: UInt8          // 0
    public static let ardupilotmega: UInt8    // 3
    public static let invalid: UInt8          // 8
}

public enum MAVModeFlag {
    public static let customModeEnabled: UInt8   // 1
    public static let safetyArmed: UInt8         // 128
}

public enum MAVState: UInt8 {
    case uninit = 0, boot, calibrating, standby, active, critical, emergency, poweroff, flightTermination
}

public enum MAVSeverity: UInt8, CaseIterable {
    case emergency = 0, alert, critical, error, warning, notice, info, debug
    public var label: String { get }
}

public enum MAVCmd {
    public static let componentArmDisarm: UInt16       // 400
    public static let setMessageInterval: UInt16       // 511
    public static let requestMessage: UInt16           // 512
    public static let preflightCalibration: UInt16     // 241
    public static let preflightRebootShutdown: UInt16  // 246
    public static let doSetMode: UInt16                // 176
}

public enum MAVResult: UInt8 {
    case accepted = 0, temporarilyRejected, denied, unsupported, failed, inProgress, cancelled
}

public enum MAVDataStream: UInt8, CaseIterable {
    case all = 0, rawSensors = 1, extendedStatus = 2, rcChannels = 3, rawController = 4
    case position = 6, extra1 = 10, extra2 = 11, extra3 = 12
}

public enum ArduPilotModes {
    public static let copter: [UInt32: String]
    public static let plane: [UInt32: String]
    public static let rover: [UInt32: String]
    public static let sub: [UInt32: String]
    public static let tracker: [UInt32: String]
    public static func table(for type: MAVType?) -> [UInt32: String]
    public static func guided(for vehicleType: UInt8) -> UInt32?
    public static func quickModes(for vehicleType: UInt8) -> [UInt32]
    public static func name(customMode: UInt32, vehicleType: UInt8) -> String
}
```
The case lists and raw values above are the specification (they are MAVLink enum values). `MAVResult.cancelled` = 6
(upstream `MAV_RESULT_CANCELLED`). `MAVType` 22–24 carry the upstream mavlink/mavlink names (`VTOL_FIXEDROTOR`,
`VTOL_TAILSITTER`, `VTOL_TILTWING`); the ArduPilot fork still calls them `VTOL_RESERVED2…4`, same values.
`MAVDataStream` is the deprecated `MAV_DATA_STREAM` enum (still how ArduPilot's `SRn_*` stream rates are requested).

## 2. Behaviour

### 2.1 `MAVType.firmware` (which ArduPilot firmware family a heartbeat `type` belongs to)
| Firmware | MAVType cases |
|---|---|
| `.copter` | quadrotor, coaxial, helicopter, hexarotor, octorotor, tricopter, dodecarotor, decarotor |
| `.plane` | fixedWing, vtolTailsitterDuorotor, vtolTailsitterQuadrotor, vtolTiltrotor, vtolFixedrotor, vtolTailsitter, vtolTiltwing, vtolReserved5 |
| `.rover` | groundRover, surfaceBoat |
| `.sub` | submarine |
| `.tracker` | antennaTracker |
| `.other` | everything else |

### 2.2 `MAVSeverity.label`
`EMERGENCY, ALERT, CRITICAL, ERROR, WARNING, NOTICE, INFO, DEBUG` for raw values 0…7 (upper case, exact).

### 2.3 Mode tables (custom_mode → display name; exact strings, the UI and tests show them)
- **copter**: 0 Stabilize, 1 Acro, 2 AltHold, 3 Auto, 4 Guided, 5 Loiter, 6 RTL, 7 Circle, 9 Land, 11 Drift, 13 Sport,
  14 Flip, 15 AutoTune, 16 PosHold, 17 Brake, 18 Throw, 19 Avoid_ADSB, 20 Guided_NoGPS, 21 Smart_RTL, 22 FlowHold,
  23 Follow, 24 ZigZag, 25 SystemID, 26 Heli_Autorotate, 27 Auto RTL, 28 Turtle. (No 29.)
- **plane**: 0 Manual, 1 Circle, 2 Stabilize, 3 Training, 4 Acro, 5 FBWA, 6 FBWB, 7 Cruise, 8 Autotune, 10 Auto, 11 RTL,
  12 Loiter, 13 Takeoff, 14 Avoid_ADSB, 15 Guided, 17 QStabilize, 18 QHover, 19 QLoiter, 20 QLand, 21 QRTL,
  22 QAutotune, 23 QAcro, 24 Thermal, 25 Loiter to QLand, 26 Autoland. (No 16.)
- **rover**: 0 Manual, 1 Acro, 3 Steering, 4 Hold, 5 Loiter, 6 Follow, 7 Simple, 8 Dock, 9 Circle, 10 Auto, 11 RTL,
  12 SmartRTL, 15 Guided. (No 16.)
- **sub**: 0 Stabilize, 1 Acro, 2 Depth Hold, 3 Auto, 4 Guided, 7 Circle, 9 Surface, 16 PosHold, 19 Manual,
  20 Motor Detect, 21 SurfTrak.
- **tracker**: 0 Manual, 1 Stop, 2 Scan, 3 Servo Test, 4 Guided, 10 Auto, 16 Initialising.

### 2.4 Functions
- `table(for:)`: the table of the type's firmware (copter/plane/rover/sub/tracker); empty for `.other` or `nil`.
- `guided(for vehicleType:)` (raw heartbeat type): copter and sub → 4; plane and rover → 15; anything else (incl. an
  unknown raw value) → nil.
- `quickModes(for vehicleType:)` (the one-tap mode buttons of the Actions tab, a project UI decision, in this order):
  copter `[5, 2, 6, 9, 3, 4, 17, 0]` (Loiter, AltHold, RTL, Land, Auto, Guided, Brake, Stabilize); plane
  `[11, 12, 10, 5, 15, 0]`; rover `[4, 11, 10, 15, 0]`; sub `[2, 0, 19, 16]`; others `[]`.
- `name(customMode:vehicleType:)`: the table entry for the vehicle's firmware, else `"Mode <n>"` (decimal), e.g.
  `"Mode 99"`. Unknown vehicle types always give `"Mode <n>"`.

## 3. Tests that pin it

- Unit: `CoreTests.testModeNames` (5/quad → "Loiter", 10/fixed wing → "Auto", 4/ground rover → "Hold", 99/type 2 →
  "Mode 99"), `CoreTests.testSenderSequenceWrapsAndUsesGCSIdentity` (gcs = 6, invalid = 8), all `CommandTests` /
  `BreakTestRegressionTests.test_BUG002_*` (MAVCmd and MAVResult values).
- Harness: `mode_change`, `mode_change_mid_mission`, `guided_takeoff`, `fly_here`, `arm_disarm`, `reject_arm`,
  `prearm_check`, `manual_control_rover`, `manual_control_sub`, `manual_control_copter`, `second_vehicle`,
  `compid_switch`, `statustext_flood` (severity labels), `probe:fltmode_ch0`, `probe:fltmode_picker_negative`.
- SITL: `sitl_mode_change`, `sitl_arm`, `sitl_auto`, `sitl_rover_manual`, `sitl_sub_manual`, `sitl_rover_setup_params`,
  `sitl_sub_setup_params`.
- Catalyst UI: `test_Z3_BUG005_flightModesWithChannelDisabled`, `test_SC16_everySetupPage_copter`,
  `test_SR2_everySetupPage_rover`, `test_SS7_everySetupPage_sub`, `test_SR5_roverControlTab`.
