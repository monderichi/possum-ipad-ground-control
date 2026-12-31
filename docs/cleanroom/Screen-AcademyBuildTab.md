# Screen: Novice Academy, tab "Build & PIDs" (new file `App/UI/AcademyBuildTab.swift`)

Target: the last tab of the Novice Academy, until now inside `App/UI/NoviceAcademyView.swift`. It shows suggested first settings for a copter,
which came from Mission Planner's calculator. The numbers now come from [Screen-InitialTune.md](Screen-InitialTune.md). The rest of the Academy
stays as it is.

## 1. Interface

| Declaration | Used by |
|---|---|
| `struct AcademyBuildTab: View`, `AcademyBuildTab()` | `NoviceAcademyView`, for its last tab |

Environment objects: `VehicleModel`, `ParameterStore`; environment value `gcsTheme`. The parent provides the scroll view, padding, 14 pt spacing,
the group box style (`AcademyGroupBoxStyle`), the green tint and the theme colours: use `GroupBox` for the cards, and no scroll view of its own.
The tab button with its text (`6. Build & PIDs`) stays in the parent.

Members needed: `InitialTune.Chemistry`, `InitialTune.suggestions(propInches:cells:chemistry:has:)`; `ParameterStore.params`, `metadata`,
`downloadState`, `isAttached`, `banner`, `setMany(_:reason:)`; `VehicleModel.armed`, `vehicleType`; `MAVType(rawValue:)?.firmware`;
`AgentReportExporter.fmt`, `deltaPercent`; `Steady`.

## 2. Purpose and content
1. **Presets** for common builds. Generic classes only, named by propeller size and cell count. **No manufacturer, product or model names**
   (RA-24). The clean side chooses them; each must lie inside the sizes for which there are published values. A preset fills in propeller, cells
   and chemistry; it neither calculates nor writes.
2. **Propeller and battery**: propeller diameter 3.0 to 30.0 inch in steps of 0.5; 1 to 14 cells; chemistry from `Chemistry.allCases` by
   `rawValue`. The unit tests and the harness probe run over exactly these choices, so change both together.
3. **Frame, ESC and GPS, for information only**: pick a type and see which ArduPilot parameters go with it. Say clearly that nothing here is
   written, that these need a reboot, and that they are set in Setup with the propellers off.
4. **Calculate**, then a table: parameter, value on the vehicle now, suggested value, change in percent.
5. **Apply** the values to the vehicle.
6. Say where the suggestions come from (ArduPilot's public tuning guide) and that they are a starting point, not a finished tune.

## 3. Behaviour

### 3.1 Table
- `suggestions` gets a closure that says whether the connected vehicle reports a name. It returns the vehicle's own names and units: ArduCopter 4.7
  has `ATC_ACC_R_MAX`, `ATC_ACC_P_MAX`, `ATC_ACC_Y_MAX` in deg/s/s where older ones have `ATC_ACCEL_R_MAX`, `ATC_ACCEL_P_MAX`, `ATC_ACCEL_Y_MAX` in
  cdeg/s/s. Do not convert again.
- `InitialTune` leaves out parameters without a published value. The table shows only what it returns. When something is missing for the chosen
  size, say that there is no published value for it; when nothing at all is returned, say so instead of doing nothing.
- A parameter that the vehicle does not report is shown without a current value and is not written.
- A suggestion outside the range in the downloaded descriptions is marked in the theme's amber, with an explanation to check it before writing
  (P-06). Without descriptions there is no marking.
- **The table is never stale** (review GUI-1, item 6): any change of propeller, cells or chemistry, also by a preset, clears it. Clear it too (new
  here) when the vehicle is detached or replaced, or its parameters are downloaded again: names, units and current values may then be wrong.
- NaN, infinite or huge parameters from the vehicle must not crash the tab (P-09).

### 3.2 Apply
- Enabled only when all hold: there are values to write; the vehicle is disarmed; the parameter download is **complete**; the vehicle is a copter
  (`firmware == .copter`). Otherwise show the reason: locked while armed, download the parameters first, or only for ArduCopter.
- The button shows how many values it writes and leads to a question. The question repeats the number, asks the pilot to check the values, and
  warns that a bad filter or battery value can make the drone fly badly. Nothing is written without that confirmation.
- Check all conditions again on confirmation (P-11: the vehicle can be armed while the question is open).
- Write with one `store.setMany`, containing only rows the vehicle reports. The store saves an automatic snapshot first, and stops the rest of the
  queue if the vehicle arms (NT-01).
- If it returns false, nothing was written: show the reason from `store.banner` (armed, or replay/demo, FA-02). Clear an old note when the inputs
  change.
- Never write the frame, ESC or GPS parameters, never arm, never change the mode: the Academy is a teaching screen.

### 3.3 Frame, ESC and GPS information
The parameters it explains: `FRAME_CLASS`, `FRAME_TYPE`; `MOT_PWM_TYPE`, `SERVO_BLH_AUTO`, `INS_HNTCH_MODE`; `GPS1_TYPE`, `SERIAL3_PROTOCOL`,
`CAN_P1_DRIVER`, `CAN_D1_PROTOCOL`.
Which types are offered is a free choice (suggestion: the common quad, hexa and octa layouts and a coaxial Y6; PWM and DShot with and without
telemetry; serial GNSS, DroneCAN GNSS, optical flow).
**Look up every value in the ArduPilot parameter reference**; do not take them from anywhere else. Points to check there: bi-directional DShot
needs its own channel mask (`SERVO_BLH_BDMASK`), which must be named if that type is offered; the serial port of the GPS depends on the board
(`SERIAL3` is only the usual one); older firmware calls the first GPS `GPS_TYPE`. No brand names, except where ArduPilot's own option name is needed
to find the setting.

## 4. Fixed names
- Accessibility identifier `academy.build.apply` on the Apply button.
- UI tests find the tab button by a label containing `Build` (in the parent) and open the tab with NaN and huge parameters (`test_P09_*`).
- UserDefaults, launch hooks: none. `-MPScreen novice` opens the Academy on its first tab.

## 5. Sizes, theme, redraw
Works from 590 pt wide; the table must not cut parameter names (up to 16 characters) or break heading words. Menu pickers are wrapped in `Steady`
with everything they show in the key (BUG-040). Observe `ParameterStore` and `VehicleModel` only. Text colours work in both themes.

## 6. Sources
ardupilot.org parameter reference (Copter) and the pages in [Screen-InitialTune.md](Screen-InitialTune.md).

## 7. Free choices
Presets, starting selection, layout, wording, which hardware types are explained, whether the table groups filters, acceleration and battery.

## 8. Open points
- The tab stays usable in Novice mode, although raw parameters are locked there. The confirmation, the disarmed rule and the automatic snapshot are
  the guard. The lead may want to require Pro for Apply.
- `testing/GUI_ROUND1_MAC_CHECKS.md` G14 lists old results of the calculator and needs new ones after integration.
