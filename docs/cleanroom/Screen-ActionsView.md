# B-7 Tools: App/UI/ActionsView.swift

The *Actions* drawer of the Fly screen: flight modes, arming, guided takeoff, speed, altitude, mission restart, home, autopilot reboot and
the camera/gimbal card. The old file cited Mission Planner; this spec replaces it. **Everything on this page acts on a real aircraft.**

## 1. Interface

```
struct ActionsView: View { init() }          // FlyDrawer.swift, inside a vertical ScrollView with 14 pt side padding
enum ActionLimits {                          // FlightMapView, FlyDock, LeftSetpointOverlay use it for their own commands
    case takeoff, speed, altitude, flyHere
    func ok(_ v: Double) -> Bool
    static func text(_ v: Double) -> String
}
```
Environment: `VehicleModel`, `CommandCenter`, `MissionStore` (all injected at the app root; `LinkManager` is there too if needed).
Also available: `PilotSettings.shared` (observe it), `ArduPilotModes` (`table(for:)`, `quickModes(for:)`, `guided(for:)`, `name(customMode:vehicleType:)`),
`MAVType(rawValue:)?.firmware`, `MissionCmd`, `MAVCmd`, `DecimalField`, `Steady`, `GimbalView` ([Screen-GimbalView.md](Screen-GimbalView.md)), `Theme.swift`.

### ActionLimits (BUG-006)
| Case | Accepted, inclusive | Unit |
|---|---|---|
| `takeoff` | 1 to 500 | m above home |
| `speed` | 0.1 to 50 | m/s |
| `altitude` | 1 to 1000 | m above home |
| `flyHere` | 2 to 500 | m above home (`FlightMapView` tells the pilot "2–500 m") |

`ok` is true only for a finite value in the range. `text` gives the value rounded to a whole number, with no unit and no grouping separator, and `"?"` for a
non-finite value. It must accept any Double, including 1e20 and NaN, without a trap. Reason: a stored 1e20 was converted to an integer for a label
and crashed the app each time the page opened, because the value is persisted. Fly-here also used to accept -5 m.

## 2. Purpose and content

What the pilot can do, by task. Grouping and order of the groups are free.

1. **Change the flight mode**: one-tap buttons for the common modes of this firmware, and a menu with every mode of the firmware plus a button that applies it.
   The mode reported by the vehicle is shown in words and its button is marked.
2. **Arm and disarm**, with the armed state in words and colour (red armed).
3. **Guided takeoff** to a height (Copter only).
4. **Change speed**, **change altitude**, **restart the mission**, **set home to the vehicle's position**.
5. **Reboot the autopilot**.
6. **Camera and gimbal**: `GimbalView()`.
7. **Result line**: `commands.lastResult`, with icon and colour from `commands.lastResultOK`. Without it the pilot can't see a refusal.
8. When no vehicle can be commanded: a line that says a connection is needed.

## 3. Behaviour

### 3.1 When commands are possible
"Ready" = `commands.isAttached` **and** `vehicle.heartbeatAlive`. When it is not ready, every command control on the page is disabled, at once when the heartbeat
is lost. The number fields stay editable.

**Demo and replay (FA-02)**: nothing may reach a vehicle. `CommandCenter` and `MissionStore` refuse each command and publish the reason
(`Demo / replay: commands are not sent to any vehicle.`), in `commands.lastResult` and `mission.banner`. The page must never go around these two classes, and must show the
reason. Better, and what the Fly dock does: disable the controls while `LinkManager.isReplaying` and say why.

### 3.2 Commands
All go through `CommandCenter` (tracked: repeated until COMMAND_ACK, then "no answer") except where stated. `label` is the text for the result line; it must name the action
and its value, because commands with the same number are queued and reported one by one (BUG-002).

| Action | What is sent | Extra conditions besides ready | Confirmation |
|---|---|---|---|
| Mode button, apply mode | `setMode(number, name:)` = MAV_CMD_DO_SET_MODE (176), p1 = 1 (custom mode enabled), p2 = mode number | apply button: the firmware has a mode table, and no 176 is in `commands.pending` | none |
| Arm | `arm(true)` = MAV_CMD_COMPONENT_ARM_DISARM (400), p1 = 1, p2 = 0 | not armed | alert: propellers can start, area clear, RC transmitter at hand |
| Disarm | `arm(false)` = 400, p1 = 0, p2 = 0 | armed | alert, see 3.4 |
| Force disarm | `arm(false, force: true)` = 400, p1 = 0, p2 = 21196 | armed | second, destructive choice of the disarm alert |
| Takeoff | `command(MissionCmd.takeoff, …)` = MAV_CMD_NAV_TAKEOFF (22), p1 to p6 = 0, p7 = height in m above home | see 3.5 | alert that names the height |
| Change speed | `command(MissionCmd.doChangeSpeed, …)` = MAV_CMD_DO_CHANGE_SPEED (178), p1 = 1 (ground speed), p2 = m/s, p3 = -1 (throttle unchanged), p4 = 0 (absolute) | value valid | none |
| Change altitude | `mission.guidedGoTo(position, altitude:)`: MISSION_ITEM_INT with `current` = 2 at the vehicle's own position, MAV_FRAME_GLOBAL_RELATIVE_ALT, height in m above home | see 3.6 | none |
| Restart mission | `mission.setCurrent(1)` = MISSION_SET_CURRENT, seq 1 (item 0 is home) | none | none |
| Set home here | `command(179, …)` = MAV_CMD_DO_SET_HOME, p1 = 1 (use the current position), the rest 0. About 1.5 s later `requestMessage(242)` (HOME_POSITION via MAV_CMD_REQUEST_MESSAGE) so that the map shows the new home | vehicle position known | alert: RTL returns here, relative heights count from here |
| Reboot autopilot | `reboot()` = MAV_CMD_PREFLIGHT_REBOOT_SHUTDOWN (246), p1 = 1 | **not armed** | destructive alert: the link drops for some seconds |

Do not ask for HOME_POSITION when the set-home command was refused.

### 3.3 Flight modes
- One-tap list: `ArduPilotModes.quickModes(for:)`. For Rover and Boat also Loiter (mode 5), which that list lacks.
- Mode names always from `ArduPilotModes`; an unknown vehicle type has no list, and applying is then disabled.
- The menu starts at the vehicle's current mode and follows it when the vehicle changes mode, so an old choice is not applied later by accident.
- **BUG-040**: an open menu that is redrawn by telemetry loses taps. Wrap the menu in `Steady(key:) … .equatable()`; the key holds all it shows (selection and vehicle type).

### 3.4 Arming
- Never one tap. Each confirmation has a Cancel choice. Both actions use a system `alert` (the UI tests look for alerts, and the drawer may close under a popover).
- The disarm alert offers normal disarm and force disarm. It must say that force disarm stops the motors in flight and the vehicle falls: only for an emergency.
  ArduPilot refuses a normal disarm in flight; the refusal appears in the result line.
- Once the disarm alert is open, *Force disarm* must always be sent when tapped, also if the heartbeat was lost meanwhile. For all other alerts, check the conditions of 3.2 again when the
  pilot confirms, and send nothing if they no longer hold (say so).

### 3.5 Guided takeoff (Copter only; hidden for other firmware)
Enabled only when: ready, armed, the vehicle is in Guided (`ArduPilotModes.guided(for:)` equals `vehicle.customMode`), the field holds a valid number, and the height that will be sent
passes `ActionLimits.takeoff`. Tell the pilot the order: Guided, arm, takeoff. The height in the alert is the height that is sent (after the cap, 3.7).

### 3.6 Change altitude
Enabled only when: ready, in Guided, the vehicle position is known **and not stale** (`vehicle.positionStale`), valid number, `ActionLimits.altitude` passed.
Reason (P-10): the command carries a latitude and longitude, so an old position would send the vehicle sideways. `guidedGoTo` refuses during a mission transfer (CA-03) and puts
the reason in `mission.banner`; the pilot must see it (the Fly map shows that banner).

### 3.7 Beginner cap (safety, P-01)
Active when `PilotSettings.shared.capActive` and the vehicle is a **Copter**. Then the values that are **sent** are at most `PilotSettings.capAltitude` (30 m; takeoff and change altitude) and
`PilotSettings.capSpeed` (5 m/s). Clamping only the display is not enough: the setpoint card and the Fly dock share the stored values. The clamp does not change what the pilot
typed; labels, alerts and results show the clamped value. The page says that the cap is on, with both limits, and offers `PilotSettings.capTakeoffPresets` (3, 5, 10 m) as one-tap heights.
Without the cap the typed value is sent as it is.

### 3.8 Number fields
Use `DecimalField` with its `isValid` binding and a decimal keypad. While the text is empty or invalid, the button that sends it is disabled; it must not send the earlier value while other text
is on screen (SIM-10, NT-09, FA-08). After typing, the field shows what was typed, also above the cap (BUG-041).
When the page appears, a stored value outside its `ActionLimits` range goes back to its default (BUG-006).

## 4. Fixed names

| Kind | Exact |
|---|---|
| UserDefaults, Double | `actions.takeoffAlt` (default 10), `actions.speed` (default 5), `actions.alt` (default 30). Shared with `FlyDock` and `LeftSetpointOverlay` |
| Accessibility identifiers | `actions.arm`, `actions.disarm` (TEST-031) |
| Button labels | `Arm`, `Takeoff`, `Change speed`; in the alerts `Arm`, `Take off`. Exactly one button labelled `Arm` on the page. The dock uses other labels on purpose |
| Alert title | contains `Take off to <whole number> m` |
| Fields | placeholder (title) `m` for heights and `m/s` for speed. Takeoff height comes before the altitude field in reading order: the tests take the first and the second `m` field |
| State text | a static text containing `ARMED` (capitals) only while armed. Do not write `DISARMED` in capitals: the test looks for `ARMED` inside labels |

Launch arguments used by tests: `-actions.takeoffAlt`, `-actions.speed`, `-actions.alt`; `-MPTab actions` opens the drawer (`FlyScreen`). This file reads no launch hook itself.

## 5. Window sizes, theme, redraw
- The drawer is 160 to 420 pt high and scrolls. Its width goes from about 310 pt (700 pt window) to over 600 pt: rows must wrap or stack, and no button text may be cut.
- Theme colours from `\.gcsTheme`; readable in Cockpit dark and Field daylight. Every button needs its own tap area (BUG-042: neighbours received the tap; `GCSButtonStyle` has it, a `.plain` button does not).
- Observe `VehicleModel`, not `FastTelemetry` (BUG-037): nothing here is a live number. The page then redraws about once a second.
- Whole numbers without grouping separators (BUG-036).

## 6. Sources
`https://mavlink.io/en/messages/common.html` (commands 22, 176, 178, 179, 246, 400, 512; MISSION_SET_CURRENT, MISSION_ITEM_INT, HOME_POSITION);
ArduPilot developer docs: "Arming and Disarming" (21196), "Copter Commands in Guided Mode", "Get and Set Home and Origin"; ArduPilot wiki pages on flight modes.
[CommandProtocol.md](CommandProtocol.md), [App-MissionStore.md](App-MissionStore.md), [ArduPilotConstants.md](ArduPilotConstants.md).

## 7. Tests
UI: `test_Z4_BUG006_persistedHugeTakeoffAltitude`, `test_BUG013_disconnectWhileArmedAsksFirst`, `test_P01_*` (5), `test_SIM10_decimalInputSpeedField`, `test_Z_NT09_decimalInputTwoMarksKeepsPrefix`;
harness: `probe_takeoff_alt_huge`, `arm_disarm`, `mode_change`. Screenshots `03-data-actions`, `31-rover-actions`.

## 8. Free choices
Grouping, order, wording, symbols, order of the modes in the menu, whether takeoff heights are offered as presets without the cap too, number of decimals of the speed in the result label.

## 9. Open points
1. New against the old file, from the reasons above: stale position blocks *Change altitude* (P-10 was fixed only in the setpoint card), and the second check when an alert is confirmed.
2. Mode buttons, including RTL and Land, act on one tap here, but the Fly dock asks for a slide for RTL. Kept as it was.
3. *Change altitude* was offered to every firmware. For Rover and Sub a positive height makes no sense: propose to show it only for Copter and Plane.
4. `actions.alt` defaults to 30 here and to 10 in the setpoint card. As long as nothing is stored, the two show different heights.
5. *Restart mission* has no confirmation; in Auto the vehicle turns to item 1 at once.
