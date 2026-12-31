# B-6/B2: App/Vehicle/TelemetryHistory.swift

Role: (a) the catalogue of numeric vehicle values that can be graphed or shown in the six customisable Quick tiles; (b) a 5 Hz sampler
that keeps the last 120 s of the selected series for the graph screen.

## 1. Public interface

```
struct TelemetrySeriesDef: Identifiable {                      // App (GraphView, HUDCard, TelemetryViews, AgentReportExporter)
    let id: String
    let label: String
    let unit: String
    let value: (VehicleModel) -> Double
}

enum TelemetryCatalogue {                                      // App
    static let all: [TelemetrySeriesDef]                       // the graphable series below, in this order
    static let waypointDistanceID: String                      // "wpdist"
    static let waypointDistance: TelemetrySeriesDef            // Quick-tile only
    static func def(_ id: String) -> TelemetrySeriesDef?
    static var quickChoices: [TelemetrySeriesDef] { get }      // all + [waypointDistance]
    static func pwm(_ a: [UInt16], _ i: Int) -> Double         // helpers, keep the signatures
    static func rpm(_ v: VehicleModel, _ i: Int) -> Double
    static func vib(_ v: VehicleModel, _ i: Int) -> Double
}

struct TelemetrySample: Identifiable {                         // App (GraphView)
    let id: Int
    let time: Date
    let value: Double
}

final class TelemetryHistory: ObservableObject {               // App (LinkManager owns `history`; GraphView; AgentReportExporter)
    static let windowSeconds: Double                           // 120
    static let maxSelected: Int                                // 6
    @Published private(set) var selected: [String]
    @Published private(set) var revision: Int                  // 0, +1 per sample batch / toggle / clear
    @Published var paused: Bool                                // false
    init()
    func start(vehicle: VehicleModel)
    func stop()
    func isSelected(_ id: String) -> Bool
    func toggle(_ id: String)
    func clear()
    func samples(for id: String) -> [TelemetrySample]
}
```

## 2. Behaviour

### 2.1 Catalogue (id, label, unit, source). Exact strings.
Order is the order of `all`; the graph menu lists them in it.

| id | label | unit | value |
|---|---|---|---|
| roll | Roll | deg | `roll` |
| pitch | Pitch | deg | `pitch` |
| yaw | Yaw | deg | `yaw` |
| alt | Altitude | m | `relativeAltitude` |
| climb | Vertical speed | m/s | `climbRate` |
| depth | Depth | m | `depth` (0 unless the vehicle is a submarine) |
| wtemp | Water temp | C | `waterTemperature`, 0 when nil |
| gs | Ground speed | m/s | `groundspeed` |
| as | Airspeed | m/s | `airspeed` |
| thr | Throttle | % | `throttle` as Double |
| batv | Battery | V | `batteryVoltage` |
| bati | Battery current | A | `batteryCurrent` |
| vibx / viby / vibz | Vibration X / Y / Z | m/s/s | `vibration[0/1/2]` (0 if absent) |
| sats | Satellites | (empty) | `satellites` as Double |
| hdop | HDOP | (empty) | `hdop` |
| rc1 ... rc4 | RC1 ... RC4 | us | `rcChannels[0...3]` as Double (0 if absent) |
| sv1 ... sv4 | Servo1 ... Servo4 | us | `servoOutputs[0...3]` (0 if absent) |
| esc1 ... esc4 | ESC1 rpm ... ESC4 rpm | rpm | `escs[0...3].rpm` (0 if absent) |
| wpdist (Quick only, not in `all`) | Dist to WP | m | `waypointDistance` |

`def(id)` finds an id in `all` or `wpdist`; unknown ids return nil. `pwm(array, i)`, `rpm(vehicle, i)`, `vib(vehicle, i)` return 0 when `i` is out of range.
Quick-tile persistence (UserDefaults key `quick.tiles`) is in the views, not here; they rely on `def` to validate saved ids.

### 2.2 Selection
- Persisted in `UserDefaults.standard` under key `graph.series` (array of ids). On `init`: keep saved ids for which `def` is non-nil and that
  are not `wpdist`, take the first 6; if none remain, the default selection is `["roll", "pitch"]`.
- `toggle(id)`: if selected, remove it (and, unless the id is one of the diagnostic series, discard its buffer); else append it only while fewer than 6 are selected
  (a seventh is ignored). Then persist and increment `revision`.
- `isSelected(id)`.

### 2.3 Sampling
- `start(vehicle:)` keeps a weak reference and (re)starts a 0.2 s repeating timer on the main run loop (common modes); `stop()` stops it.
- Every tick, unless `paused` or there is no vehicle: take `now`; for every id in (selected + diagnostic series) that `def` knows, append a sample
  (`time` = now, `value` = the series value read from the vehicle, `id` = a counter that increases by one per sample across all series) to that id's buffer,
  then drop samples older than 120 s. Finally increment `revision` once.
- **Diagnostic series** (always sampled even when not selected, kept when deselected, so the agent report can summarise them): `roll`, `pitch`, `alt`, `batv`, `bati`.
- `clear()` empties every buffer and increments `revision`. `samples(for:)` returns the buffer (oldest first) or `[]`.
- Pausing stops appending but does not clear.

## 3. Tests that pin it

No unit test. Catalyst UI `test_SC12_graph`; `AgentReportExporter` reads the diagnostic series. Harness: `long_session` (buffers must stay bounded to
about 120 s x 5 Hz per series).
