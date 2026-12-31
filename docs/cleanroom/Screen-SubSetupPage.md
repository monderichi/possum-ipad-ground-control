# B-7 / Setup: App/UI/SubSetupPage.swift

Target: `App/UI/SubSetupPage.swift` (page `subsetup`, "ROV setup", ArduSub only), whose old version was modelled on Mission Planner's ArduSub configuration. Read
[Screen-SetupView.md](Screen-SetupView.md) first; the page is locked while armed.

## 1. Interface
`struct SubSetupPage: View`, no arguments, used by `SetupView`. Needs `VehicleModel`, `FastTelemetry` (depth comes from there), `ParameterStore`. Uses `ParamAutoRow(name:)`.

## 2. Live
- Depth: `vehicle.depth` in metres, two decimals, positive below the surface. The page must observe `FastTelemetry`, or the value stands still (BUG-037).
- Water temperature: `vehicle.waterTemperature` in °C, one decimal; nil = a dash.
- Leak: if `vehicle.leakDetected`, red and exactly `LEAK DETECTED` (UI test); else say that **no leak was reported** (not "no leak": without a detector nothing is
  reported).
- With a leak: a button to clear the warning, `vehicle.clearLeak()`. It only resets the display and sends nothing. It works while armed: a leak matters most then.
  A new message of the vehicle shows the leak again.

## 3. Parameters
Automatic rows. Rows that the vehicle does not report are left out; a group without rows shows no heading.

| Group | Parameters |
|---|---|
| Frame | `FRAME_CONFIG` |
| Pilot gains | `JS_GAIN_DEFAULT`, `JS_GAIN_MAX`, `JS_GAIN_MIN`, `JS_GAIN_STEPS`, `JS_THR_GAIN`, `JS_LIGHTS_STEPS` |
| Depth and speed | `SURFACE_DEPTH` (cm, negative), `PILOT_SPEED_UP`, `PILOT_SPEED_DN` (cm/s), `WP_SPD_DN` (m/s), older `WPNAV_SPEED_DN` (cm/s) |
| Failsafes | `FS_LEAK_ENABLE`, `FS_PRESS_ENABLE`, `FS_PRESS_MAX` (Pa), `FS_TEMP_ENABLE`, `FS_TEMP_MAX` (°C), `FS_PILOT_INPUT`, `FS_PILOT_TIMEOUT` (s), `FS_GCS_ENABLE`, `FS_EKF_ACTION` |
| Leak detectors | `LEAK1_PIN`, `LEAK1_LOGIC`, `LEAK2_PIN`, `LEAK2_LOGIC`, `LEAK3_PIN`, `LEAK3_LOGIC` |
| Buttons, short press | `BTN0_FUNCTION`...`BTN15_FUNCTION` |
| Buttons with shift | `BTN0_SFUNCTION`...`BTN15_SFUNCTION` |

- ArduSub 4.7 still has `PILOT_SPEED_UP` and `PILOT_SPEED_DN` in cm/s, while its waypoint speed is in m/s (`WP_SPD_DN`). Copter renamed both. Always show the unit; never convert.
- `BTNn_SFUNCTION` is the function of the button **while the shift mode is on** (ArduPilot documentation), not a long press as the old page said. Name it
  so **[changed]**.
- If `FRAME_CONFIG` is not reported, say that the parameters must be loaded first and that only existing ones are shown.

## 4. Redraw, sizes, names
- Depth changes several times a second and there are up to 60 rows with menus. Keep the live group in a view of its own, so that the rows are not redrawn
  (BUG-037, BUG-040). Build the rows lazily (`Form`/`List`).
- Fixed: the rail title `ROV setup`, the text `LEAK DETECTED`. No identifier, key or launch hook of its own.

## 5. Sources
ardupilot.org/sub: Parameter list, Joystick button functions, Failsafes, Leak detectors; common.xml: VFR_HUD, SCALED_PRESSURE2, STATUSTEXT.

## 6. Free choices
Wording, order of groups, whether button groups are collapsible.

## 7. Open points
None.
