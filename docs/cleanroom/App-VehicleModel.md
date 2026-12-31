# B-6/B2: App/Vehicle/VehicleModel.swift

Role: the single-vehicle telemetry model. `LinkManager` feeds it every decoded packet (`handle`), calls `tick` about once a second, and
the UI observes it. It decides which heartbeat source *is* the vehicle, turns MAVLink messages into display values, detects stale or
implausible data, and derives the warning banner. Pure logic plus `@Published` state; no I/O except reading the wall clock.

Public sources: `common.xml` message definitions (HEARTBEAT, ATTITUDE, VFR_HUD, GLOBAL_POSITION_INT, GPS_RAW_INT, SYS_STATUS,
SCALED_PRESSURE2, NAV_CONTROLLER_OUTPUT, MISSION_CURRENT, MISSION_ITEM_REACHED, HOME_POSITION, RC_CHANNELS, SERVO_OUTPUT_RAW,
BATTERY_STATUS, ADSB_VEHICLE, STATUSTEXT, RADIO_STATUS, VIBRATION, MAG_CAL_PROGRESS, MAG_CAL_REPORT, ESC_TELEMETRY_1_TO_4 and _5_TO_8,
EKF_STATUS_REPORT), `MAV_SYS_STATUS_SENSOR`, `GPS_FIX_TYPE`, `MAV_SEVERITY`, `MAV_MODE_FLAG`; ArduPilot docs for mode numbers (the
mode-name tables live in [ArduPilotConstants.md](ArduPilotConstants.md): `ArduPilotModes.name(customMode:vehicleType:)`, `MAVType.firmware`).
Clock: this component reads `Date()` itself (it is *not* a pure `now`-driven state machine); only `tick(now:)` takes the time as a parameter.

## 1. Public interface

All members are internal to the app module and used by **App** (UI, `LinkManager`, `AgentReportExporter`, `SpeechAlerts`, `ManualControl`,
`CalibrationStore`, `MissionStore` callers) and by the **harness** (`testing/harness/Sources`). Keep every name, type and default.
`@Published private(set)` means the UI and harness read it; only `VehicleModel` writes it.

```
struct StatusMessage: Identifiable {                 // App, harness
    let id: UUID                                     // fresh UUID per message (default value in the declaration)
    let date: Date
    let severity: MAVSeverity
    let text: String
    // memberwise init(date:severity:text:)
}

final class VehicleModel: ObservableObject {
    let fast: FastTelemetry

    // identity / heartbeat
    @Published private(set) var systemID: UInt8?            // nil until a vehicle heartbeat was accepted
    @Published private(set) var componentID: UInt8          // 1
    @Published private(set) var vehicleType: UInt8          // 0  (MAV_TYPE)
    @Published private(set) var autopilot: UInt8            // 0  (MAV_AUTOPILOT)
    @Published private(set) var armed: Bool                 // false
    @Published private(set) var customMode: UInt32          // 0
    @Published private(set) var systemStatus: UInt8         // 0  (MAV_STATE)
    private(set) var lastHeartbeat: Date?                   // NOT @Published
    @Published private(set) var heartbeatAlive: Bool        // false

    // forwarders to `fast` (read-only, same names and types as the FastTelemetry properties)
    var roll: Double; var pitch: Double; var yaw: Double
    var airspeed: Double; var groundspeed: Double; var heading: Double
    var throttle: Int; var altitudeMSL: Double; var climbRate: Double
    var latitude: Double?; var longitude: Double?; var relativeAltitude: Double
    var vibration: [Double]; var clipping: [UInt32]
    var trail: [GeoPoint]
    var rcChannels: [UInt16]; var rcChannelCount: Int; var servoOutputs: [UInt16]
    var escs: [ESCInfo]; var escCount: Int
    var position: GeoPoint?

    // GPS_RAW_INT
    @Published private(set) var gpsFixType: UInt8           // 0
    @Published private(set) var satellites: UInt8           // 0
    @Published private(set) var hdop: Double                // 0

    // SYS_STATUS
    @Published private(set) var batteryVoltage: Double      // 0, volts
    @Published private(set) var batteryCurrent: Double      // 0, amps
    @Published private(set) var batteryRemaining: Int       // -1, percent, -1 = unknown
    @Published private(set) var sensorsPresent: UInt32      // 0
    @Published private(set) var sensorsEnabled: UInt32      // 0
    @Published private(set) var sensorsHealthy: UInt32      // 0

    // NAV_CONTROLLER_OUTPUT / MISSION_CURRENT / MISSION_ITEM_REACHED
    @Published private(set) var waypointDistance: Double    // 0, metres
    @Published private(set) var currentWaypoint: Int        // 0
    @Published private(set) var lastReachedWaypoint: Int?   // nil

    // EKF_STATUS_REPORT
    @Published private(set) var ekfFlags: UInt16            // 0
    @Published private(set) var ekfVariances: [Double]      // [0,0,0,0,0] = velocity, pos horiz, pos vert, compass, terrain alt

    // RADIO_STATUS
    @Published private(set) var radioRSSI: Int?             // nil
    @Published private(set) var radioRemoteRSSI: Int?       // nil

    // ArduSub
    @Published private(set) var waterTemperature: Double?   // nil, degC
    @Published private(set) var leakDetected: Bool          // false

    // STATUSTEXT
    @Published private(set) var messages: [StatusMessage]   // newest first, at most maxMessages
    @Published private(set) var messageSequence: Int        // monotonic count of published messages
    private(set) var messageCounts: [String: Int]           // NOT @Published; per message name
    static let messagesPublishInterval: TimeInterval        // 0.5
    static let maxMessages: Int                             // 300   (also read by UI/harness as VehicleModel.maxMessages)

    // HOME_POSITION
    @Published private(set) var homeLatitude: Double?       // nil
    @Published private(set) var homeLongitude: Double?      // nil
    @Published private(set) var homeAltitudeMSL: Double     // 0, metres
    var home: GeoPoint? { get }                             // both home coordinates present

    // MAG_CAL_*
    @Published private(set) var magCalProgress: [UInt8: UInt8]            // compass id -> percent
    @Published private(set) var magCalReports: [UInt8: MAV.MagCalReport]  // compass id -> last report

    // diagnostics
    @Published private(set) var heartbeatSources: [String: String]       // "sys/comp" -> "<TYPE>, autopilot <n>"

    // ESC telemetry
    struct ESCInfo: Equatable { var rpm: Int; var temperature: Int; var voltage: Double; var current: Double }   // all 0
    // BATTERY_STATUS (battery id 0)
    @Published private(set) var batteryConsumedMah: Int?    // nil
    @Published private(set) var cellVoltages: [Double]      // []

    // ADS-B
    struct Traffic: Equatable { var callsign: String; var position: GeoPoint; var altitude: Double; var heading: Double; var speed: Double; var lastSeen: Date }
    @Published private(set) var traffic: [UInt32: Traffic]  // keyed by ICAO address
    static let trafficTimeout: TimeInterval                 // 60
    static let maxTraffic: Int                              // 300

    // staleness and warnings
    static let maxTrail: Int                                // 3000
    static let heartbeatTimeout: TimeInterval               // 5
    static let attitudeTimeout: TimeInterval                // 3
    @Published private(set) var positionStale: Bool         // false
    @Published private(set) var attitudeStale: Bool         // false
    @Published private(set) var warning: String?            // nil
    @Published private(set) var warningCritical: Bool       // false
    static let alertWords: [String]

    // derived
    var isSub: Bool { get }
    var depth: Double { get }
    var modeName: String { get }
    var vehicleTypeName: String { get }
    var gpsFixName: String { get }

    // static helpers
    static func plausibleAngle(_ v: Float) -> Bool
    static func plausible(_ v: Float, _ limit: Float) -> Bool
    static func isVehicleAutopilot(_ hb: MAV.Heartbeat) -> Bool
    static func wrap360(_ deg: Double) -> Double

    // operations
    init()                                                  // implicit
    @discardableResult func handle(_ packet: MAVLinkPacket) -> Bool
    func handleRadio(_ packet: MAVLinkPacket)
    func replay(_ packet: MAVLinkPacket)
    func tick(now: Date = Date())
    func flushMessages(force: Bool)
    func reset()
    func clearTrail()
    func clearLeak()
    func resetMagCal()
}
```
Used from `MAVLinkKit` (public API, specified elsewhere): `MAV.*` message structs, `MAVLinkPacket` (`messageID`, `name`, `systemID`,
`componentID`, `decode(_:)`), `MAVType` / `MAVType.firmware`, `MAVAutopilot.invalid`, `MAVModeFlag.safetyArmed`, `MAVSeverity`, `MAVString.decode`,
`ArduPilotModes`, `GeoPoint`, `Geo.distance`.
`@Published` assignments fire even for equal values, so every `@Published` field that changes at message rate must be assigned **only when the new
value differs** (BUG-037 rounds 2 and 3: otherwise 10 Hz packets redraw every view that observes the vehicle). This is a requirement for all
`@Published` fields below, in particular the identity, GPS, battery, sensor, EKF, home, radio, waypoint and water-temperature fields.

## 2. Behaviour

### 2.1 Vehicle lock (which source is "the vehicle")
`handle` is called for every packet from every source on the link (the FC, the GCS echo, gimbals, cameras, OSDs, companion computers, radios).

1. Every HEARTBEAT, from any source, is first recorded in `heartbeatSources`: key `"<sysid>/<compid>"`, value `"<MAV_TYPE name>, autopilot <n>"`
   where the type name is the enum case name of `MAVType`, or `"type <n>"` for an unknown number (for Diagnostics). Written only on change.
2. A heartbeat is a **vehicle autopilot** (`isVehicleAutopilot`) iff its type is not GCS (6), its autopilot is not `MAV_AUTOPILOT_INVALID` (8), and its type maps to a
   known firmware family (`MAVType.firmware != .other`). Other heartbeats do nothing more (return false). Reason (HUD freeze fix;
   vehicle lock only on real autopilot heartbeats): ArduPilot forwards heartbeats of gimbals/OSDs/companions with autopilot GENERIC and locking onto one froze the HUD.
3. Lock rule for an autopilot heartbeat from (sys, comp):
   - if no vehicle is locked, or the locked vehicle's heartbeat is not alive (`heartbeatAlive == false`), the source becomes the vehicle;
   - or, if the heartbeat comes from component 1 of the *same* system id as the locked vehicle while the lock is on another component, switch to component 1
     (prefer the flight controller, MAV_COMP_ID_AUTOPILOT1);
   - otherwise the heartbeat is ignored (return false).
   `systemID` / `componentID` are set on locking.
4. Return value of `handle` (true = "new vehicle, request data streams now"): true when the heartbeat locked a source that differs from the previous lock
   (different sysid or compid) **or** when the lock was taken while the link was not alive (first heartbeat, or first after a dropout/reset/reboot). False otherwise
   and for every non-heartbeat packet.
5. For the locked source: set `lastHeartbeat` to now and `heartbeatAlive` true **before** updating arm/mode (reason, review 2: an arm or disarm that happened during
   a dropout must still be announced by observers that require `heartbeatAlive`). Then update `vehicleType`, `autopilot`, `armed` (= `base_mode` has bit 128, `MAVModeFlag.safetyArmed`),
   `customMode`, `systemStatus` (only when changed).
6. All other message kinds below (except ADSB_VEHICLE, STATUSTEXT, RADIO_STATUS) are ignored unless sysid and compid equal the locked ones. Before any lock they are ignored.
7. `heartbeatAlive` is cleared by `tick` (2.3), not by `handle`.

Display names:
- `modeName`: `"—"` (em dash U+2014) when `systemID` is nil, else `ArduPilotModes.name(customMode:vehicleType:)`.
- `vehicleTypeName`: `"Type <n>"` for an unknown MAV_TYPE number; otherwise by firmware family `ArduCopter`, `ArduPlane`, `ArduRover`, `ArduSub`, `AntennaTracker`, and for
  `.other` the string form of the `MAVType` case.
- `isSub`: the type's firmware family is `.sub`. `depth`: for a submarine `-relativeAltitude` (ArduSub reports altitude relative to the surface, negative below), else 0.
- `gpsFixName`: 0 "No GPS", 1 "No Fix", 2 "2D Fix", 3 "3D Fix", 4 "3D DGPS", 5 "RTK Float", 6 "RTK Fixed", 7 "Static", 8 "PPP", else "Fix <n>".

### 2.2 Message handling (locked vehicle unless stated)
Units are SI after conversion; angles in degrees.

| Message | Mapping and validity |
|---|---|
| ATTITUDE (30) | roll, pitch, yaw radians to degrees. **BUG-003**: if any of the three is non-finite or has magnitude above 4 pi (12.566 rad) the whole message is dropped (HUD kept the last good attitude, the attitude clock is *not* refreshed, so the watchdog reports NO ATTITUDE DATA); reason: NaN/inf attitudes trapped the HUD drawing. Valid: refresh the attitude clock, set `roll`, `pitch`, `yaw`; `yaw` normalised to 0..<360 (`wrap360`: truncating remainder 360, negative results get +360). Roll/pitch are not wrapped. |
| VFR_HUD (74) | **BUG-003**, per field, keep the previous value when invalid: airspeed, groundspeed accept finite with magnitude <= 1000; alt (MSL, m) finite <= 100 000; climb finite <= 1000. `heading` (degrees, int16 as received) and `throttle` (percent) are taken as is. |
| GLOBAL_POSITION_INT (33) | lat/lon in 1e-7 degrees. **BUG-004** (map crashed on out-of-range coordinates): the position is accepted only if it is not exactly (0, 0) (means no fix) and |lat| <= 900 000 000 and |lon| <= 1 800 000 000 (compare as 64-bit; the int32 minimum must not trap); accepted: store `latitude`/`longitude`, record the time for staleness (**BUG-015**), and append to `trail` when the trail is empty or the distance to its last point exceeds 1 m (great-circle, `Geo.distance`); the trail keeps the newest 3000 points (`maxTrail`, oldest dropped). `relative_alt` (mm) is accepted when |value| <= 100 000 000 (+-100 km) and stored as metres (the position and altitude checks are independent). |
| GPS_RAW_INT (24) | `gpsFixType` = fix_type; `satellites` = satellites_visible, **255 (unknown) shown as 0**; `hdop` = eph / 100, **65535 (unknown) shown as 99.99**. |
| SYS_STATUS (1) | `batteryVoltage` = voltage_battery / 1000 V, **65535 (unknown) shown as 0**; `batteryCurrent` = current_battery / 100 A, **negative (unknown, -1) shown as 0**; `batteryRemaining` = battery_remaining as is (-1 unknown); the three `onboard_control_sensors_*` bitmasks (present, enabled, health) into `sensorsPresent/Enabled/Healthy`. |
| SCALED_PRESSURE2 (137) | `waterTemperature` = temperature (cdegC) / 100 (ArduSub's external water sensor). |
| NAV_CONTROLLER_OUTPUT (62) | `waypointDistance` = wp_dist (metres). |
| MISSION_CURRENT (42) | `currentWaypoint` = seq. |
| MISSION_ITEM_REACHED (46) | `lastReachedWaypoint` = seq. |
| EKF_STATUS_REPORT (193) | `ekfFlags` = flags; `ekfVariances` = [velocity_variance, pos_horiz_variance, pos_vert_variance, compass_variance, terrain_alt_variance]. |
| HOME_POSITION (242) | Accepted only if |latitude| <= 900 000 000 and |longitude| <= 1 800 000 000 (**BUG-004**); `homeLatitude/Longitude` = value / 1e7, `homeAltitudeMSL` = altitude (mm) / 1000. (0, 0) is accepted here. `home` is non-nil when both coordinates are set. |
| RC_CHANNELS (65) | `rcChannels` = chan1_raw ... chan18_raw (18 entries); `rcChannelCount` = chancount. Assigned only when changed. |
| SERVO_OUTPUT_RAW (36) | Only `port == 0`; `servoOutputs` = servo1_raw ... servo16_raw (16 entries). Only when changed. |
| ESC_TELEMETRY_1_TO_4 (11030) / _5_TO_8 (11031) | Update motors 1-4 / 5-8: rpm, temperature (degC), voltage = centivolts / 100 V, current = centiamps / 100 A. `escs` is replaced only when any value changed (ESCs repeat identical frames); `escCount` = max(previous, 4 or 8) (never decreases except on `reset`). |
| BATTERY_STATUS (147) | Battery `id == 0` only. `batteryConsumedMah` = current_consumed when >= 0 else nil. `cellVoltages` = `voltages` followed by `voltages_ext`, dropping entries equal to 0, 65535 or 65534, each / 1000 V. |
| MAG_CAL_PROGRESS (191) | `magCalProgress[compass_id]` = completion_pct. |
| MAG_CAL_REPORT (192) | `magCalReports[compass_id]` = the message; **BUG-028**: only `cal_status == 4` (MAG_CAL_SUCCESS) sets that compass's progress to 100; a failed compass keeps its last progress, so a failure never shows a full bar. |
| VIBRATION (241) | `vibration` = [vibration_x, y, z]; `clipping` = [clipping_0, 1, 2]. Only when changed. |
| RADIO_STATUS (109) | `handleRadio`: **any source** (radios use their own ids); `radioRSSI` = rssi, `radioRemoteRSSI` = remrssi (raw 0-254, not converted). `handle` does not process it; `LinkManager` calls `handleRadio` for every RADIO_STATUS, and `replay` calls it too. |
| ADSB_VEHICLE (246) | **Any source** (the FC or an external receiver), processed before the locked-source check (and so also before any lock). Accepted only when the position is not (0, 0), |lat| <= 900 000 000, |lon| <= 1 800 000 000 (**BUG-039**), and the ICAO address is already known or fewer than `maxTraffic` (300) aircraft are tracked (**BUG-039**: a flood or a malformed feed must not grow the table without bound). Entry: callsign = `MAVString.decode` of the callsign trimmed of spaces, or the 6-digit upper-case hexadecimal ICAO address (`%06X`) when empty; position = lat/lon / 1e7; altitude = mm / 1000 (m); heading = cdeg / 100; speed = horizontal velocity (cm/s) / 100 (m/s); `lastSeen` = now. |

`messageCounts[packet.name] += 1` for **every** packet (any source, before any filtering), including ones that are then ignored.

### 2.3 `tick(now:)` (called about 1 Hz by the link manager)
1. `flushMessages(force: true)`.
2. `heartbeatAlive` = a heartbeat was accepted less than 5 s (`heartbeatTimeout`) before `now`; false when none was ever received (assign only on change).
3. `attitudeStale` = alive **and** (no attitude was ever accepted or the last valid ATTITUDE is more than 3 s (`attitudeTimeout`) old). The HUD shows "NO ATTITUDE DATA · re-requesting"
   and `LinkManager` re-requests the streams when it sees this. (Heartbeats but no attitude is the frozen-HUD case over narrow links.)
4. `positionStale` (**BUG-015**): a position is known and (the GPS fix type is below 2, or no valid position arrived in the last 3 s). The map greys the vehicle; the apply-altitude action is disabled.
5. Update the warning banner (2.5).
6. Remove ADS-B aircraft not seen for 60 s (`trafficTimeout`) (publish only if something was removed).

### 2.4 STATUSTEXT
From the locked vehicle, **or from anyone while no vehicle is locked** (so boot messages are not lost), and from any component of the locked system id.
- MAVLink 2 chunking: message `id` != 0 means chunked; chunks sharing the id are concatenated in arrival order; the message is complete when a chunk's text field contains a NUL
  byte, or when `chunk_seq` reaches 20 (safety cap); incomplete messages produce no entry yet. `id == 0` is a complete message.
- The text is decoded with `MAVString.decode` (NUL-terminated, UTF-8-tolerant). Severity = `MAVSeverity(rawValue:)`, default `.info`.
- Leak detection (ArduSub): a text containing "leak" (case-insensitive): if it also contains "clear" set `leakDetected` false, else true. `clearLeak()` sets it false.
- Every complete message is inserted at the front of an internal pending buffer (newest first; capped at `maxMessages` = 300, oldest dropped) and counted. **BUG-037 round 3**:
  the published `messages` array is updated by `flushMessages` at most every 0.5 s (`messagesPublishInterval`): the first message after a quiet spell is published at once, further ones of a burst are published
  by the next tick (<= about 1 s). `flushMessages(force:)` does nothing when nothing is pending, or when not forced and less than 0.5 s passed since the last publish. Publishing prepends the pending messages to
  `messages`, trims to 300, and adds the number of newly published messages to `messageSequence` (monotonic, keeps counting past the 300 cap so the badge counts correctly; reason GUI-2).
  `StatusMessage.date` = receive time.
- Warning candidate: a message with severity <= WARNING (0-4: emergency, alert, critical, error, warning) whose lower-cased text contains any of `alertWords`
  = ["failsafe", "fence", "ekf", "battery", "crash", "leak", "terrain", "vibration", "gps glitch"] becomes the "last alert" (text, time) and the banner is recomputed at once (BUG-008).

### 2.5 Warning banner (BUG-008: critical conditions were only a line in the Messages tab)
One banner for the most important current problem, shown even with speech off:
1. If a last alert exists and is younger than 15 s: `warning` = the alert text **upper-cased**, `warningCritical` = true.
2. Else, if a vehicle is locked, the heartbeat is alive and 0 <= `batteryRemaining` <= 20: critical when <= 10. Text exactly `"BATTERY CRITICAL <n>%"` (<= 10) or `"BATTERY LOW <n>%"` (11...20).
3. Else `warning` = nil, `warningCritical` = false.
Evaluated on every `tick` and when an alert arrives; assign only on change.

### 2.6 `reset()` (Disconnect, new link, replay start)
Flush pending STATUSTEXT first (forced; speech is muted around resets, BUG-025, so a burst's tail cannot be spoken as if from the next link). Then clear: `systemID` (nil), `heartbeatAlive`, `lastHeartbeat`, lat/lon (nil),
`messageCounts`, `messageSequence` (0) and its pending counter, partial STATUSTEXT chunks, home coordinates, `trail`, `rcChannelCount` (0), mag-cal progress and reports, `lastReachedWaypoint`, the attitude clock, `attitudeStale`,
`heartbeatSources`, `traffic`. **BUG-012** (a stale ARMED/mode/attitude/battery after Disconnect looked live): also reset `armed` false, `customMode` 0, roll/pitch/yaw, groundspeed/airspeed/climbRate/relativeAltitude to 0,
`batteryVoltage`/`batteryCurrent` 0, `batteryRemaining` -1, `gpsFixType` and `satellites` 0, the position clock, `positionStale` false, `warning` nil, `warningCritical` false, the last alert, `leakDetected` false, `waterTemperature` nil.
`messages` (the history) is **not** cleared by `reset`; `componentID`, `vehicleType`, `autopilot`, `systemStatus`, `hdop`, the other fast fields (heading, throttle, MSL altitude, vibration, servo, ESC), `ekf*`, `sensors*`, radio RSSI, waypoint fields are left as they are.
`clearTrail()` empties the trail. `resetMagCal()` empties both mag-cal dictionaries.

### 2.7 Replay
`replay(packet)` = `handle(packet)` followed by `handleRadio(packet)` for RADIO_STATUS packets (the replay has no link manager to route radio packets). Same lock rules as live.

### 2.8 Threading and cost
Main thread only. `handle` is called up to several hundred times a second (BUG-037): it must do no allocation beyond the decoded message and the changed-only assignments above; ESC, RC, servo, vibration and
statistics must not republish when unchanged.

## 3. Tests that pin it

- No MAVLinkKit unit tests (app layer). All checks run in the harness (compiles the real `App/Vehicle` code) and the Catalyst UI tests.
- Harness scenario keys (`testing/scenarios/run.py`): `connect`, `connect_udp_listen`, `connect_udp_connect`, `arm_disarm`, `mode_change`, `mode_change_mid_mission`, `link_loss`, `link_loss_udp`, `tcp_drop`,
  `stale_after_disconnect` (BUG-012), `nan_values`, `inf_values`, `huge_values` (BUG-003), `bad_latlon` (BUG-004), `gps_loss` (BUG-015), `malformed`, `dup_reorder`, `reorder`,
  `second_vehicle`, `other_gcs`, `compid_switch` (lock rules), `battery_failsafe` (BUG-008), `statustext_flood`, `nc_statustext_burst` (BUG-037 round 3), `high_rate`, `esc_telemetry`, `compass_cal`, `compass_cal_fail` (BUG-028),
  `fence_breach`, `long_session`, `replay`, `blackout`, `lossy_link`, `lossy_link_corrupt`, `nc_4g_stall`, `probe:fuzz_pipeline`, `probe:fuzz_pipeline_skip_known`, `probe:hud_label_nan`, `probe:hud_label_huge`, `probe:elrs_backpack_json`
  (no trap on any input), SITL `sitl_smoke`, `sitl_arm`, `sitl_mode_change`, `sitl_reboot`, `sitl_rover_setup_params`, `sitl_sub_setup_params`.
- Catalyst UI (`testing/sim/UITests`): `test_B5_noHeartbeatBannerOnSilence`, `test_BUG001_tcpDropHidesBanner`, `test_Z1_BUG003_nanAttitudeDoesNotCrash`, `test_Z2_BUG004_badLatLonDoesNotCrash`,
  `test_BUG008_criticalBatteryVisible`, `test_ADSB_trafficShownOnMap`, `test_Z7_adsbOutOfRangeCoordinate`, `test_perf_adsbFlood` (BUG-039), `test_perf_highRateAndFlood`, `test_B4_escTelemetryInStatus`,
  `test_A2_B6_diagnostics` (heartbeat sources, counts), `test_SS5_leakBanner`, `test_P10_stalePositionDisablesApplyAltitude` (BUG-015).
