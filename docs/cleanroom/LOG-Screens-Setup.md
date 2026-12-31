# Clean-room log: screens, group Setup (2026-12-27)

## Read (all inside the workspace)
- BRIEF.md, docs/cleanroom/SCREENS-DECISIONS.md, Screen-SetupView.md, -Calibration.md, -Vehicle.md, Screen-SetupExtraPages.md,
  Screen-RoverSetupPage.md, Screen-SubSetupPage.md, Screen-SetupMotorDirPage.md.
- App/UI: Theme, AdaptiveLayout, Steady, LaunchHook, DecimalInput, Navigation, SetupRatesPage, ParamDocsViews; excerpts of
  SetupOSDVTXPage, SetupAlignmentPage, CustomTileServerViews; the stubs of the targets.
- App/Vehicle: CalibrationStore, ParameterStore, CommandCenter, ParamMetadata, LogStore, PlannerSettings, SpeechAlerts,
  FastTelemetry, parts of VehicleModel.
- Packages/MAVLinkKit: CopterParamNames, ArduPilotConstants (part), FiniteConversion, and single types of ParameterProtocol,
  LogProtocol and the generated messages.
- testing/unit/typecheck_app.sh, excerpts of testing/sim/UITests.
- Web pages: none. No ground station source was opened or looked up.

## Written (App/UI)
SetupView, SetupLock, SetupParamRows, SetupParamLists, SetupCalibrationPages, SetupMotorTestPage, SetupVehiclePages,
SetupExtraPages, RoverSetupPage, SubSetupPage, SetupMotorDirPage.

## Free choices
Rail icons, heading, wording; cards are Form sections; `SetupForm` gives the rows the card colour; steppers for motor test
throttle and duration; servo fields in an adaptive grid; `ParamOptionRow` has an extra defaulted argument `showsHint`.

## Deviations (all stricter than the spec, or a limit of SwiftUI)
- Motor test and motor direction: the confirmation switch also goes off when the heartbeat stops.
- Motor test, rover: if no output has function 73/74, Throttle/Steering appear only after a complete parameter download.
- Motor test, Sub: explanation without buttons (lead's decision; no thruster count logic is left).
- Radio: Save also refuses without a heartbeat or without parameters. A refused save keeps the capture running.
- Motor direction: a motor function on two outputs gets no switch; Write is refused if the vehicle's mask changed while the
  confirmation was open.
- Logs: erase is also disabled during a download, and refused with the reason in demo/replay.
- Accelerometer and compass start show `blockedReason` in the result strip (the store returns silently there).
- `gcsFormStyle()` cannot colour the rows of forms in other files (row backgrounds only work on rows/sections).

## Not checked
Only `WARN=1 testing/unit/typecheck_app.sh` (OK, no warnings from these files). No build, simulator or UI test. In particular:
- that each of several `GCSButtonStyle` buttons in one Form row (motor test, motor direction, compass) reacts only to its own tap;
- the armed lock reaching controls inside `Steady` and menus already open;
- menu steadiness (BUG-040), `DecimalField` inside the forms, the UI tests' element queries, narrow-window layout,
  SF Symbol names.
