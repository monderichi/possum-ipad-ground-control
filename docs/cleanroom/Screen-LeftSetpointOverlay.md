# B-7 Display: App/UI/LeftSetpointOverlay.swift

The target's "change speed" and "change altitude" actions were modelled on Mission Planner's; the card itself is the project's own design.

Role: the card at the top left of the Fly map with which the pilot sets a target speed and a target altitude (copter) or depth (sub).
**This file sends flight commands.** Moving a slider or tapping a preset sends nothing; only an Apply or Save button does.

## 1. Interface

`LeftSetpointOverlay(maxBodyHeight: CGFloat)`, default 300. Used by `App/UI/FlightMapView.swift`, 12 pt from the left and 56 pt from the top of the map.

Environment available: `VehicleModel`, `FastTelemetry`, `CommandCenter`, `LinkManager`, `MissionStore`, `ParameterStore`, `\.gcsTheme`, `\.gcsWindow`; `PilotSettings.shared` for the beginner cap.

Members it needs: `ArduPilotModes.guided(for:)`, `MAVType(rawValue:)?.firmware`, `ActionLimits.speed/.altitude.ok(_:)` (`ActionsView.swift`),
`commands.command(_:params:label:)`, `commands.send`, `commands.isAttached`, `commands.lastResult`, `commands.lastResultOK`, `mission.guidedGoTo(_:altitude:)`, `mission.banner`,
`params.params`, `params.set(_:_:)`, `params.isAttached`, `link.isReplaying`, `vehicle.position`, `vehicle.positionStale`.

## 2. Content per vehicle

| | Copter | Rover, boat | Sub |
|---|---|---|---|
| speed range, step (m/s) | 0...20, 0.5 | 0...12, 0.5 | 0...3, 0.1 |
| speed presets | 2, 5, 10, 15 | 1, 2.5, 5, 8 | 0.5, 1, 1.5, 2.5 |
| second value | altitude 0...120 m, step 1 | none; say that this vehicle has only speed control | depth -100...0 m, step 0.5 |
| its presets | 10, 25, 50, 100 | | 0, -5, -15, -30, -50 |
| extra | fence warning | save as `CRUISE_SPEED` | |

Any other firmware (plane, tracker, unknown, and before a vehicle is connected): **show nothing**.

Each value has: its name, the current telemetry value next to the target, a slider, a minus and a plus button (one step, stopping at the range ends), the presets
(the active one highlighted), and its own Apply button. Speed comes before altitude or depth. "Current" is `fast.groundspeed` for speed and `fast.relativeAltitude` for altitude and
depth (ArduSub reports height relative to the surface, negative below, the same sign as the target).

The card also shows the last command result (`commands.lastResult`, up to two lines, in the warning colour when `lastResultOK` is false), its own short notes from section 4, and,
collapsed, a small button with the current targets (depth instead of altitude for a sub, speed only for a rover).

## 3. Limits

- **Beginner cap** (`PilotSettings.capActive`, copter): speed at most `capSpeed` (5 m/s), altitude at most `capAltitude` (30 m). The cap limits what can be **requested**, not only
  what is shown. Slider ends follow it, a preset above it gives the cap value, and the card says that the cap is active.
- **P-01**: `actions.speed` and `actions.alt` are shared with the Actions drawer, where 15 m/s or 100 m can be typed. The card once sent those values under a "cap active" label. Therefore:
  1. the value shown, checked and **sent** is always the stored one limited to the active range, computed again at the moment of sending;
  2. a stored value outside the range, or not finite (then 5 m/s, 10 m), is written back corrected: on appearing, and whenever the value, the cap or the vehicle type changes. Nothing is written back while the card shows nothing.

  Rule 1 must hold without rule 2: launch arguments override the store so that writing back has no effect, and `test_P01_storedValuesAboveCapClampedAtSendTime` tests exactly that.
- In Pro mode a value inside the range is sent as it is (`test_P01_proModeSendsTypedValue`: 12 m/s).
- Before sending, `ActionLimits` must accept the value (finite; speed 0.1...50 m/s, altitude 1...1000 m). So a target of 0 m/s or 0 m cannot be applied.
- Depth is never above 0: 0 is the surface, and a positive value would command a height above it. Check it again when sending. Depth is not stored; it starts at 0 with the view.

## 4. Sending

**Ready** = `commands.isAttached` and `vehicle.heartbeatAlive` and not `link.isReplaying`. Without it every Apply and Save button is disabled. FA-02: in demo or replay the replayed heartbeat made the buttons look
usable, and each tap ended in a failure. Every condition below disables the button **and** is checked again when sending: the state can change between redraw and tap.

| Button | Also requires | Sends |
|---|---|---|
| Apply speed | valid speed | `MAV_CMD_DO_CHANGE_SPEED` (178): param1 = 1 (ground speed), param2 = speed in m/s, param3 = -1 (throttle unchanged), param4 = 0. Through `commands.command`, so it is repeated until COMMAND_ACK and its result shown. The label names the speed |
| Apply altitude (copter) | GUIDED mode; position known and not stale; valid altitude | `mission.guidedGoTo` with the vehicle's **current** position and the target altitude: one MISSION_ITEM_INT, NAV_WAYPOINT, relative altitude, `current = 2`. Sent once. If it returns false, show the reason from `mission.banner`; otherwise a short note that it was sent |
| Apply depth (sub) | GUIDED mode; position known and not stale; system id known; depth <= 0 | one `SET_POSITION_TARGET_GLOBAL_INT`, below |
| Save as `CRUISE_SPEED` (rover) | **disarmed**; `params.isAttached`; speed > 0 | `params.set("CRUISE_SPEED", speed)`; the parameter store confirms and retries. Note that the write was requested |

- Speed needs neither GUIDED nor a position, and is allowed armed or not.
- **P-10**: with an old position, an altitude or depth change would also send the vehicle sideways to that old point. While `vehicle.positionStale`, both buttons are disabled and the card says so with a text that contains
  `Position data is stale`. They work again when the position is fresh.
- Outside GUIDED the card says that altitude or depth targets are only sent in GUIDED (for a sub also that ALT_HOLD keeps the current depth).
- `CRUISE_SPEED` is a stored parameter that changes later behaviour, so it is never written while armed.
- There is no confirmation dialog: choosing a value and pressing Apply are two steps, and nothing may cover the map in flight.

**Depth message** (SET_POSITION_TARGET_GLOBAL_INT, id 86): `time_boot_ms` 0, `lat_int`/`lon_int` = current position in degrees x 1e7, `alt` = target depth as a height (**5 m deep is alt = -5**), `coordinate_frame` = 6
(MAV_FRAME_GLOBAL_RELATIVE_ALT_INT), `type_mask` = 4088, `target_system` = `vehicle.systemID`, `target_component` = `vehicle.componentID`, all else 0.
- 4088 = use x, y and z; ignore velocity (8, 16, 32), acceleration (64, 128, 256), force (512), yaw (1024) and yaw rate (2048). Review GUI-1: ArduSub in GUIDED silently drops a target in which x and y are ignored, so a depth-only mask did nothing while the card said "sent".
- It goes out once, through `commands.send`. **That path does not refuse in demo or replay by itself**, so the check above is the only guard.
- ArduSub does not acknowledge this message: say that it was sent and will not be confirmed, never that it was reached.
- Convert the coordinates so that no value can trap (BUG-003, BUG-004).

**Fence warning** (copter): when `FENCE_ENABLE` is known and not 0, `FENCE_ALT_MAX` is known, and the target altitude is above it, warn in amber with the limit in metres that the fence will act. It does not block Apply. If the parameters are not loaded, say nothing.

## 5. Open or collapsed, sizes

- FA-01: collapsed by default when `window.isNarrow`, open otherwise. The pilot's Show or Hide overrides that until the view goes away; it is not stored.
- Card width 244 pt; the banners on the map start 262 pt from the left. In narrow windows they start at 210 pt, so the collapsed button must end before that (at most about 195 pt wide).
- The part below the header is at most `maxBodyHeight` high, but never less than 120 pt and never more than 300 pt; in a short window at most 200 pt, and 150 pt while replaying (the replay bar takes room). Header and padding add at most about 60 pt. Otherwise the card reaches the flight display, which lies on top and hid *Apply altitude*.
- SIM-1: *Apply altitude* was cut off. If the content does not fit, it scrolls with a visible indicator; if it fits, it does not scroll.
- Floating `.gcsPanel()` card in both themes, text in the theme's readable accents (`skyText`, `greenText`, `amberText`).

## 6. Redraw and touch

- BUG-037: only the small "current value" texts observe `FastTelemetry`. The card itself must not redraw at 10 Hz, which would also disturb a slider being dragged.
- **BUG-042, safety**: on an iPad mini, tapping a preset selected its neighbour every time (25 m gave 50 m). Every preset, minus and plus button needs its own full tap area (`.contentShape(Rectangle())` on the label), and areas must not overlap. Make them as large as the width allows, not smaller than 26 x 24 pt.

## 7. Fixed names

| Kind | Name |
|---|---|
| identifiers | `setpoint.pill` (collapsed button), `setpoint.hide`, `setpoint.card`, `setpoint.apply`, `setpoint.apply.alt`, `setpoint.apply.depth`, `setpoint.saveCruise` |
| button texts (tests fall back to them) | `Apply speed`, `Apply altitude`, `Apply depth` |
| slider labels | `Target speed`, `Target altitude`, `Target depth` |
| slider values | the number, a space, the unit; one decimal for speed, shortest form for the others (`5.0 m/s`, `25 m`, `-5 m`) |
| minus and plus | labels `Decrease` and `Increase` |
| presets | the label is the shortest number with an ASCII minus: `2.5`, `10`, `-5` |
| other labels | `Show speed and altitude card` on the collapsed button, `Collapse speed and altitude card` on Hide |
| current value | a static text of its own of the form `Now 9.8` (one decimal); `PiLinkUITests` waits for `Now 9.` or `Now 10.` as the altitude |
| note | contains `Position data is stale` |
| defaults keys | `actions.speed` (Double, m/s, default 5), `actions.alt` (Double, m, default 10); both used as launch arguments by tests |

- `setpoint.card` is an accessibility container: as a plain identifier it replaced those of the buttons inside.
- `test_setpointPresets_selectTheirOwnValue` takes the first button with a given label for speed and the last for altitude or depth, so the reading order of the two blocks is fixed.
- Numbers use `.` and no grouping separators in every locale.

## 8. Sources
mavlink.io/en/messages/common.html: MAV_CMD_DO_CHANGE_SPEED, SET_POSITION_TARGET_GLOBAL_INT, POSITION_TARGET_TYPEMASK, MAV_FRAME, MISSION_ITEM_INT.
ardupilot.org: "Copter Commands in Guided Mode" (dev docs), Rover parameter `CRUISE_SPEED`, Copter `FENCE_ENABLE`, `FENCE_ALT_MAX`. Harness scenario `nc_setpoint_messages` checks the messages.

## 9. Free choices
Arrangement inside the card, icons, colours of the blocks, captions, note wording, how the cap and the range ends are shown, whether presets above the cap are disabled or limited. The ranges and presets are the project's own and tested: keep them.

## Open points
- In Pro mode, too, rule 2 writes the card's range back into the shared keys. So with the Fly screen open, the Actions drawer cannot keep more than 120 m or 20 m/s (rover 12, sub 3), although `ActionLimits` allows more. That is the present, conservative behaviour; the lead may want separate keys.
- With `actions.alt` never stored, the Actions drawer shows its own default (30 m) and this card 10 m.
- The depth target starts at 0, so Apply depth without choosing a value sends a sub to the surface. Starting at the current depth would be safer, but changes behaviour.
