# B-6/B2: App/Vehicle/PlannerSettings.swift

Role: the user's display preferences (distance, speed and altitude units), the voice-alert switch and "keep the screen awake while connected", plus
the formatting helpers that render a metric value in the chosen unit. A process-wide singleton observed by the settings page.

## 1. Public interface

```
final class PlannerSettings: ObservableObject {                // App (PlannerSettingsPage, LinkManager); UI tests via launch arguments
    static let shared: PlannerSettings
    enum DistanceUnit: String, CaseIterable, Identifiable { case metric = "Metric (m, km)"; case imperial = "Imperial (ft, mi)"; var id: String { get } }
    enum SpeedUnit: String, CaseIterable, Identifiable { case mps = "m/s"; case kmh = "km/h"; case mph = "mph"; case knots = "knots"; var id: String { get } }
    enum AltitudeUnit: String, CaseIterable, Identifiable { case metres = "Metres"; case feet = "Feet"; var id: String { get } }
    @Published var distanceUnit: DistanceUnit                  // persisted, default .metric
    @Published var speedUnit: SpeedUnit                        // persisted, default .mps
    @Published var altitudeUnit: AltitudeUnit                  // persisted, default .metres
    @Published var speechEnabled: Bool                         // persisted, default true
    @Published var keepScreenAwake: Bool                       // persisted, default false
    private(set) var connected: Bool                           // false
    func setConnected(_ value: Bool)
    func distance(_ metres: Double) -> String
    func speed(_ mps: Double) -> String
    func altitude(_ m: Double) -> String
}
```
`init` is private; only `shared` exists. `id` of each enum is its `rawValue` (the raw values are the user-visible labels, exact strings above).

## 2. Behaviour

### 2.1 Persistence (UserDefaults.standard; writes happen on every assignment)
| property | key | stored value | missing or unknown value |
|---|---|---|---|
| distanceUnit | `planner.distanceUnit` | the enum rawValue | `.metric` |
| speedUnit | `planner.speedUnit` | rawValue | `.mps` |
| altitudeUnit | `planner.altitudeUnit` | rawValue | `.metres` |
| speechEnabled | `speech.enabled` | Bool | true |
| keepScreenAwake | `planner.keepAwake` | Bool | false |

`speech.enabled` is the **same key** as `SpeechAlerts.enabled` ([App-SpeechAlerts.md](App-SpeechAlerts.md)); the two objects are separate instances that read it at start-up, so the settings page binds the voice toggle to `SpeechAlerts`
(the top-bar speaker icon), not to this property. Launch arguments such as `-speech.enabled` reach it through the UserDefaults argument domain.

### 2.2 Screen awake
`setConnected(v)` stores `connected` and re-applies the idle timer. Changing `keepScreenAwake` stores it and re-applies. Applying sets `UIApplication.shared.isIdleTimerDisabled` to `keepScreenAwake && connected`, on the main queue
(asynchronously). `LinkManager` calls `setConnected(vehicle.heartbeatAlive)` about once a second, so the screen may sleep when no vehicle is connected.

### 2.3 Formatting (C-locale decimal point, no grouping; the unit text is exact)
- `distance(metres)`: metric: if |m| >= 1000 then `"%.2f km"` of m/1000 else `"%.0f m"`. Imperial: feet = m x 3.280839895; if |feet| >= 5280 then `"%.2f mi"` of feet/5280 else `"%.0f ft"`.
- `speed(mps)`: m/s `"%.1f m/s"`; km/h `"%.0f km/h"` of x 3.6; mph `"%.0f mph"` of x 2.236936292; knots `"%.0f kt"` of x 1.943844492 (note the suffix is "kt" although the picker label is "knots").
- `altitude(m)`: metres `"%.0f m"`; feet `"%.0f ft"` of x 3.280839895.
- Non-finite input must not trap (the formats print "nan"/"inf"); `%.0f` rounds half to even per C `printf`.
- Requirement (open TODO, not yet true everywhere): the screens should use these helpers instead of fixed metric strings; this component only provides them.

## 3. Tests that pin it

No unit or harness test. Catalyst UI `test_SG2_plannerSettingsPersist` (units persist across launch). `test_SC16_everySetupPage_copter` opens the page.
