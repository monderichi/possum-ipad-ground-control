# Log: screens, group Tools (2026-12-27)

## Read
Workspace only. `BRIEF.md`; `docs/cleanroom/`: SCREENS-DECISIONS, Screen-ActionsView, -FlightDataTabs, -GimbalView, -ControlView, -InspectorView,
-LogReviewView, App-ManualControl, App-MessageInspector, DataFlash, ArduPilotConstants, CommandProtocol (start only). `App/`: Theme, Steady,
DecimalInput, LaunchHook, AdaptiveLayout (lines seen by grep), FlyDock, FlyDrawer, ManualControl, CommandCenter, DocumentsStore, and by
grep/excerpt VehicleModel, FastTelemetry, ParameterStore, ParamMetadata, MissionStore, PilotSettings, MessageInspector, LinkManager, SetupView
(stub). MAVLinkKit by grep: CommandProtocol, MissionProtocol, FiniteConversion, MAVLinkPayload, MAVLinkFraming, Messages, ParameterProtocol.
`testing/sim/UITests` (the tests named in the specs).

## Web pages
- https://ardupilot.org/copter/docs/common-prearm-safety-checks.html (no numbers for satellites, voltage, EKF)
- https://ardupilot.org/copter/docs/common-diagnosing-problems-using-logs.html (HDOP below 1.5 very good, above 2.0 doubtful; fewer than 12 satellites bad)
- https://ardupilot.org/copter/docs/parameters-Copter-stable-V4.1.3.html (GPS_HDOP_GOOD range 100-900, AHRS_GPS_MINSATS default 6)
- https://ardupilot.org/copter/docs/common-ekf-inav-failsafe.html (FS_EKF_THRESH 0.6-1.0)
- https://ardupilot.org/copter/docs/failsafe-battery.html (BATT_LOW_VOLT default 10.5 V)
- https://ardupilot.org/copter/docs/checklist.html (first-flight items)
- https://ardupilot.org/copter/docs/common-rcoutput-mapping.html (servo output function numbers)
- https://ardupilot.org/copter/docs/ekf-inav-failsafe.html (404)
- Looked for the parameter value tables, not in the served text: https://ardupilot.org/copter/docs/parameters.html,
  https://autotest.ardupilot.org/Parameters/ArduCopter/Parameters.html, https://autotest.ardupilot.org/Parameters/ArduPlane/Parameters.html,
  https://ardupilot.org/rover/docs/parameters-Rover-stable-V4.2.3.html
- Web searches (result summaries only), restricted to ardupilot.org: FS_EKF_THRESH default (0.8); GPS_HDOP_GOOD default (forum: 140 = 1.4);
  per-cell voltages (forum https://discuss.ardupilot.org/t/parameters-related-to-battery-chemistry/92108 : critical 3.3 V LiPo, 2.8 V Li-ion,
  low = critical + 0.3 V); ESC temperature (forum: protection at 90 °C is advised); Motor13-32 = 160-179. That last summary quoted the
  parameter annotation from ArduPilot's firmware coverage page (firmware, not a ground station); the page was not opened.

No ground-station source was read or looked up.

## Checklist limits (project's own, derived)
| Limit | Default (range) | From |
|---|---|---|
| Satellites | 12 (6-30) | log diagnosis page: below 12 is a bad sign; low end = AHRS_GPS_MINSATS |
| HDOP | 1.4 (0.6-2.0) | GPS_HDOP_GOOD 140; above 2.0 doubtful |
| Volts per cell | 3.7 (3.0-4.1) | above the low-battery failsafe (10.5 V on 3S = 3.5 V; forum: LiPo about 3.6 V), with margin. Page says Li-ion about 3.3 V |
| EKF variances | below 0.8 | FS_EKF_THRESH default |
| Link quality | at least 80 % | own choice, no public source |
| On the ground | within 2 m | own choice (the pre-arm page compares altitudes at metre level) |
| ESC hot | 90 °C | ArduPilot forum advice; no wiki value |
| Cell estimate | ceil(V / 4.35) | 4.35 V = full LiHV cell (same forum thread) |

## Written
`App/UI/ActionsView.swift`, `FlightDataTabs.swift`, `GimbalView.swift`, `JoystickView.swift`, `InspectorView.swift`, `LogReviewView.swift`,
`App/Control/ControlView.swift`, this log.

## Free choices and deviations
- Servo block is a list of harmless numbers; everything else is blocked. Besides the numbers in SCREENS-DECISIONS, **30 (motor enable switch), 67
  (ignition) and 69 (starter)** are blocked too (stricter). Numbers I could not confirm as harmless (5, 18, 20, 128, 137-139, 184 and up) are
  blocked as unknown, so some legitimate auxiliary outputs may be greyed out.
- Cell voltages count as single cells only from 1.0 to 4.6 V and only if together they can make up the pack voltage.
- The estimated cell count can pass a check (as the spec says), marked "estimated"; a deeply discharged large pack can be estimated one cell short
  and pass. Setting the cell count avoids it.
- Actions, ControlView and FlightDataTabs' ServoView read extra environment objects (`LinkManager`, `VehicleModel`) present at the app root.
- The replay text is written out in ActionsView: `LinkManager.replayBlockedText` is private.
- A takeoff whose height changed while the alert was open is not sent.
- Log review: up to 6 fields; values of 1e15 and more are left out of the chart (axis scaling); parameters have their own search field.

## Checks
`WARN=1 bash testing/unit/typecheck_app.sh`: typecheck OK, no warnings from these files. Line-by-line pass over the specs done.

## Not checked
- Nothing was run: no simulator, UI test or vehicle.
- Whether the drawer's container identifier in `FlyDrawer` leaves the `Low` and `actions.*` identifiers in place.
- Stick gestures inside the drawer's scroll view, two thumbs at once, and cancellation.
- Whether VoiceOver adjustment of a gimbal slider sends the angle.
- A current ArduPilot list of all output function numbers (see "Web pages").
