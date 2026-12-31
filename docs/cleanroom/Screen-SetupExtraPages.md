# B-7 / Setup: App/UI/SetupExtraPages.swift

Target: `App/UI/SetupExtraPages.swift` (servo outputs, gyro/barometer/airspeed calibration, fixed-heading compass calibration, app settings), whose old
version was modelled on Mission Planner's configuration pages. Read [Screen-SetupView.md](Screen-SetupView.md) first: lock, rows, finite values,
`Steady`, themes and fixed names apply here too. **[changed]** marks differences from the old behaviour.

## 1. Interface
Used only by the rewritten `SetupView` files: `ServoPage()`, `OtherCalPage()`, `PlannerSettingsPage()` (pages) and `FixedYawCalSection()` (a `Section` for the
`Form` of the compass page). No arguments, everything comes from the environment. Everything else in the file is private.

Needs: `ParameterStore`, `FastTelemetry` (servo values only), `VehicleModel`, `CalibrationStore`, `SpeechAlerts`, `CommandCenter`; `PlannerSettings.shared`, `CustomTileServerSection`,
`ParamDocsSettingsSection`, `AboutLegalSheet`.

## 2. Servo outputs (page `servo`)

- One card for each output n = 1...16 for which `SERVOn_FUNCTION` is reported. No parameters yet: waiting. Parameters but no such output: say so.
- Live value: `fast.servoOutputs[n - 1]` in µs with a bar over 800...2200 (clamped). 0 or outside the array: a dash. No thousands separator (BUG-036).
- Settings per output, each shown only if reported:

| Parameter | Control | Written |
|---|---|---|
| `SERVOn_FUNCTION` | menu with code and label from the downloaded documentation; the present value is added if it is not in the list | at once |
| `SERVOn_MIN`, `SERVOn_TRIM`, `SERVOn_MAX` | number field with caption | on Return only |
| `SERVOn_REVERSED` | switch, 1 or 0; any value but 0 counts as on | at once |

- Without a value list for the function, show the raw value. **[changed]** Let the user edit it as a number, as on the other pages.
- Number fields: "," or "." as decimal mark, finite numbers only. Invalid or unchanged text writes nothing and goes back to the vehicle's value. A new
  value from the vehicle replaces the text. **[changed]** Leaving the field without Return also restores the vehicle's value, so that no unwritten number stays
  on screen as if it were set.
- **All controls are write-locked**, also Return in a field that had the focus when the vehicle was armed. These settings decide which output drives a
  motor. An earlier version left this page open while armed; a review rejected it.
- Tell the user when values are written (Return, or at once), and that a function change may need a reboot.
- Option codes can be non-finite: no trapping conversion.
- Pending writes are visible for each parameter.
- Redraw (BUG-037, BUG-040): the live value changes several times a second. Only the small view with bar and value observes `FastTelemetry`; the card with
  the menu does not. The menu is in `Steady`, keyed by parameter name, value and the texts of all options.
- Narrow windows: menu, three fields and the switch do not fit in one line next to the rail below about 900 pt. Let them wrap.
- Accessibility: the fields and the switch are labelled with their parameter name; bare captions ("Min") are not enough with 16 outputs.

## 3. Other calibrations (page `othercal`)

| Section | Call | Sends | Condition | Instruction |
|---|---|---|---|---|
| Gyroscopes | `calibrateGyro()` | 241, param1 = 1 | not armed | keep the vehicle completely still for a few seconds |
| Barometer | `calibrateBaro()` | 241, param3 = 1 | not armed | on the ground, before arming; sets the ground pressure |
| Airspeed | `calibrateAirspeed()` | 241, param3 = 1 | not armed; section only if `ARSPD_TYPE` is reported and not 0 | cover the pitot tube from the wind first |

Each command is sent exactly once per tap (`CalibrationStore` uses the send-once path, because a repeat restarts the calibration). Disable the buttons while armed. The answer is
in the result strip. Show the newest 6 `vehicle.messages`.

## 4. Compass calibration at a known heading (`FixedYawCalSection`)

For vehicles that are too big to rotate. The pilot points the vehicle at a known **true** heading and types it.

- Field in degrees with the title `deg` (`DecimalField` with `isValid`). It starts with the present yaw, rounded to 0.1. A button takes over the present heading.
  **[changed]** Bring both into 0 <= heading < 360 after rounding: 359.96 became 360 and disabled the button.
- Calibrate: `calibrateFixedYaw(heading:)` (MAV_CMD_FIXED_MAG_CAL_YAW, 42006; param1 heading, compass mask and position 0 = all compasses, vehicle position).
- Disabled if the vehicle is armed, `vehicle.position` is nil, the text is invalid, or the heading is below 0 or not below 360.
- Warn that the present compass heading is only a starting point and is wrong before the calibration, so the real one must be typed. Reboot
  afterwards.
- Do not observe `FastTelemetry` for the heading; read it on appearance and on tap. The section must not overwrite what the pilot is typing.

## 5. App settings (page `planner`, title "Planner settings", works without a vehicle, not locked)

| Setting | Binding | Stored under (by the model, not here) |
|---|---|---|
| Distance unit | `PlannerSettings.shared.distanceUnit`, all cases, shown with their raw value | `planner.distanceUnit` |
| Speed unit | `speedUnit` | `planner.speedUnit` |
| Altitude unit | `altitudeUnit` | `planner.altitudeUnit` |
| Voice alerts | `SpeechAlerts.enabled` from the environment, the same switch as the speaker symbol in the top bar. Do not use `PlannerSettings.speechEnabled` (same key, but the voice would not follow) | `speech.enabled` |
| Keep the screen awake while connected | `keepScreenAwake` | `planner.keepAwake` |

- A preview line with `distance(1500)`, `speed(10)`, `altitude(100)`.
- Say that parameters and setup values are always in the vehicle's own units.
- Call `settings.setConnected(commands.isAttached)` when the page appears and when `isAttached` changes (it controls the screen lock).
- Then `CustomTileServerSection()` (the only map source besides Apple Maps, LIC-07/08) and `ParamDocsSettingsSection()` (download of parameter descriptions, LIC-03). Both
  are complete sections with their own identifiers; put them in the same `Form`.
- A button with the identifier `settings.about` opens `AboutLegalSheet()` as a sheet (version, privacy, safety notice, licences, trademarks). App Review needs it; keep it easy to
  find.
- The unit menus in `Steady`, keyed by their value.

## 6. Fixed names
Identifier `settings.about`; field title `deg`. No launch hook and no key of its own. `test_SG2` opens the page by its title; `scripts/sim_screenshots.sh` opens
`servo`, `othercal`, `planner`.

## 7. Sources
common.xml: MAV_CMD_PREFLIGHT_CALIBRATION, SERVO_OUTPUT_RAW; ardupilotmega.xml: MAV_CMD_FIXED_MAG_CAL_YAW. ardupilot.org: Servo output functions, SERVOn parameters, Compass
calibration ("large vehicle MagCal"), Airspeed calibration.

## 8. Free choices
Layout of an output card, wording, icons, order of the sections, field widths.

## 9. Open points
None that need the lead, apart from the **[changed]** items.
