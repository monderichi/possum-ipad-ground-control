# B-3: MissionProtocol (MissionSession, MissionItem, WPL 110 files, Geo, SurveyGrid)

File: `Packages/MAVLinkKit/Sources/MAVLinkKit/MissionProtocol.swift`.

Public sources: mavlink.io "Mission Protocol" (download: MISSION_REQUEST_LIST → MISSION_COUNT → MISSION_REQUEST_INT(seq)
→ MISSION_ITEM_INT … → MISSION_ACK; upload: MISSION_COUNT → vehicle MISSION_REQUEST_INT/MISSION_REQUEST(seq) →
MISSION_ITEM_INT … → vehicle MISSION_ACK; `mission_type` 0 mission, 1 fence, 2 rally; MAV_MISSION_RESULT values;
MISSION_CLEAR_ALL; MISSION_SET_CURRENT), mavlink.io "File Formats → Mission Plain-Text File Format" (`QGC WPL 110`),
ArduPilot docs "Mission Commands", "MAVLink mission protocol in ArduPilot" (item 0 of a mission is HOME; fences as
MAV_CMD_NAV_FENCE_POLYGON_VERTEX_* / CIRCLE_* items with param1 = vertex count / radius; rally points
MAV_CMD_NAV_RALLY_POINT), `common.xml` MAV_CMD / MAV_FRAME values. Geometry: standard great-circle formulas
(haversine, initial bearing), WGS-84 equatorial radius, shoelace area. SITL (ArduCopter 4.7.3) is the oracle for the
upload edge cases.

## 1. Public interface

```
public enum MissionType: UInt8, CaseIterable {                        // App, tests
    case mission = 0, fence = 1, rally = 2
    public var label: String { get }
}

public enum MAVFrame {                                                // App, harness, tests
    public static let global: UInt8                // 0
    public static let globalRelativeAlt: UInt8     // 3
    public static let globalTerrainAlt: UInt8      // 10
}

public enum MissionCmd {                                              // App, harness, tests
    public static let waypoint: UInt16             // 16
    public static let loiterUnlim: UInt16          // 17
    public static let loiterTurns: UInt16          // 18
    public static let loiterTime: UInt16           // 19
    public static let returnToLaunch: UInt16       // 20
    public static let land: UInt16                 // 21
    public static let takeoff: UInt16              // 22
    public static let splineWaypoint: UInt16       // 82
    public static let doJump: UInt16               // 177
    public static let doChangeSpeed: UInt16        // 178
    public static let doSetCamTriggDist: UInt16    // 206
    public static let fencePolygonInclusion: UInt16  // 5001
    public static let fencePolygonExclusion: UInt16  // 5002
    public static let fenceCircleInclusion: UInt16   // 5003
    public static let fenceCircleExclusion: UInt16   // 5004
    public static let rallyPoint: UInt16             // 5100
    public static func hasLocation(_ cmd: UInt16) -> Bool
}

public struct MissionItem: Equatable {                                // App, harness, tests
    public var seq: UInt16
    public var frame: UInt8
    public var command: UInt16
    public var current: UInt8
    public var autocontinue: UInt8
    public var param1: Float
    public var param2: Float
    public var param3: Float
    public var param4: Float
    public var x: Int32                // latitude × 1e7
    public var y: Int32                // longitude × 1e7
    public var z: Float                // altitude, metres, meaning per frame
    public var missionType: UInt8
    public init(seq: UInt16 = 0, frame: UInt8 = MAVFrame.globalRelativeAlt, command: UInt16 = MissionCmd.waypoint,
                current: UInt8 = 0, autocontinue: UInt8 = 1, param1: Float = 0, param2: Float = 0, param3: Float = 0,
                param4: Float = 0, latitude: Double = 0, longitude: Double = 0, altitude: Float = 0,
                missionType: MissionType = .mission)
    public var latitude: Double { get set }
    public var longitude: Double { get set }
    public var hasLocation: Bool { get }
    public static func e7(_ degrees: Double) -> Int32
    public static func isValidCoordinate(latitude: Double, longitude: Double) -> Bool
    public init(_ m: MAV.MissionItemInt)
    public init(_ m: MAV.MissionItem)
    public func message(targetSystem: UInt8, targetComponent: UInt8) -> MAV.MissionItemInt
}

public enum MAVMissionResult {                                        // App
    public static func text(_ r: UInt8) -> String
}

public final class MissionSession {                                   // App (MissionStore), tests
    public struct Config {
        public var timeout: TimeInterval   // 1.5
        public var retries: Int            // 5
        public init()
        public static var narrowLink: Config { get }    // timeout 3, retries 15
    }
    public enum Event: Equatable {
        case progress(type: MissionType, done: Int, total: Int)
        case downloaded(type: MissionType, items: [MissionItem])
        case uploaded(type: MissionType, count: Int)
        case failed(type: MissionType, reason: String)
    }
    public let targetSystem: UInt8
    public let targetComponent: UInt8
    public var config: Config
    public init(targetSystem: UInt8, targetComponent: UInt8 = 1, config: Config = Config())
    public var isBusy: Bool { get }
    public func startDownload(_ type: MissionType, now: TimeInterval) -> [MAVLinkMessage]
    public func startUpload(_ type: MissionType, items: [MissionItem], now: TimeInterval) -> [MAVLinkMessage]
    public func clearAll(_ type: MissionType) -> [MAVLinkMessage]
    public func setCurrent(_ seq: UInt16) -> [MAVLinkMessage]
    public func cancel()
    public func handle(_ packet: MAVLinkPacket, now: TimeInterval) -> (messages: [MAVLinkMessage], events: [Event])
    public func tick(now: TimeInterval) -> (messages: [MAVLinkMessage], events: [Event])
    static func sameItem(_ a: MissionItem, _ b: MissionItem, type: MissionType = .mission) -> Bool   // internal-only
}

public enum WaypointFile {                                            // App, harness, tests
    public static let header: String               // "QGC WPL 110"
    public static func format(_ items: [MissionItem]) -> String
    public enum ParseError: Error, Equatable {
        case notWaypointFile
        case badLine(Int)
        case tooManyItems(Int)
    }
    public static let maxItems: Int                // 10_000
    public static func parse(_ text: String) throws -> [MissionItem]
}

public struct GeoPoint: Equatable, Hashable {                         // App, harness, tests
    public var latitude: Double
    public var longitude: Double
    public init(latitude: Double, longitude: Double)
}

public enum Geo {                                                     // App, harness, tests
    public static let earthRadius: Double          // 6_378_137.0
    public static func distance(_ a: GeoPoint, _ b: GeoPoint) -> Double
    public static func bearing(_ a: GeoPoint, _ b: GeoPoint) -> Double
    public static func toLocal(_ p: GeoPoint, origin: GeoPoint) -> (x: Double, y: Double)
    public static func fromLocal(x: Double, y: Double, origin: GeoPoint) -> GeoPoint
    public static func area(_ polygon: [GeoPoint]) -> Double
}

public enum SurveyGrid {                                              // App, harness, tests
    public struct Options: Equatable {
        public var spacing: Double     // 20  (metres between lines)
        public var angle: Double       // 0   (degrees; 0 = lines run north–south)
        public var overshoot: Double   // 0   (metres added past each end of a line)
        public var altitude: Float     // 50  (used by the caller, not by generate)
        public init()
    }
    public static func generate(polygon: [GeoPoint], options o: Options) -> [GeoPoint]
}
```

## 2. Small types

- `MissionType.label`: "Mission", "Fence", "Rally" (shown in banners: `"<label> transfer failed: <reason>"`).
- `MissionCmd.hasLocation(cmd)` is true exactly for 16, 17, 18, 19, 21, 22, 31, 82, 84, 85, 94, 195, 201, 5001, 5002,
  5003, 5004, 5100 (commands whose x/y are a position drawn on the map; note RTL 20 and DO_* are not).
- `MissionItem`:
  - `e7(deg)` (BUG-007: never trap on bad input): non-finite → 0; otherwise deg × 1e7 rounded (halves away from zero)
    and clamped to the Int32 range.
  - `isValidCoordinate`: both finite, |lat| ≤ 90, |lon| ≤ 180.
  - Memberwise init stores `x = e7(latitude)`, `y = e7(longitude)`, `z = altitude`, `missionType = type.rawValue`.
  - `latitude`/`longitude`: get = x (y) / 1e7; set = `e7(newValue)`.
  - `hasLocation` (instance) ⇔ `hasLocation(command)` and (x ≠ 0 or y ≠ 0).
  - `init(MAV.MissionItemInt)`: copies every field 1:1.
  - `init(MAV.MissionItem)` (legacy float item): copies the fields; for location commands x/y are degrees →
    `e7(Double(x))`, `e7(Double(y))`; for other commands x/y are param5/param6 raw values → non-finite becomes 0,
    otherwise rounded to an integer and clamped to Int32 (no scaling; DO_JUMP x = 5 stays 5).
  - `message(targetSystem:targetComponent:)`: MISSION_ITEM_INT with every field of the item and the given target.
  - Equality: memberwise.
- `MAVMissionResult.text(r)` (exact): 0 "Accepted", 1 "Error", 2 "Unsupported frame", 3 "Unsupported command",
  4 "No space (too many items)", 5 "Invalid parameter", 6…12 "Invalid parameter <r − 5>" (i.e. 1…7), 13 "Invalid
  sequence", 14 "Denied", 15 "Cancelled", else "Result <r>".

## 3. MissionSession (pure state machine)

The caller supplies `now`, sends every returned message to the vehicle, feeds **every mission-protocol packet** from it
into `handle` (MISSION_COUNT, MISSION_ITEM(_INT), MISSION_REQUEST(_INT), MISSION_ACK; other packets are ignored), and
calls `tick` periodically. One transfer at a time.

### 3.1 States
`idle`; `waitCount(type)`; `downloading(type, count, next, items)`; `uploading(type, items, lastRequested?)`;
`verifyCount(type, items)`; `verifyItems(type, items, next)`. Plus: time of last activity, and an attempt counter.
`isBusy` ⇔ not idle. In every non-idle state only packets whose `mission_type` equals the transfer's type count.
Built messages: list request = MISSION_REQUEST_LIST(target, type); request = MISSION_REQUEST_INT(seq, target, type);
count = MISSION_COUNT(n, target, type); ack = MISSION_ACK(target, result 0 ACCEPTED, type).

### 3.2 Starting
- `startDownload(type, now)`: → waitCount; last activity = now; attempts 0; returns `[list request]`.
- `startUpload(type, items, now)`: renumbers a copy of the items: `seq` = position, `missionType` = type, `current` = 1
  for position 0 of a **mission** (home), 0 otherwise; → uploading (nothing requested yet); last activity = now;
  attempts 0; returns `[count(n)]`. For `.mission` the caller puts HOME at position 0 (ArduPilot convention).
- `clearAll(type)` → `[MISSION_CLEAR_ALL(target, type)]`; `setCurrent(seq)` → `[MISSION_SET_CURRENT(seq, target)]`;
  neither changes state. `cancel()` → idle (no message, no event).

### 3.3 Download
- waitCount + MISSION_COUNT(c): last activity = now, attempts 0. c = 0 → idle, send `ack`, emit `.downloaded(type, [])`.
  Else → downloading(count c, next 0); send request(0); emit `.progress(type, done: 0, total: c)`.
- downloading + MISSION_ITEM_INT, or legacy MISSION_ITEM converted with §2's init, whose `seq` == next (others are
  ignored): append; last activity = now; attempts 0. All received → idle, send `ack`, emit `.downloaded(type, items)`.
  Else next + 1, send request(next + 1), emit `.progress(type, done: items so far, total: c)`.

### 3.4 Upload
In `uploading`, packets are handled like this:
- MISSION_REQUEST_INT or legacy MISSION_REQUEST for seq s:
  - s ≥ n → idle, emit `.failed(type, "Vehicle asked for item <s> of <n>")`.
  - else last activity = now, attempts 0, lastRequested = s; send item s as MISSION_ITEM_INT (also for a legacy
    request); emit `.progress(type, done: s + 1, total: n)`.
- MISSION_ACK:
  - 0 ACCEPTED → idle, emit `.uploaded(type, count: n)`.
  - 13 INVALID_SEQUENCE → last activity = now (attempts **not** reset), nothing else: ArduPilot answers a duplicate
    (resent) item with INVALID_SEQUENCE but keeps the upload open and re-requests what it wants (BUG-033, seen with
    ArduCopter 4.7.3 SITL at 30 % loss).
  - 1 ERROR while the last requested item is the final one (s == n − 1) → **start verification** (§3.5): our resend of
    the final item probably reached a vehicle that had already stored everything and whose ACCEPTED was lost;
    ArduPilot does not re-ACK, it answers ERROR (BUG-033).
  - anything else → idle, emit `.failed(type, MAVMissionResult.text(result))`.
- Any other packet → ignored.

### 3.5 Verification after a possibly lost final ACK (BUG-033 and reviews 1–5, `testing/FIX_LOG.md`)
Starting it: → verifyCount; last activity = now; attempts 0; send `list request`; no event.
In **verifyCount**:
- A request (INT or legacy) for seq s < n → the vehicle is still receiving: resume the upload (→ uploading with
  lastRequested s, last activity = now, attempts 0, send item s, emit `.progress(s + 1, n)`). A request with s ≥ n is
  ignored here.
- MISSION_ACK 0 → idle, `.uploaded(type, n)`. MISSION_ACK 14 DENIED → last activity = now, keep waiting (ArduPilot
  refuses a list request while an upload is still open). Any other ACK → ignored (wait for the count or time out).
- MISSION_COUNT(c):
  - type is mission, c == n and n ≤ 1 → idle, send `ack`, `.uploaded(type, n)` (home-only mission: ArduPilot rewrites
    home itself, nothing to compare).
  - c ≠ n → idle, send `ack`, `.failed(type, "Not confirmed: vehicle has <c> items, expected <n>. Upload again.")`.
  - else → verifyItems starting at item 0 for a **fence**, at item n − 1 for missions and rally; last activity = now;
    attempts 0; send request(first); no event.
  Reasons: missions and rally points are written item by item, so a vehicle that timed out keeps the **old last item**
  with a matching count (review 1) → reading the last item back is enough; ArduPilot keeps the **whole old fence** on a
  timeout (review 2) → every fence item is read back; a single fence circle or rally point must also be read back
  (review 3/4).
In **verifyItems(next)**, on MISSION_ITEM_INT or legacy MISSION_ITEM with seq == next (others ignored):
- if it is not the same item as planned item `next` (below) → idle, send `ack`, `.failed(type, "Not confirmed: the
  vehicle's item <next> differs from the plan. Upload again.")`.
- else if more items follow → next + 1, last activity = now, attempts 0, send request(next + 1).
- else → idle, send `ack`, `.uploaded(type, n)`.
"Same item" (as far as ArduPilot stores it): the commands must be equal. For a mission item whose planned command has
no location, the command alone decides (ArduPilot keeps only the params a command uses). Otherwise latitude and
longitude must each be within 1 unit of 1e-7°; then for fences: circle items (5003/5004) param1 (radius) within ±1 m,
polygon vertices param1 (vertex count) exactly equal, altitude not compared; for missions altitude within ±0.05 m
(stored in cm); for rally within ±1 m (stored in whole metres).
The ACK sent at the end of a read-back closes the vehicle's download transaction (result 0, also after a failure).

### 3.6 `tick(now)`
Nothing unless busy and `now − lastActivity ≥ config.timeout`. Then: last activity = now, attempts += 1, and choose the
resend for the state: waitCount → list request; downloading → request(next); uploading → if attempts > retries **and**
the last requested item is the final one → start verification (§3.5) instead of failing; else the last requested item
again, or the count if nothing was requested yet; verifyCount → list request; verifyItems → request(next).
Then, if attempts > `config.retries` → idle, emit `.failed(type, "No answer from vehicle")` (nothing sent); else send the
resend. Attempts reset on every bit of progress, so retries bound only a dead link (default: 5 retries 1.5 s apart;
`.narrowLink`: 15 × 3 s).

## 4. WaypointFile (QGC WPL 110)

### 4.1 `format(items)`
First line `QGC WPL 110`, then one line per item, every line terminated by `\n`, 12 tab-separated fields:
`index`, `current` (1 on the first line, 0 on the others, regardless of the item), `frame`, `command`, param1…param4
each with `%.8f`, latitude `%.8f`, longitude `%.8f`, altitude (`z`) `%.6f`, `autocontinue`. Index and current come from
the position, not from the item's `seq`/`current`. Number formatting uses `.` as decimal separator regardless of
locale. Desktop GCS tools read this file.

### 4.2 `parse(text)` (throws `ParseError`)
- Split into lines at any newline (`\r\n` is one), trim spaces/tabs, drop empty lines. The first remaining line must
  start with `QGC WPL` (any version suffix), else `notWaypointFile` (also for empty text).
- Each following line, numbered *L* = its position among the non-empty lines (header = 1, first item = 2): split at
  tab, space or comma (no empty columns). Needs ≥ 12 columns; column 3 a `UInt8` (frame), 4 a `UInt16` (command),
  5–8 `Float` (params), 9–10 `Double` (lat, lon), 11 `Float` (alt), 12 a `UInt8` (autocontinue), integers in strict
  decimal (`3.0` is not a valid frame). Columns 1–2 (index, current) are not checked. Any failure → `badLine(L)`.
- BUG-007: any non-finite param/lat/lon/alt, or a location command (`hasLocation`) with an invalid coordinate
  (|lat| > 90 or |lon| > 180) → `badLine(L)`. (`nan` parses as a number, then fails here.)
- BUG-010: if 10 000 items were already accepted and another valid line follows → `tooManyItems(<number of non-empty
  lines after the header>)`.
- Each item: `seq` = its position (0-based), `current` 0, `missionType` mission, other fields from the line.
- Examples: Mission Planner's CRLF file with `-35.36130250` → latitude −35.3613025 (±1e-7); `SERIAL6_BAUD,460` →
  `notWaypointFile`; latitude `95.0` with command 16 → `badLine(2)`; an emoji in a number column → throws.
- Round trip: `parse(format(items))` keeps x, y (exact 1e-7 units), command, params and altitude.

## 5. Geo and SurveyGrid

### 5.1 Geo (R = 6 378 137 m, angles in degrees at the API)
- `distance`: haversine great-circle distance, with the square-root term clamped to ≤ 1 before the arcsine
  (2R·asin(min(1, √h))). (0,0)–(0,1) = 111 319.5 m ± 1.
- `bearing`: initial great-circle bearing a → b in degrees, normalised to [0, 360). (0,0)→(0,1) = 90; back = 270.
- `toLocal(p, origin)`: equirectangular tangent plane: x (east) = Δlon[rad] · R · cos(lat_origin[rad]); y (north) =
  Δlat[rad] · R. `fromLocal` is its exact inverse.
- `area(polygon)`: fewer than 3 points → 0; else project all points with `toLocal` around the **first** point and
  return |shoelace sum| / 2 (m²). A 200 m square ≈ 40 000 m² (±50).

### 5.2 SurveyGrid.generate (lawn-mower pattern; output = turn points, two per line segment, in flight order)
1. Fewer than 3 vertices or `spacing` ≤ 0.5 m → `[]`.
2. Origin = arithmetic mean of the vertices' latitudes and longitudes. Project vertices with `toLocal`.
3. Rotate the projected polygon by `angle` (a = angle in radians, standard counter-clockwise rotation: (x, y) →
   (x·cos a − y·sin a, x·sin a + y·cos a)). Survey lines are the vertical lines x = const of this rotated frame
   (angle 0 → north–south lines; 90 → east–west).
4. Lines at x = minX + spacing/2, then every `spacing`, while x < maxX (min/max over the rotated vertices).
5. Per line: intersect with every polygon edge (vertex i to i+1, wrapping) that straddles x with a half-open rule (one
   end ≤ x and the other > x; edges parallel to the line never count, so no division by zero); y by linear
   interpolation. Sort the ys ascending and pair them (1st–2nd, 3rd–4th, …; an odd leftover is dropped) into inside
   segments (concave shapes give several). Extend each segment by `overshoot` at both ends.
6. Directions alternate per line, counting every line including ones with no segment: the 1st, 3rd, … lines emit their
   segments in ascending order, each from low y to high y; the 2nd, 4th, … emit the segments in reverse order, each from
   high y to low y.
7. Each emitted endpoint is rotated back (inverse rotation) and converted with `fromLocal` around the origin.
- Must not trap for a NaN angle (result then empty or meaningless) and must handle very large outputs (22 km square at
  0.6 m spacing ≈ 74 000 points) in linear time per line.
- Example (pinned): a 200 m × 200 m square, spacing 40 → 10 points; line 1 at x ≈ 20 m going y 0 → 200, line 2 at
  x ≈ 60 m coming back 200 → 0; with angle 90 the lines run east–west (both ends of a line have the same y).

## 6. Tests that pin it

- Unit: `MissionTests.*` — `testUploadNotConfirmedWhenVehicleKeptOldLastItem`, `testFenceUploadNotConfirmedWhenVehicleKeptOldFence`,
  `testSingleFenceCircleAndRadiusChangeAreVerified` (failure reason contains "differs"), `testSingleRallyPointMoveIsVerified`,
  `testUploadToArduPilotLikeVehicleSurvivesLoss` (200 seeded runs at 30 % loss, `.narrowLink`, zero failures),
  `testUploadThenDownloadRoundTripsThroughLossyLink` (home `current` = 1), `testFenceAndRallyUseTheirOwnMissionType`
  (legacy MISSION_REQUEST, fence `current` 0), `testEmptyDownloadAndSilentVehicle` ("No answer from vehicle"),
  `testWaypointFileMissionPlannerFormat`, `testSurveyGridCoversSquare`, `testGeoDistanceAndBearing`;
  `BreakTestRegressionTests.test_BUG007_legacyMissionItemConversionIsSafe`, `test_BUG007_waypointFileRejectsOutOfRangeLatitude`,
  `test_cov_waypointFileRoundTripKeepsPrecision`.
- Harness: `mission_roundtrip`, `auto_mission`, `fence_rally`, `geofence_apply`, `fence_breach`, `large_mission` (700
  items), `mission_no_space` (banner contains "no space"), `mission_oob` (banner contains "vehicle asked for item"),
  `mode_change_mid_mission`, `fly_here`, `bad_latlon`, `lossy_link`, `probe:waypoint_file_nan`,
  `probe:waypoint_file_huge_lat`, `probe:waypoint_file_unicode`, `probe:waypoint_file_huge` (70 000 lines),
  `probe:mission_item_nan_coord`, `probe:survey_nan_angle`, `probe:survey_huge`, `probe:waypoint_editor_lat_300`,
  `probe:nc_mission_alt`; known-bug `probe:nc_bug_mission_alt_other_paths` (NT-04, app layer).
- SITL: `sitl_mission_roundtrip`, `sitl_fence_rally`, `sitl_fence`, `sitl_auto`, `sitl_lossy`, `sitl_lossy_b`, `sitl_lossy_c`.
- Catalyst UI: `test_E3_E4_planEditWriteRead`, `test_E5_saveWaypointsFile`, `test_E6_surveyGrid`, `test_E7_fenceAndRally`,
  `test_Z5_BUG007_editorLatitude300`, `test_D7_fencePage`, `test_G3_flyHereClickHold`, `test_SC6_measure`.
