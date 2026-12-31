# Clean-room log: screens, group Params (2026-12-27)

## Read (workspace only)
BRIEF.md; SCREENS-DECISIONS.md; Screen-ParametersView, -ParamEditViews, -SetupBackupsPage, -AcademyBuildTab, -InitialTune.
App: Theme, AdaptiveLayout, Steady, DecimalInput, LaunchHook, ParameterStore, ParamMetadata, ParamDocsViews, ParamDocs (names),
PilotSettings, CommandCenter and VehicleModel (parts), SetupRatesPage, NoviceAcademyView (parts), AgentReportExporter, SetupView (stub).
MAVLinkKit: CopterParamNames, FiniteConversion, ParameterProtocol (ParamEntry, same, ParamFile, DownloadState), ArduPilotConstants (parts).
testing/unit scripts. No ground-station source. InitialTune.md, old tests and prototype were not seen.

## Web pages, all read 2026-12-27
Values taken:
- https://ardupilot.org/copter/docs/setting-up-for-tuning.html
  MOT_BAT_VOLT_MAX 4.2 V and MIN 3.3 V per cell (standard LiPo); MOT_THST_EXPO 0.55 / 0.65 / 0.75 at 5 / 10 / 20 in (or larger);
  INS_ACCEL_FILTER 10 Hz; INS_GYRO_FILTER 80 / 40 / 20 Hz at 5 / 10 / 20 in (or larger); ATC_ACC_R/P_MAX 1100 / 500 / 200 and
  ATC_ACC_Y_MAX 200 / 100 / 90 deg/s/s at 10 / 20 / 30 in; RLL/PIT FLTD and FLTT and YAW_FLTT = gyro filter / 2; YAW_FLTE 2.
- https://ardupilot.org/copter/docs/autotune.html : from 13 in, RLL/PIT FLTT and FLTD 10 Hz.
- https://ardupilot.org/copter/docs/parameters.html : "4.2 * cell count", "3.3 * cell count".
- https://autotest.ardupilot.org/Parameters/ArduCopter/apm.pdef.json : ranges, units, increments; FRAME_CLASS, FRAME_TYPE,
  MOT_PWM_TYPE, SERVO_BLH_AUTO, SERVO_BLH_BDMASK, INS_HNTCH_MODE, GPS1_TYPE, SERIAL3_PROTOCOL, CAN_P1_DRIVER, CAN_D1_PROTOCOL.
Read, nothing taken (or only confirmation):
- https://ardupilot.org/copter/docs/ : tuning-process-instructions, motor-thrust-scaling, current-limiting-and-voltage-scaling,
  failsafe-battery (10.5 V default with no cell count), common-power-module-configuration-in-mission-planner, arming_the_motors,
  common-prearm-safety-checks, initial-setup, tuning, ac_rollpitchtuning, acro-mode, common-powermodule-landingpage,
  traditional-helicopter-rsc-setup, common-smart-battery-landingpage, loiter-mode, configuring-hardware, initial-tuning-flight,
  checklist, flying-arducopter (most of these only searched for voltage terms). Several other guessed addresses gave 404.
- https://ardupilot.org/plane/docs/quadplane-vtol-tuning-process.html : same LiPo per-cell values. Its yaw acceleration and
  accel filter differ, but it is about QuadPlanes, so it was not used.
- Two web searches limited to ardupilot.org; their results quoted forum posts, which were not used.
Sections headed as another ground station's helper were cut out by the text filter; no calculator passage was used.

## Written
App/UI/ParametersView.swift, ParamEditViews.swift, SetupBackupsPage.swift, AcademyBuildTab.swift,
Packages/MAVLinkKit/Sources/MAVLinkKit/InitialTune.swift, Tests/MAVLinkKitTests/InitialTuneTests.swift (new),
one sentence in App/UI/NoviceAcademyView.swift (horizon in a right bank).

## Free choices
- Interpolation: straight line between neighbouring points; gyro filter and acceleration rounded down (1 Hz, 10 deg/s/s).
- Parameter list without column headings, description under the name; prefix list or menu; quick filter "ELRS / stream rates".
- Lock confirmation is an alert with "Show raw parameters" / "Cancel".
- Compare reason "load", Academy reason "academy". Presets: 5/4S, 5/6S, 10/4S, 10/6S, 20/6S, 30/12S.

## Deviations and findings
- Never suggested, so not in parameterOrder: BATT_ARM/LOW/CRT_VOLT (no per-cell value), ATC_RAT_YAW_FLTE (published 2 is below
  the reference range 5...50), ATC_RAT_YAW_FLTD, ACRO_YAW_P (no value). LiPoHV and Li-ion get no voltages.
- The Build tab offers only LiPo (lead's decision) although the enum keeps three cases for the tests and probe.
- [tune] and [autotune] disagree for 13 to 20 in; the lower filter is used.
- Reboot refusal in replay/demo is read from CommandCenter.blockedReason before calling reboot().
- Restore needs a complete download (decision); a failed automatic backup is reported as "no backup", the write still happens.

## Not checked
No run on simulator or device: layout at the four window sizes, UI tests, sheet dismissal when Novice is switched on while a
sheet is open, file importer. The harness probe nc_initial_tune_ranges is not in the workspace; it must not expect BATT_*.
