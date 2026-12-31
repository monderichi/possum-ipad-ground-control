# B-7 Display: App/UI/HUDCard.swift

The target hosts the flight display that was modelled on Mission Planner's, and six telemetry tiles.

Role: the floating card at the bottom left of the Fly screen, its collapsed form, and the binding of live data to
[HUDView](Screen-HUDView.md).

## 1. Interface

| Declaration | Used by |
|---|---|
| `HUDCard()` | `App/UI/FlyScreen.swift`, bottom left with 12 pt margin |
| `HUDCardBody(overVideo: Bool)`, default `false` | `CameraHUD` in `App/UI/CameraViews.swift`, which puts the camera picture behind it |

Environment available: `VehicleModel`, `FastTelemetry`, `LinkManager` (objects), `\.gcsTheme`, `\.gcsWindow`.
The card must show **`CameraHUD()`**, not `HUDCardBody` directly; otherwise the camera feature is gone.

## 2. Content

**Open card** (`.gcsPanel()`, 348 pt wide):
1. A header: the caption `Primary flight display`, the vehicle identity line, and a Hide button.
2. The flight display with camera, full card width, **206 pt high**, or **150 pt** when `window.isShort`.
3. Six telemetry tiles in 3 columns x 2 rows. Left out when `window.isShort` (they are also in the Quick drawer).

**Collapsed**: the identity line, and a button (44 pt high) that opens the card. The button shows altitude (depth for a sub), ground
speed and, where it fits, heading.
- The identity line needs a **backing**: on the same panel as the button or on a panel of its own, in a colour that reads on it in the
  dark and the daylight theme. It must never be bare text on the map. Reason: dim text straight on satellite imagery could not be read.
- With the backing, the whole collapsed form is at most about 80 pt high (it was about 60; it may grow by about 20).
- Being on the panel does not make it part of the button, see the next paragraph.

**Identity line**: firmware name and system id, exactly `ArduCopter · sys 1` in form (`vehicle.vehicleTypeName`, `vehicle.systemID`), while
the heartbeat is alive. Otherwise `Waiting for heartbeat…` while `link.state.isActive`, else blank (its backing may then disappear, but
the button must not move).
It is shown in both forms and is plain text **outside any Button**: the pilot needs to see which vehicle is connected, and every UI test's
connect step waits for a static text containing `ArduCopter`, `ArduRover` or `ArduSub` (review GUI-2, R5: inside a button it is not a static text).

## 3. Open or collapsed

- FA-01: two separate remembered choices. `fly.hudHidden` (Bool, default **false** = open) applies in windows of 1000 pt and wider,
  `fly.hudHiddenNarrow` (Bool, default **true** = collapsed) when `window.isNarrow`. Hide and expand write only the key of the
  current width, so that a Split View session does not change the full-screen choice.
- `FlyScreen` and `FlightMapView` read the same keys with the same defaults: for the space they reserve, for the map attribution, and
  for the lost-link banner that the map shows only while this card is collapsed. A different key or default would leave the pilot without
  any lost-link warning. `FlyScreen` also writes `fly.hudHiddenNarrow` when a drawer or confirm bar opens, so follow outside changes at once.
- Collapsing must **remove** `CameraHUD` from the view tree: its disappearance stops the video stream (data and battery), its appearance
  starts it again (`test_cameraStopsWithTheDisplay_andReturns`). Nothing else may recreate it: not telemetry, not a resize between
  short and normal windows, or the stream restarts in flight.

## 4. Live data for the display (`HUDCardBody`)

- Attitude, heading, speeds, `relativeAltitude` and climb rate come from `FastTelemetry`; armed state, mode name, stale flags, sub mode, depth, leak and warning
  from `VehicleModel` (`attitudeStale`, `isSub`, `depth`, `leakDetected`, `warning`, `warningCritical`).
- **Link alive** = heartbeat alive, or no vehicle seen yet (`systemID == nil`). BUG-001: once a vehicle was seen, a lost heartbeat shows NO
  HEARTBEAT **whatever the transport says**. An earlier version treated a failed or closed connection as "alive" and hid the banner.
- The display is an accessibility **container** (its banners stay separate elements, TEST-031), labelled `Primary flight display`, with a value that speaks pitch,
  roll and heading in whole degrees, altitude in metres (depth for a sub) and ground speed. Safe for non-finite numbers (BUG-003): never convert a raw `Double` to `Int`; heading 0...359.
  Speaking armed state, mode and a lost link too is welcome (it was recommended after the break test).
- Replay and demo look the same as live data here; nothing in this file sends anything to a vehicle.

## 5. Tiles

- Each tile shows name, unit and current value of one entry of `TelemetryCatalogue` (`def(_:)`, `value(vehicle)`). No empty brackets when the unit is empty.
- Tapping a tile opens a menu with all `TelemetryCatalogue.quickChoices` and an entry that resets all tiles to the defaults.
- **Persistence**, shared with the Quick drawer ([Screen-TelemetryViews.md](Screen-TelemetryViews.md)): `UserDefaults` key `quick.tiles`, an array of exactly six catalogue
  ids in tile order. A stored list with another count or an unknown id is ignored. A stored list equal to the general default set counts as "not customised". Choosing a metric
  stores all six ids; reset removes the key.
- Not customised: the set follows the vehicle. Subs get `depth`, `yaw`, `wtemp`, `batv`, `climb`, `gs`. The general set is a free choice
  (six ids useful for a small drone, including `batv`), but **one definition for both screens**.
- A change made in the drawer shows up here while both are open, and the reverse. A change can be reported off the main thread; handle it on the main
  thread, and do not redraw for other keys (review GUI-2: other keys are written while the Messages drawer is open).
- Formatting: whole numbers for headings, distance to waypoint, throttle, counts, PWM and rpm; two decimals for battery voltage; an explicit sign for vertical speed; one decimal
  otherwise. No grouping separators (BUG-036). A dash for non-finite values and for water temperature when `vehicle.waterTemperature` is nil (the catalogue returns 0 then).
- The battery voltage is red when the remaining charge is known (`batteryRemaining >= 0`; -1 = unknown) and at most 20 %, the limit at which `VehicleModel` raises its low-battery warning (BUG-008).
- BUG-040: an open menu that is redrawn by telemetry loses taps (3 of 10). Wrap it in `Steady(key:)` with `.equatable()`; the key must hold everything the menu shows or captures: tile position and all six ids. The live value inside
  the label must observe its data itself, or it freezes.

## 6. Fixed names

| Kind | Name |
|---|---|
| identifiers | `hud.hide` (button), `hud.pill` (button), `hud.tile.0` ... `hud.tile.5` |
| labels | `Expand flight display` on `hud.pill`; `Primary flight display` on the display |
| tile accessibility | one element: label = name with unit, value = the number |
| defaults keys | `fly.hudHidden`, `fly.hudHiddenNarrow`, `quick.tiles` |
| from `CameraHUD`, must stay reachable | `hud.camera`, `hud.cameraStatus` |

Launch arguments can override the keys. There is no launch hook of its own.

## 7. Sizes other views depend on

- Card width 348 (`FlyMetrics.hudCardReserve` = 372 includes it). `CameraUITests` finds the picture as 348 x 206 pt whose bottom right corner is 6 pt outside `hud.camera`: the display must
  fill the card's width exactly, without inner padding.
- Total height of the open card at most about 360 pt (normal) and 190 pt (short): the setpoint card above it is limited on that assumption (review GUI-2: the two overlapped on 11-inch iPads and covered *Apply altitude*).
- Collapsed: `FlyMetrics.hudPillWidth` (220 pt) wide in narrow windows, identity line and its backing included; height as in section 2. `FlyScreen` reserves `hudPillReserve` = 240 pt for the collapsed form in **every** window, so do not
  exceed 220 pt in wide windows either.
- Clip the card's content to its rounded corners without clipping the panel's shadow.
- Dark and daylight theme through `Theme.swift`; the display keeps its own colours.

## 8. Redraw rules (BUG-037)

The card, its header layout, the collapse logic and the tile grid must not observe `FastTelemetry`. Only small leaf views do: the display, each tile, the collapsed summary. The identity line observes
`VehicleModel` and `LinkManager` and is its own leaf (`LinkManager` publishes every second). Reason: 10 Hz updates redrew the whole screen (48 % CPU).

BUG-042: every `.plain` button needs `.contentShape(Rectangle())` on its label, or a tap can go to the neighbour.

## 9. Sources
Apple: `AppStorage`, `Menu`, `EnvironmentObject`, `UserDefaults.didChangeNotification`, accessibility containers. App: `Theme.swift`, `AdaptiveLayout.swift`,
`Steady.swift`, `TelemetryHistory.swift`, `CameraViews.swift`.

## 10. Free choices
Look of header, tiles and collapsed button, whether the identity line shares the button's panel or has its own, wording of the buttons, menu order and grouping, separators, fonts, whether the current metric is ticked, the general default tile set.

## Open points
- The old collapsed button could be wider than 220 pt in wide windows and then reached into the bottom stack; section 7 forbids that.
- The low-battery colour used to start below 20 %, the banner at 20 %. Section 5 makes both "at most 20 %".
