# B-7 Display: App/UI/TelemetryViews.swift

The target holds three views modelled on Mission Planner's flight-data tabs: large numbers, a list of all values, the message list.

Role: three read-only drawer pages on the Fly screen. None of them sends anything to a vehicle.

## 1. Interface

| Declaration | Used by |
|---|---|
| `QuickView()` | `App/UI/FlyDrawer.swift`, inside a `ScrollView` with padding |
| `StatusListView()` | `App/UI/FlyDrawer.swift`, which adds `.scrollContentBackground(.hidden)` |
| `MessagesView()` | the same |

The last two must therefore scroll by themselves and be based on `List`. The drawer gives title, Close button, panel and height (160...420 pt); its width goes from about 230 pt to the full middle of the screen.

Environment available: `VehicleModel`, `FastTelemetry`, `LinkManager`, `\.gcsTheme`, `\.gcsWindow`.

## 2. Quick: six large numbers

- Six tiles with large, steady digits, readable at arm's length. Two columns in the normal drawer.
- Content, choice of metric, persistence (`UserDefaults` key `quick.tiles`), defaults, sub defaults, number formats, dash for unknown values and the red battery limit are **the same as for the tiles of the flight card**: see
  [Screen-HUDCard.md](Screen-HUDCard.md) section 5. Define them once and use them in both files. A change in either place shows in the other while both are visible.
- The metric is changed from a menu on the tile (long press or tap), with all `TelemetryCatalogue.quickChoices` and a reset to defaults. If the tile only reacts to a long press, VoiceOver must still reach the menu.
- BUG-040: the open menu must not be rebuilt by telemetry (`Steady`, key = tile position and all six ids); the number itself keeps updating.

## 3. Status: everything the model knows

A grouped list of name and value. It must contain, each with its unit:

| Topic | Values (source) |
|---|---|
| vehicle | system id, firmware, flight mode, armed yes/no, current waypoint, throttle % |
| attitude and air data | roll, pitch, yaw (degrees, 1 decimal), airspeed (m/s), altitude above sea level (m) |
| GPS | fix type name, satellites, HDOP (2 decimals), latitude and longitude (7 decimals) |
| battery | voltage (2 decimals), current (1 decimal), remaining % |
| ESCs, battery details | `ESCStatusSection()` from `App/UI/FlightDataTabs.swift`; it brings its own list sections and is empty without data |
| EKF, vibration | `ekfFlags` as four hex digits, the five `ekfVariances` (velocity, horizontal position, vertical position, compass, terrain), vibration X/Y/Z, the three clipping counters |
| link | packets, lost packets, CRC errors (`link.stats`), bytes, local and remote radio RSSI, name of the telemetry log being written or that there is none |
| received messages | every MAVLink message name with its count (`vehicle.messageCounts`), sorted by name |

- Unknown is a dash, never 0: no vehicle (system id, firmware), no position, `batteryRemaining` < 0 (-1 = unknown), RSSI nil. No "nan" or "inf"; no crash for any value (BUG-003).
- BUG-036: integers without grouping separators. SwiftUI's `Text("\(int)")` groups them in many locales ("9.000 rpm" is read as 9); use strings.
- Array values (variances, vibration, clipping) must be safe for any length.
- **Order**: the ESC part comes before the message counts, and the message counts come last under a heading that contains `Messages received`. `test_B4_escTelemetryInStatus` scrolls down until it finds the ESC rows
  (texts containing `rpm` or `Motor 1`) and turns back when it sees `Messages received` or `HOME_POSITION`. It takes the last collection view on screen, so use one `List`.

## 4. Messages

- All `vehicle.messages` (STATUSTEXT, newest first, at most 300), each with its text, local time to the second and `severity.label`. Long texts wrap; nothing is cut.
- Severity is visible at a glance: emergency to error red, warning amber or orange, the rest plain. The severity name is written too, so colour is not the only sign.
- With no messages, say so instead of showing an empty list.
- New messages arrive in bursts (200 per second in the stress test): identify rows by the message's own `id`, and use a lazy list.
- Unread counting belongs to the drawer, not to this view.

## 5. Redraw rules (BUG-037)

- Live values come from `FastTelemetry` and change up to 10 times a second; `VehicleModel` changes about once a second; `LinkManager` publishes every second. A view that displays a value of `FastTelemetry` must observe it, or the value freezes (the forwarders on `VehicleModel` do not publish).
- Split the status list so that only the parts with live values redraw at 10 Hz. The message counts are not published on purpose; once a second is enough.
- `MessagesView` observes only `VehicleModel`.

## 6. Fixed names

- `UserDefaults` key `quick.tiles`. The text `Messages received` (section 3). No accessibility identifiers of its own; the drawer has them (`drawer.quick`, `drawer.status`, `drawer.messages`, `drawer.close`).
- The drawer pages are opened by the launch hook `-MPTab quick|status|messages`, which is handled in `FlyScreen`.
- Give each value row one combined accessibility element (name, value).

## 7. Looks
`Theme.swift` in both themes; the drawer's panel is the background, so rows and tiles need colours that are readable on it. Works from 700 x 600 pt windows on; long names shrink or wrap, numbers stay complete.

## 8. Sources
MAVLink common.xml: SYS_STATUS, GPS_RAW_INT, VIBRATION, RADIO_STATUS, STATUSTEXT, MAV_SEVERITY; ardupilotmega.xml: EKF_STATUS_REPORT. ArduPilot: "Measuring Vibration", "EKF failsafe". Apple: `List`, `contextMenu`, `Menu`.

## 9. Free choices
Grouping, order and names of the status rows (except the fixed ones above), tile look and number of columns in wide drawers, the general default tile set, how severity is coloured, any search or filter.

## Open points
None that block. `ESCStatusSection` is in a target of group Tools: its name must stay.
