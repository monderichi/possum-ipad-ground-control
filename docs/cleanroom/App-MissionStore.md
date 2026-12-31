# B-6/B2: App/Vehicle/MissionStore.swift

Role: holds the plan being edited (mission, geofence, rally point lists, survey polygon), applies every edit rule (home item, numbering, altitude limits, size limits, fence grouping), reads/writes `.waypoints` files, and drives
`MissionSession` ([MissionProtocol.md](MissionProtocol.md)) for upload/download, guided "fly here" and "jump to waypoint". Also holds the catalogue of mission commands used by the editor.

Public sources: `common.xml` MAV_CMD (NAV_WAYPOINT 16, NAV_LOITER_TURNS 18, DO_SET_CAM_TRIGG_DIST 206, NAV_FENCE_* 5001...5004, NAV_RALLY_POINT 5100) and MAV_FRAME; mavlink.io "Mission Protocol" (MISSION_ITEM_INT with `current = 2` = guided/"go to" in ArduPilot; MISSION_ACK);
ArduPilot docs "Fence": a polygon vertex's `param1` is the vertex count of its polygon; ArduPilot: mission item 0 is the home location.

## 1. Public interface

```
struct MissionCommandInfo: Decodable, Identifiable, Hashable { // App (PlanView)
    let id: UInt16
    let name: String
    let p: [String]                                            // labels for P1, P2, P3, P4, X (lat), Y (lon), Z (alt); "" = unused
    var title: String { get }                                  // name with "_" -> " ", capitalised (Foundation `capitalized`)
    var usesLocation: Bool { get }                             // p.count == 7 and (p[4] or p[5] non-empty)
    var usesAltitude: Bool { get }                             // p.count == 7 and p[6] non-empty
}

enum MissionCommandCatalog {                                   // App (PlanView)
    static func commands(vehicleType: UInt8) -> [MissionCommandInfo]
    static func info(_ command: UInt16, vehicleType: UInt8) -> MissionCommandInfo?
    static func name(_ command: UInt16, vehicleType: UInt8) -> String
}

final class MissionStore: ObservableObject {                   // App (LinkManager owns `mission`; PlanView, MapCanvas, FlightMapView, ActionsView, LeftSetpointOverlay); harness (Scenarios, Fuzz, Probes)
    @Published var mission: [MissionItem]                      // [] ; index 0 = home; didSet bumps `version`
    @Published var fence: [MissionItem]                        // []
    @Published var rally: [MissionItem]                        // []
    @Published var surveyPolygon: [GeoPoint]                   // [] ; not sent to the vehicle
    @Published private(set) var version: Int                   // 0; +1 per change of any of the four lists
    @Published private(set) var busy: MissionType?             // nil
    @Published private(set) var progress: (done: Int, total: Int)?   // nil
    @Published var banner: String?                             // nil
    @Published var defaultAltitude: Float                      // UserDefaults "plan.defaultAlt", default 50, stored on change
    @Published var defaultFrame: UInt8                         // MAVFrame.globalRelativeAlt
    var send: ((MAVLinkMessage) -> Void)?
    var homeProvider: (() -> GeoPoint?)?
    var vehicleType: UInt8                                     // 2 (MAV_TYPE_QUADROTOR)
    var blockedReason: () -> String?                           // { nil }; non-nil while a log/demo replay is active
    var isAttached: Bool { get }
    var directory: URL { get }                                 // DocumentsStore.shared.missions
    var missionDistance: Double { get }
    static let altitudeRange: ClosedRange<Float>               // -1000...10000
    init()                                                     // implicit
    func attach(systemID: UInt8, componentID: UInt8, vehicleType: UInt8, narrowLink: Bool)
    func detach()
    func read(_ type: MissionType)
    func write(_ type: MissionType)
    func guidedGoTo(_ p: GeoPoint, altitude: Float)
    func setCurrent(_ seq: Int)
    func handle(_ packet: MAVLinkPacket)
    func tick()
    func items(_ type: MissionType) -> [MissionItem]
    func setItems(_ type: MissionType, _ items: [MissionItem])
    func ensureHome(fallback: GeoPoint? = nil)
    func add(_ type: MissionType, at p: GeoPoint)
    func move(_ type: MissionType, index: Int, to p: GeoPoint)
    func update(_ type: MissionType, index: Int, _ item: MissionItem)
    func delete(_ type: MissionType, at offsets: IndexSet)
    func moveItems(_ type: MissionType, from: IndexSet, to: Int)
    func insert(_ type: MissionType, _ item: MissionItem, at index: Int)
    func clear(_ type: MissionType)
    func addSurvey(options: SurveyGrid.Options, cameraTriggerDistance: Float) -> Int          // @discardableResult not required
    func addCircle(center: GeoPoint, radius: Double, points: Int, altitude: Float, clockwise: Bool, turns: Int, asLoiterTurns: Bool) -> Int
    static func numberFenceGroups(_ items: [MissionItem]) -> [MissionItem]
    func save(name: String? = nil) throws -> URL
    func load(_ url: URL) throws
    func savedFiles() -> [URL]
}
```
Used from MAVLinkKit (specified elsewhere): `MissionItem` (`seq, frame, command, current, param1...param4, x, y, z, missionType, latitude, longitude, altitude, hasLocation`, initialisers with `latitude:longitude:altitude:` and `missionType:`),
`MissionType` (`.mission/.fence/.rally`, `rawValue`, `label`), `MissionSession` (`Config`, `.narrowLink`, `isBusy`, `startDownload/startUpload/setCurrent/handle/tick/cancel`, `targetSystem/targetComponent`, `Event`), `MissionCmd.*`, `MAVFrame.*`,
`WaypointFile.format/parse/maxItems`, `MAVMissionResult.text`, `SurveyGrid`, `Geo.distance/fromLocal`, `MAV.MissionAck`. `DocumentsStore.shared.missions` is a folder URL (storage layer).

## 2. Behaviour

### 2.1 Command catalogue
- Data: bundled resource `MissionCommands.json` (made by `tools/gen_mission_cmds_xml.py` from the MIT MAVLink XML, LIC-09), a JSON object with keys `copter`, `plane`, `rover`, each an array of `{id, name, p:[7 strings]}`. Loaded once on first use and cached; a missing or
  unreadable file gives empty lists.
- `commands(vehicleType:)`: key `plane` for plane firmware, `rover` for rover firmware, `copter` for everything else (copter, sub, tracker, unknown).
- `name(command, vehicleType)`: fence and rally commands have fixed names: 5001 "Fence vertex (inclusion)", 5002 "Fence vertex (exclusion)", 5003 "Fence circle (inclusion)", 5004 "Fence circle (exclusion)", 5100 "Rally point";
  otherwise the catalogue entry's `title`, or `"Command <id>"` when absent.

### 2.2 Session lifecycle and transfers
- `attach`: creates a `MissionSession` for that system/component (`.narrowLink` config when `narrowLink`, default otherwise), stores `vehicleType`, clears `busy` and `progress`. `detach`: cancels the session and clears it, `busy`, `progress`. `isAttached` = a session exists.
- `read(type)`: needs an attached, idle session; clears any pending guided-target tracking (review 1: this transfer's MISSION_ACK must not be read as the fly-here answer); sends the download request messages; `busy = type`; `progress = nil`;
  banner `"Reading <label lower-cased> from vehicle…"` (U+2026).
- `write(type)`: if `blockedReason()` is non-nil -> banner = that text and nothing else (FA-02). Needs an attached, idle session; clears the guided tracking. Items: for `.mission` first `ensureHome()` then the mission list; for `.fence` the fence list after
  `numberFenceGroups`; for `.rally` the rally list. Sends the upload start messages; `busy = type`; banner `"Writing <n> <label lower-cased> items…"` where n is the number of items sent (home included for the mission).
- `handle(packet)` (every packet from the vehicle, called by `LinkManager`; ignored when detached): first, if the session is idle, a guided target was sent less than 5 s ago and the packet is a MISSION_ACK with `mission_type == 0`: this ACK is the answer to "fly here" (BUG-011):
  clear the tracking; banner `"Flying to <target text>"` when the result is accepted (0), else `"Fly here rejected: <MAVMissionResult.text(result)> (is the vehicle in Guided?)"`; stop. Otherwise the packet goes to the session; the messages it returns are sent via `send`, and its events are applied (below).
- `tick()` (about 4 Hz): detached -> nothing. Guided tracking older than 5 s -> clear it and banner `"Fly here: no answer from the vehicle (target <target text>)"` (BUG-011 review 1: do not leave "sent…" forever). Then `session.tick`, send its messages, apply its events.
- Event application: `.progress` -> `progress = (done, total)`. `.downloaded(type, items)` -> replace that list with the items as received (not renumbered or range-checked: items from the vehicle are shown as they are), clear `busy` and `progress`, banner
  `"Read <n> <label lower-cased> items"` with n = items minus the home item for `.mission` (never negative), all items otherwise. `.uploaded(type, count)` -> clear `busy`/`progress`; banner `"Wrote <n> <label lower-cased> items. Vehicle accepted."` (n as above).
  `.failed(type, reason)` -> clear `busy`/`progress`; banner `"<label> transfer failed: <reason>"` (label with its original capital, e.g. "Mission").
- `guidedGoTo(p, altitude)`: blocked like `write` (banner = reason). Needs an attached session. Sends one MISSION_ITEM_INT built from a waypoint item (frame GLOBAL_RELATIVE_ALT, command NAV_WAYPOINT, the coordinates, altitude, **`current = 2`**, which ArduPilot treats as a guided target)
  addressed to the session's target; remembers (now, text `"<lat %.6f>, <lon %.6f> at <alt %.0f> m"`) for the answer; banner `"Fly here: sent <text>…"`. The vehicle must be in GUIDED; altitude is relative to home.
- `setCurrent(seq)`: blocked like `write`; sends the session's set-current messages for `UInt16(seq)` (callers pass 0...65535); banner `"Jumping to waypoint <seq>"`.

### 2.3 Editing rules
- **Home is item 0** of the mission list (ArduPilot convention): a GLOBAL-frame (absolute) NAV_WAYPOINT at index 0. User waypoints start at 1. `ensureHome(fallback:)`: if item 0 is such a home item, only fill in its coordinates when they are both 0 and a position is available
  (`homeProvider()`, else `fallback`); otherwise insert a new home item at the front, positioned at `homeProvider()`, else `fallback`, else (0, 0), altitude 0, GLOBAL frame, then renumber.
- `setItems(type, items)`: **BUG-010**: more than `WaypointFile.maxItems` (10 000) items are refused with banner `"Too many items (<count>); the limit is <max>."` and the list is unchanged (UInt16 `seq`; real boards hold far fewer). Otherwise renumber `seq` 0...n-1 (clamping to UInt16, never trapping),
  set every item's `missionType` to the list's type, and store. All the editing operations below end in `setItems`, except where stated.
- `add(.mission, at:)`: `ensureHome(fallback: p)`, then append a waypoint (frame `defaultFrame`, altitude `defaultAltitude`, `seq` = previous count). `add(.fence, at:)`: append a polygon-inclusion fence vertex (5001, GLOBAL frame, no altitude, fence list type).
  `add(.rally, at:)`: append a rally point (5100, frame `defaultFrame`, altitude `defaultAltitude`).
- `move`: changes only latitude/longitude of an existing index (out-of-range index ignored).
- `update(type, index, item)` (**P-12**: the inline Alt field and the full editor both land here): if `item.z` is not finite or lies outside `altitudeRange` (-1000...10000 m): banner `"Altitude <z> m is out of range (-1000…10000 m): not changed"` (numbers printed as integers, the `z` value in Swift's
  default `Float` description, "…" U+2026) and nothing changes. Out-of-range index ignored.
- `delete(at:)`: the home item (index 0 of the mission) is never deleted; other indexes removed back to front; out-of-range ignored.
- `moveItems(from:to:)` (list re-order, SwiftUI `onMove` semantics: `to` is the insertion index in the pre-move list): for the mission, a move that includes index 0 or targets position 0 is ignored (home stays first).
- `insert(type, item, at:)` (**NT-04**: the altitude check applies to every user edit path, not only `update`): an item with non-finite or out-of-range altitude is refused with banner `"Altitude <z> m is out of range (-1000…10000 m): not added"` (same number format as above). Index clamped to
  0...count (1...count for the mission, so nothing goes before home).
- `clear(type)`: mission keeps only item 0 (or becomes empty if there is none); fence and rally become empty.
- `addSurvey(options:cameraTriggerDistance:)`: generate grid points from `surveyPolygon` with `SurveyGrid.generate`; none -> return 0. **BUG-010**: when current mission size + points + 2 would exceed `WaypointFile.maxItems`, banner
  `"Survey too large (<n> points): increase the line spacing or shrink the area."`, return 0 (reason: a huge area with tight spacing made more than 65 535 points and trapped). Otherwise `ensureHome(fallback: first point)`, append [DO_SET_CAM_TRIGG_DIST with param1 = distance when the distance > 0], one waypoint
  per point (frame `defaultFrame`, altitude `options.altitude`), [DO_SET_CAM_TRIGG_DIST with param1 = 0 when the distance > 0]; return the number of grid points.
- `addCircle(center:radius:points:altitude:clockwise:turns:asLoiterTurns:)`: returns 0 and changes nothing when radius <= 0 or turns < 1. **NT-04**: non-finite or out-of-range altitude -> banner `"Altitude <altitude> m is out of range: circle not added"`, return 0. Then `ensureHome(fallback: center)`.
  `asLoiterTurns`: append one NAV_LOITER_TURNS item at the centre (param1 = turns as Float, param3 = radius, negated for counter-clockwise, frame `defaultFrame`, the altitude) and return 1. Otherwise n = max(3, points) waypoints per turn, `n x turns` in total, step k at angle
  `k / n x 2 pi` measured as a bearing clockwise from north (negated for counter-clockwise), the first waypoint due north of the centre, positioned with `Geo.fromLocal(x: radius sin, y: radius cos, origin: center)`; return the count.
- `numberFenceGroups(items)` (**ArduPilot fence format**): for every maximal run of consecutive polygon vertices of the same command (5001 or 5002), set `param1` of each vertex of the run to the run length; all other items unchanged. Applied at upload time only.
- `missionDistance`: sum of great-circle segment lengths between the located mission items after home (`hasLocation`), 0 when fewer than 2.

### 2.4 Files
- `save(name:)`: `ensureHome()`, then writes `WaypointFile.format(mission)` (QGC WPL 110, UTF-8, atomically) to `directory/<name>.waypoints`; default name `"mission yyyy-MM-dd HH-mm-ss"` (POSIX locale, local time zone). Returns the URL; throws on write errors.
- `load(url)`: reads the file with security-scoped access (start and stop), decodes UTF-8, falling back to ISO-8859-1, parses with `WaypointFile.parse` (throws its errors). **NT-04**: a file is user input; home may legitimately be absolute, so only items after index 0
  are altitude-checked: a bad one gives banner `"Altitude <z> m is out of range (-1000…10000 m) in <file name>: not loaded"` and the mission is unchanged. Otherwise `setItems(.mission, parsed)` and banner `"Loaded <n> waypoints from <file name>"` with n = items minus home.
- `savedFiles()`: files in `directory` (hidden files skipped) whose lower-cased extension is `waypoints`, `txt` or `mission`, sorted by file name descending (newest default names first); a missing directory gives `[]`.

### 2.5 Threading
Main thread. `now` for the session is the monotonic system uptime in seconds (not wall clock); guided tracking uses wall-clock dates.

## 3. Tests that pin it

- Unit (indirect, MAVLinkKit): `MissionTests` for the session, `WaypointFile`, `SurveyGrid`; `BreakTestRegressionTests` BUG-010/BUG-033.
- Harness scenario keys: `mission_roundtrip`, `auto_mission`, `fence_rally` (numbering, param1 = vertex count), `large_mission` (700 items), `mission_no_space`, `mission_oob`, `fly_here` (BUG-011), `mode_change_mid_mission`, `disconnect_mid_transfer`, `lossy_link`,
  `probe:waypoint_file_nan`, `probe:waypoint_file_huge_lat`, `probe:waypoint_file_unicode`, `probe:waypoint_file_huge`, `probe:mission_item_nan_coord`, `probe:survey_nan_angle`, `probe:survey_huge` (BUG-010), `probe:nc_mission_alt`, `probe:nc_bug_mission_alt_other_paths` (P-12 / NT-04),
  `probe:fuzz_pipeline` (attach + read, no trap); SITL `sitl_mission_roundtrip`, `sitl_fence`, `sitl_fence_rally`, `sitl_auto`.
- Catalyst UI: `test_E3_E4_planEditWriteRead`, `test_E5_saveWaypointsFile`, `test_E6_surveyGrid`, `test_E7_fenceAndRally`, `test_Z5_BUG007_editorLatitude300`, `test_G3_flyHereClickHold`, `test_D7_fencePage`.
