# B-7 / Setup, part 1: App/UI/SetupView.swift (shell, lock, parameter rows)

Target: `App/UI/SetupView.swift`, whose old version was modelled on Mission Planner's setup screens. It is large, so the spec has three parts:

| Part | Content | Suggested new file (all in `App/UI/`) |
|---|---|---|
| 1, this file | Interface, page catalogue, screen shell, armed lock, form look, generic parameter rows and pages | `SetupView.swift` (shell, catalogue), `SetupLock.swift` (lock, form look), `SetupParamRows.swift` |
| 2, [Screen-SetupView-Calibration.md](Screen-SetupView-Calibration.md) | Accelerometer, compass, radio, flight modes, **motor test** | `SetupCalibrationPages.swift`, `SetupMotorTestPage.swift` |
| 3, [Screen-SetupView-Vehicle.md](Screen-SetupView-Vehicle.md) | Pre-arm, frame, fence, battery, logs, and the parameter tables of the list pages | `SetupVehiclePages.swift`, `SetupParamLists.swift` |

`project.yml` takes every file under `App/`, so new files need no registration. Part 1 applies to every Setup page, also those of
[SetupExtraPages](Screen-SetupExtraPages.md), [RoverSetupPage](Screen-RoverSetupPage.md), [SubSetupPage](Screen-SubSetupPage.md) and
[SetupMotorDirPage](Screen-SetupMotorDirPage.md).

Marks used in all Setup specs: **[changed]** = on purpose different from the old behaviour (a defect found while the spec was written);
the lead can veto it, see "Open points". Everything else must behave as described because the app does so today.

## 1. Interface

### 1.1 Used by files that are not rewritten
| Declaration | Call sites |
|---|---|
| `struct SetupView: View`, no arguments | `RootView.swift` (workspace switch, screen `.setup`) |
| `extension View { func gcsFormStyle() -> some View }` | `LogReviewView`, `InspectorView`, `ParamEditViews`, `PlanView`, `AboutLegalView`, `DiagnosticsView`, `SetupBackupsPage` (its sheet) |
| `extension View { func writeLocked() -> some View }` | `SetupAlignmentPage`, `SetupOSDVTXPage` (twice), `SetupEasyConfigPage` (twice) |

Nothing outside Setup uses a page type, the page catalogue or the parameter rows. `testing/harness` only names them in comments and
repeats some expressions, it does not compile this file.

### 1.2 Between the rewritten files (names fixed so that the parts fit together)
| Declaration | Declared in | Used by |
|---|---|---|
| `struct ParamOptionRow: View`, `init(name: String)` | SetupView | RoverSetupPage |
| `struct ParamAutoRow: View`, `init(name: String)` | SetupView | RoverSetupPage, SubSetupPage |
| `ServoPage()`, `OtherCalPage()`, `PlannerSettingsPage()`, `FixedYawCalSection()` | SetupExtraPages | SetupView (the last one inside the compass page) |
| `RoverSetupPage()`, `SubSetupPage()`, `MotorDirectionPage()` | their own files | SetupView |

### 1.3 Existing pages the shell shows (they stay; all have an initialiser without arguments)
`SetupFlightConditionsPage`, `EasyConfigPage`, `AlignmentPage`, `OSDPage`, `VTXPage`, `RatesPage`, `FieldCLIPage`, `BackupsPage` (the last one is
rewritten by the Params group under the same name). They get their objects from the environment.

### 1.4 What the shell uses
Environment objects (injected by the app, do not create them): `VehicleModel`, `FastTelemetry`, `ParameterStore`, `CommandCenter`, `CalibrationStore`, `LogStore`,
`SpeechAlerts`. Environment values `\.gcsTheme`, `\.gcsWindow`. `AppNavigation.shared`, `LaunchHook`, `Steady`, `DecimalField`,
`finiteInt`, `finiteUInt32`, `CopterParamNames`, `ParamFile.formatValue`, `ArduPilotModes`, `MAVType.firmware`.

## 2. Page catalogue

Each page has a **case name** (used by the launch hook and by `AppNavigation.requestedSetupPage`) and a **title** (used by the UI tests and in
the identifier). Both are fixed. The icon is free (SF Symbols available on iOS 16). C P R S T = Copter, Plane, Rover/boat, Sub, antenna
tracker; "?" = no vehicle yet or an unknown type (`MAVType(rawValue:)?.firmware` nil or `.other`).

| Case name | Title | Stage | Shown for | Locked while armed | Content |
|---|---|---|---|---|---|
| `prearm` | Pre-arm & sensors | 1 | all | no | part 3 |
| `conditions` | Conditions & NFZ | 1 | all | no | `SetupFlightConditionsPage` |
| `easyconfig` | Easy configuration | 1 | all | yes | `EasyConfigPage` |
| `fence` | Geofence & max altitude | 1 | C P R ? | yes | part 3 |
| `battery` | Battery monitor | 1 | all | yes | part 3 |
| `failsafe` | Failsafe | 1 | C P R ? | yes | list page, part 3 |
| `alignment` | 3D alignment | 2 | all | yes | `AlignmentPage` |
| `accel` | Accelerometer | 2 | all | yes | part 2 |
| `compass` | Compass | 2 | all | yes | part 2 |
| `radio` | Radio calibration | 2 | all | yes | part 2 |
| `modes` | Flight modes | 2 | C P R ? | yes | part 2 |
| `motors` | Motor test | 2 | C R S ? | yes | part 2 |
| `motordir` | Motor direction | 2 | C ? | yes | `MotorDirectionPage` |
| `servo` | Servo output | 2 | all | **yes** | `ServoPage` |
| `othercal` | Other calibrations | 2 | all | yes | `OtherCalPage` |
| `serial` | Serial ports | 2 | all | yes | list page, part 3 |
| `frame` | Frame type | 3 | C ? | yes | part 3 |
| `roversetup` | Rover setup | 3 | R | yes | `RoverSetupPage` |
| `subsetup` | ROV setup | 3 | S | yes | `SubSetupPage` |
| `tuning` | Tuning | 3 | C P R ? | yes | list page, part 3 |
| `rates` | Rates & expo | 3 | C ? | yes | `RatesPage` |
| `osd` | FPV OSD | 3 | C P R ? | yes | `OSDPage` |
| `vtx` | VTX band & power | 3 | C P R ? | yes | `VTXPage` |
| `gps` | GPS | 3 | all | yes | list page, part 3 |
| `compasscfg` | Compass config | 3 | all | yes | list page, part 3 |
| `rangefinder` | Rangefinder | 3 | all but T | yes | list page, part 3 |
| `airspeed` | Airspeed sensor | 3 | P ? | yes | list page, part 3 |
| `flow` | Optical flow | 3 | C P R ? | yes | list page, part 3 |
| `logs` | DataFlash logs | 4 | all | no | part 3 |
| `backups` | Backups & diff | 4 | all | yes | `BackupsPage` |
| `cli` | Field CLI | 4 | all | no | `FieldCLIPage` (refuses its own writes while armed) |
| `planner` | Planner settings | 4 | all | no | `PlannerSettingsPage` |

- The servo page must be locked: it assigns, reverses and re-ranges outputs. It was once left open by mistake, and a pilot could have
  reassigned a motor output in flight.
- Stages, in this order: 1 pre-flight, 2 calibrate, 3 vehicle, 4 logs & app. A stage without visible pages is not shown. The order inside a
  stage is free, but `prearm` is the first page of the whole list: it is the default and the fallback.
- `planner` and `conditions` work without a vehicle. Every other page needs one.

**Novice level:** Setup has no Novice rule. All pages are visible and usable in Novice, and `PilotSettings` is not read here. The beginner cap
limits flight setpoints, not stored parameters. (The Field CLI refuses `set` in Novice by itself.) Do not add or remove such rules.

## 3. Screen shell

### 3.1 Layout
- Left: a rail with the pages grouped by stage. Right: a result strip (3.3), a heading with page title and stage, the armed banner (4), the page.
- The rail is on `theme.panelSolid`, the page on `theme.bg`, with a `theme.border` line between them. The selected row is tinted sky.
- Window sizes (FA-01: the app runs in Split View, Slide Over and Stage Manager windows, so layout follows `\.gcsWindow`, never the device):
  - `isCompact` (< 900 pt wide): the rail shows icons only and is as narrow as a comfortable touch target allows; stages are only separated
    visually. The page title stays visible in the heading.
  - otherwise: icon and title, stage names as headings.
  - Everything must be usable at 700 x 600 pt (the minimum window) and must not crash or push the content out of the window at 590 x 820 pt.
    Rows with several controls wrap or stack in narrow windows.
- The rail scrolls by itself. Build all rows at once, not lazily: the UI tests look for rows that are out of view.
- The rail must not be a `List`/`Form`: the UI tests take the *last* collection view on the screen as the page's list.
- Each row is a button whose whole area reacts to touch (BUG-042: a plain-style button without its own hit shape let a tap select its
  neighbour).

### 3.2 Which page is shown
- The selection starts with the page named by the launch hook `MPSetupPage` (`LaunchHook.string`, debug builds only, read once, never
  written), else `prearm`. An unknown name is ignored.
- `AppNavigation.shared.requestedSetupPage` (a case name, for example `"prearm"` from the top bar's pre-arm pill or a step of
  `EasyConfigPage`) selects that page. It works in both cases: Setup is already open, and Setup is created after the request (the value is
  still there). Then set it back to nil, after the current view update, not during it. An unknown name is only cleared.
- If the selected page does not exist for the connected firmware (another vehicle connected), show the first visible page, but keep the
  selection: it comes back with the matching vehicle.

### 3.3 Result strip
While `CommandCenter.lastResult` is not nil, it is shown above the page on every page, in green with a check symbol when `lastResultOK`, in amber
with a warning symbol otherwise. It is the only feedback for calibrations and motor tests ("Motor A test: accepted", "Demo / replay: commands
are not sent to any vehicle.") and `test_D6` looks for the word "accepted" in it.
**[changed]** Also show `ParameterStore.banner` on Setup pages that write parameters (its place is free). It carries every write result ("NAME = value",
"no answer from vehicle, not written", "not written, the vehicle is armed", replay refusal). Until now it was only visible on the
Params screen, so a failed write on a Setup page looked like a success.

### 3.4 No vehicle
If the page needs a vehicle and `CommandCenter.isAttached` is false, show a card that asks the user to connect, instead of the page. Because the page is
then gone, its unsaved state (props confirmation, capture, typed values) is gone too. That is wanted.

### 3.5 Heartbeat lost, demo, replay
- When the heartbeat stops but the link stays, `isAttached` stays true: pages stay open and show the last values. Commands are retried by
  `CommandCenter` and end with "no answer from vehicle". Motor pages have a stricter rule (part 2, section 5).
- In a log replay or the demo the pages open and show the replayed vehicle. `ParameterStore`, `CommandCenter` and `CalibrationStore` refuse every write and
  command with "Demo / replay: commands are not sent to any vehicle." (FA-02). The pages do not need their own check, but must not claim
  success afterwards: `ParameterStore.set` returns nothing, so check `blockedReason()` before saying "written"; `setMany` returns false when refused.

## 4. Armed lock

ArduPilot accepts PARAM_SET while armed. Setup must not change a flying vehicle.

1. While `VehicleModel.armed` is true and the page is marked "locked" in section 2, a red banner is above the page: a lock symbol, a text that says that the
   vehicle is armed and that writing settings is locked, and a button to disarm. Identifiers: `setup.armedLock` on the banner (a container, so that
   the button inside stays reachable) and `setup.armedLock.disarm` on the button.
2. The disarm button never disarms at once. It opens a confirmation dialog. Its text says that an airborne vehicle stops its motors and
   falls. The destructive choice calls `CommandCenter.arm(false)` (normal disarm, `force` stays false), the other one cancels.
3. While locked, all write, apply, save, calibrate, restore and test controls are disabled. **The page itself is not disabled**: a disabled scroll view does
   not scroll on iOS 16, and an armed pilot must be able to read all values. So the lock is passed down as an environment value (default
   false, true only while the page is locked and the vehicle armed), and a control opts in with `.writeLocked()`, which disables it when the value is
   true, in addition to any other `.disabled`.
4. `.writeLocked()` outside a locked page does nothing.
5. The lock takes effect and ends at once when `armed` changes, also inside a `Steady` container (put `.writeLocked()` outside of it, or make sure that the
   state still gets through) and for a menu or dialog that is already open.
6. Not locked on purpose: scrolling, cancel and reset buttons, reload/refresh, reading.
7. The lock is not the last guard. A dialog can be open when the vehicle is armed from the transmitter (P-11): `ParameterStore.set` / `setMany` refuse while
   armed, and drop queued writes when the vehicle arms (NT-01). Never pass `allowArmed: true` from a Setup page. Check `vehicle.armed` again in
   the action of every confirmation and tell the user when nothing was written.

## 5. Form look: `gcsFormStyle()`
For a `Form` or `List` (also inside a `NavigationStack` in a sheet): theme background instead of the system's, `theme.text` as text colour, sky tint, and the
system colour scheme set to the theme's (dark for `GCSTheme.isDark`), so that system controls stay readable when the app theme differs from the
iPad's. Rows should look like `theme.card`. Note: a row background set on the container has no effect in SwiftUI, only on rows or sections.
It must not change layout, behaviour or accessibility of the content. The shell applies it to every page.

## 6. Parameter rows

Common rules for all rows:
- A row is shown only if `ParameterStore.params[name]` exists. Lists name both old and new parameter names (ArduPilot 4.6 and 4.7) and rely on this.
- Value lists, bit names, units, ranges and display names come only from `ParameterStore.metadata`, that is the parameter documentation which the user
  downloads from ArduPilot (LIC-03: it is GPLv3 and must never be part of the app). Without it, rows show name and value. Do not add
  built-in descriptions.
- While `pendingNames` contains the name, show that the write is in progress.
- After a write the row shows what the vehicle reports, not what was asked.
- Values from the vehicle and from the downloaded documentation can be NaN, infinite or huge. A direct `Int(...)`/`UInt32(...)` of such a value crashes the app
  (P-09, FA-04). Use `finiteInt` / `finiteUInt32`, or exact conversions.
- Show the **parameter name** in every row: `test_names47_tuningPageShowsNewRowsWithUnits` looks for a text that contains `WP_SPD)`, so the
  heading of a number row ends with the name in parentheses, `… (WP_SPD)`.
- Setup rows write the raw parameter value. There is no unit conversion.

### 6.1 Choice from a list (`ParamOptionRow`)
- A menu picker titled with the parameter name. Each entry shows the numeric code and the label. If the present value is not in the list, it is added
  as an entry, so that the picker never shows an empty or wrong choice.
- A choice is written at once with `ParameterStore.set`. No extra confirmation.
- BUG-040: a menu that is redrawn while open loses taps (about 3 in 10 before the fix). Wrap it in `Steady(key:)`. The key holds everything that the menu shows or
  captures: name, value and the texts of all options (the documentation can arrive while the page is open).
- **[changed]** Without a value list the old picker offered only the present value, so FRAME_CLASS, FENCE_ENABLE and others could not be edited. Use the
  number row then, with a hint that descriptions can be downloaded under Planner settings or on the Params screen.

### 6.2 Bit mask
- One switch per documented bit, titled with the bit's label; the heading has the display name and the parameter name. Each change is written at once
  as the whole new mask. Other bits, also undocumented ones, keep their value.
- Bit numbers outside 0...31 in the downloaded file are ignored (FA-04).
- **[changed]** If the present value is not a valid mask (`finiteUInt32` is nil) or the new mask cannot be represented exactly in a `Float`, write nothing: show
  the raw value and say why. The old code took 0 and would have cleared the other bits.
- Without documented bits, use the number row.

### 6.3 Number
- A text field with the present value, the unit, and a "Write" button. It is written only with this button, not while typing, and not when the field loses
  focus. Return may write too.
- "," and "." both count as decimal mark (SIM-10: with a Greek locale "1.64" was once read as 164). Never a thousands separator, two marks are
  invalid, and only finite numbers are valid. `DecimalInputParse` does this.
- "Write" is disabled if the text is invalid or equals the present value, while a write is pending, and while locked.
- When the vehicle reports another value, the field shows it.
- Unit: from the metadata, else `CopterParamNames.unit(of:)`, else the fallback table in part 3. Its reason: 500 is a normal WPNAV_SPEED (cm/s, up to 4.6), but
  not a WP_SPD (m/s, 4.7), so the unit must always be on screen, also without downloaded documentation. The unit is a text of
  its own (exactly `m/s`), within 80 pt below the heading (UI test).
- If the metadata has a range, show it with the present value. A value outside the range is not refused (ArduPilot's ranges are advice), but
  may be marked.

### 6.4 Automatic row (`ParamAutoRow`)
Not reported: nothing. Value list: 6.1. Bits: 6.2. Else: 6.3. When the metadata arrives while the page is open, the row changes its kind.

### 6.5 List page (failsafe, tuning, rangefinder, airspeed, flow, GPS, compass config, serial)
- Input: a title, names in order, and a note. Content: automatic rows for the names, then the note. "Waiting for parameters" while `params` is empty.
- It must be a `Form` or `List` (UI tests swipe the last collection view of the screen).
- If parameters are loaded but none of the names exists, say so **[changed]** (it was an empty page).
- Where texts from the downloaded documentation are shown, add `ParamDocsAttribution` once per page.

## 7. Redraw rules
- BUG-037: high-rate values are in `FastTelemetry`. Only pages with live RC, servo, vibration or depth values observe it (part 2 and 3 name them). The shell,
  the rail and list pages must not.
- `VehicleModel` still publishes several times a second. Every menu or picker on a Setup page is in a `Steady` container.
- Do not observe `LinkManager`: its byte counters change every second, and each change would refresh all open menus.

## 8. Fixed names
| Kind | Value |
|---|---|
| Rail row identifier | `setup.<title>`, for example `setup.Battery monitor` (TEST-031) |
| Rail row accessibility label | exactly the title, also in the icon-only rail (BUG-035: VoiceOver read the symbol name "battery.75"). Tests find rows by it |
| Banner, button | `setup.armedLock`, `setup.armedLock.disarm` |
| Launch hooks | `MPSetupPage` (case name), `MPOpenLogReview` (part 3); through `LaunchHook` only, so that release builds have none (AR-15, FA-05) |
| UserDefaults | this file has no key of its own |

`scripts/sim_screenshots.sh` opens pages with `-MPSetupPage`: prearm, fence, modes, battery, servo, othercal, compass, planner, rangefinder, logs, backups,
cli, rates, motordir, roversetup, motors, subsetup. `EasyConfigPage` asks for prearm, easyconfig, alignment, motordir, rates.
`AppNavigation.requestedSetupPage` is part of the interface to `RootView`; its value is always a case name.

Themes: both `GCSTheme.dark` and `.daylight`. Use the theme's adaptive colours (`greenText`, `amberText`, `redText`, `skyText`) for text on cards; plain system
orange or green on the light theme failed the contrast audit (BUG-035).

## 9. Sources
- mavlink.io, common.xml: PARAM_SET, PARAM_VALUE, COMMAND_LONG, COMMAND_ACK.
- ArduPilot parameter lists: ardupilot.org/copter|plane|rover|sub, "Complete Parameter List", and `autotest.ardupilot.org/Parameters/<Vehicle>/apm.pdef.json`.
- Apple: Environment, EquatableView, confirmationDialog, Human Interface Guidelines (touch targets).

## 10. Free choices
Look of the rail and heading, icons, order of pages inside a stage, order and grouping of rows, all wording that is not quoted here, the structure of files and
types (except 1.1 and 1.2), and whether a page uses `Form` or cards (list pages: `Form`/`List`).

## 11. Open points (all Setup specs)
1. **Motor test on a skid-steer rover** sent the wrong motor numbers (part 2, 5.3). The spec asks for the right ones. Lead: confirm.
2. **Motor test on ArduSub never worked** (part 2, 5.4). The spec keeps today's command, which the vehicle refuses. Lead: keep, or show an explanation
   without buttons (recommended). It must not be "repaired" on the side.
3. **Number of test positions** for tri, coax, single and bicopter frames is corrected (part 2, 5.2). Lead: confirm.
4. Motor buttons additionally need a live heartbeat, and a radio calibration cannot be saved without valid RC input. Both only make the app stricter.
5. `CalibrationStore.motorTest` uses the retried command path: if only the ACK is lost, the vehicle repeats a test. Not part of this target.
6. The **[changed]** rules of the parameter rows (3.3, 6.1, 6.2, 6.5).
