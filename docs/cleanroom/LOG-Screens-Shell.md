# Log: clean side, group Shell (RootView, MapCanvas), 2026-12-27

## Read (all inside the workspace)
- `BRIEF.md`, `docs/cleanroom/SCREENS-DECISIONS.md`, `Screen-RootView.md`, `Screen-MapCanvas.md`, a few lines of `Screen-PlanView.md` (how it uses the map).
- `App/PossumPilotApp.swift`; UI: `Theme`, `AdaptiveLayout`, `Steady`, `LaunchHook`, `Navigation`, `SafetyNoticeView`, `SplashOverlay`, `FlyScreen`,
  parts of `FlyDock`, `FlightMapView`, `NFZWarnings`, `ConnectView`, `DiagnosticsView`, `NoviceAcademyView`; stubs `PlanView`, `SetupView`, `ParametersView`.
- Interfaces: `VehicleModel`, `FastTelemetry`, `MissionStore`, `PilotSettings`, `SpeechAlerts`, `TileCache` (stub), parts of `AirspaceService`,
  `LinkManager`, `Transport`, `ReplayTransport`, `CommandCenter`, `SecretStore`; MAVLinkKit `MissionProtocol`, `ArduPilotConstants`, `AirspaceParser`, `GroundHazards`.
- `testing/unit/typecheck_app.sh` and the UI tests in `testing/sim/UITests` (identifiers, labels, how elements are found).
- No web pages. Apple and MAVLink behaviour is from general knowledge of the public documentation.

## Written
- `App/Map/MapCanvas.swift` (interface, coordinate checks), `MapCoordinator.swift`, `MapGestures.swift`, `MapLayers.swift`, `MapOverlays.swift`, `MapAnnotations.swift`.
- `App/UI/RootView.swift`, `RootTopBar.swift`, `RootStatusPills.swift`, `RootReplayBar.swift`.
- Type check: OK; no warnings from these files (two existing ones in `App/Video/VideoSessions.swift`).

## Free choices
- Map: all overlays on one MapKit level, inserted by layer rank. Own hit test for markers; MapKit's selection is only undone. Double tap and long press
  must fail before a tap counts, so a zoom never adds a waypoint. `onUserPan` comes from own pan, pinch, rotate and zoom-tap recognisers (pinch and
  rotate count as "moved by hand"). No follow re-centring while fingers are on the map. A drop is discarded if the plan or edit target changed during the drag.
- Map drawing: trail red 2 pt; mission line teal; inclusion fence green outline, exclusion pink, dashed and filled; markers H, numbers, F, R, S, A/B, O;
  vehicle magenta; own shapes for vehicle and aircraft. The mission line starts at the home marker (the vehicle's home, else item 0).
  Item 0 gets no numbered marker (it is home); home cannot be selected or dragged.
- Bar: variants by `ViewThatFits`; link text shortened in code (34/20/12 characters); the mode popover hangs on an anchor outside the variants.
  Replay bar always has two rows (badge or file name above the controls). Speeds 0.5, 1, 2, 5, 10, 25.
- Sheets get theme and colour scheme through one modifier. Plain *Novice* opens the academy's default tab.

## Deviations
- None known. The mode grid keeps working after a lost heartbeat (decision).
- RootView open point 2 (*system* theme on iOS 16) has no special workaround.

## Not checked (nothing was run; check on a device or simulator)
- Dragging markers, cancelling a drag, layer order, the faded vehicle, `onUserPan` (no test covers them). Also that undoing MapKit's marker selection
  does not disturb a drag that follows.
- Zoom level: taken from `region.span.longitudeDelta` and the map width as the spec says; whether the first view reads Z18
  (`test_flyMap_zoomButtonsWorkWhileFollowing`) depends on how MapKit counts the layout margins.
- That the mode popover stays open when the bar changes variant (assumes only the shown variant reports its preference); bar widths at the listed sizes.
- XCUITest visibility of the aircraft labels and of the arm pill as a static text; *system* theme after dark/daylight.
