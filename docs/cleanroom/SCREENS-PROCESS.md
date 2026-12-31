# Clean-room rewrite of the screens (B-7), started 2026-12-27

Adds to [README.md](README.md) (roles, caveat). Targets: every shipped file whose header cites Mission Planner classes or
behaviour (`docs/AUDIT_2026-12-27_RELEASE.md`, RA-01), plus the tuning calculator (RA-08) and its page (RA-24).

| Group | Targets |
|---|---|
| Display | `App/UI/HUDView.swift`, `HUDCard.swift`, `LeftSetpointOverlay.swift`, `TelemetryViews.swift`, `GraphView.swift` |
| Shell | `App/UI/RootView.swift`, `App/Map/MapCanvas.swift` |
| Tools | `App/UI/ActionsView.swift`, `FlightDataTabs.swift`, `GimbalView.swift`, `JoystickView.swift`, `InspectorView.swift`, `LogReviewView.swift`, `App/Control/ControlView.swift` |
| Setup | `App/UI/SetupView.swift`, `SetupExtraPages.swift`, `RoverSetupPage.swift`, `SubSetupPage.swift`, `SetupMotorDirPage.swift` |
| Plan | `App/UI/PlanView.swift`, `App/Map/TileCache.swift` |
| Params | `App/UI/ParametersView.swift`, `ParamEditViews.swift`, `SetupBackupsPage.swift`; the *Build & PIDs* tab of `NoviceAcademyView.swift` (new file `App/UI/AcademyBuildTab.swift`); `Packages/MAVLinkKit/Sources/MAVLinkKit/InitialTune.swift` |

## Spec side (has seen the old files)
Writes one `Screen-<File>.md` per target and one stub per target. No code bodies, no pseudo-code that follows the old control
flow, no description of how the old file is organised inside (private types, helper names, order of statements).

A spec contains:
1. **Interface**: the declarations that *other* files use, with their call sites. Nothing private.
2. **Purpose and content**: what the pilot sees and can do, grouped by task, in the project's own design language.
3. **Behaviour**: rules, limits, units, defaults, disabled states, confirmations, what is sent to the vehicle (MAVLink names and
   fields, ArduPilot parameter names), error texts. Every rule that came from a bug or a review, with its reason.
4. **Fixed names**: accessibility identifiers and labels that UI tests or VoiceOver use, `UserDefaults` keys, launch hooks, file names
   and formats, texts that tests look for.
5. **Window sizes**, dark and light theme, redraw rules (what may observe which object, and why).
6. **Sources**: the public documentation for each protocol or ArduPilot fact (mavlink.io, ardupilot.org, Apple).
7. **Free choices**: what the clean side decides itself. Texts, numbers, groupings or layouts that look taken from Mission Planner and
   are not needed for compatibility are left out here and listed as a free choice ("group these as you like"), never quoted.

## Clean side
Works in a copy without `.git`, in which **all** targets are stubs and these are deleted: `gui.md`, `prototype/`, `CLAUDE*.md`, `PROGRESS.md`,
`COLLABORATOR_PROMPT.md`, `TESTING*.md`, `testing/*.md`, `docs/*AUDIT*`, `docs/APP_STORE*`, `docs/CLEANROOM_LOG.md`, `docs/cleanroom/LOG-*`, build products,
and every comment that names Mission Planner. The file list with SHA-256 of that copy is kept in `docs/cleanroom/B7-workspace.sha256`.
Must not read: the original repository, its history, Mission Planner or QGroundControl source. Logs what it read, including web pages.

## Integration
The lead copies only the target files back, runs all suites, and compares old and new files for identical blocks
(`tools/cleanroom_compare.py`). An agent that did neither side reviews the result.
