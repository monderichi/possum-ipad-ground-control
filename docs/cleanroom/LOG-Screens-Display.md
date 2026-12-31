# Clean-room log: screens, group Display (2026-12-27)

## Read
- `BRIEF.md`, `docs/cleanroom/SCREENS-DECISIONS.md`, `Screen-HUDView.md`, `Screen-HUDCard.md`, `Screen-LeftSetpointOverlay.md`,
  `Screen-TelemetryViews.md`, `Screen-GraphView.md`.
- App: `UI/Theme.swift`, `AdaptiveLayout.swift`, `Steady.swift`, `LaunchHook.swift`, `CameraViews.swift`, `FlyScreen.swift`,
  `FlyDrawer.swift`, `FlightMapView.swift`, the start of `SetupRatesPage.swift`, the stubs; parts of `Vehicle/VehicleModel.swift`,
  `FastTelemetry.swift`, `TelemetryHistory.swift`, `CommandCenter.swift`, `MissionStore.swift`, `ParameterStore.swift`,
  `PilotSettings.swift`, `Link/LinkManager.swift`, `Link/Transport.swift`, the `ActionsView.swift` and `ESCStatusSection` stubs.
- MAVLinkKit: parts of `ArduPilotConstants.swift`, `CommandProtocol.swift`, `ParameterProtocol.swift`, `MAVLinkFraming.swift`,
  `Generated/MAVLinkMessages.swift`.
- `testing/unit/typecheck_app.sh`; parts of the UI tests in `testing/sim/UITests` (Camera, GUIRound1, BreakTest, PiLink).
- Web pages: none. The sources named in the specs (FAA handbooks, mavlink.io, ardupilot.org, Apple docs) were not opened;
  general knowledge of them was used. No ground station source was read or recalled for these parts.

## Written
`App/UI/HUDView.swift`, `HUDCard.swift`, `LeftSetpointOverlay.swift`, `TelemetryViews.swift` (also the shared `TelemetryText`,
`QuickTileStore`, `QuickTile`), `GraphView.swift`.

## Free choices
- Display: heading tape on top; armed chip top left, mode chip top right; ground/air speed boxes left, altitude (depth) and
  vertical speed right; bank arc with sky pointer; pitch ladder in a round window inside the arc (10 degree numbers, 5 degree
  rungs, nose down dashed); banners between the box columns, above the camera chip and button.
- Default tiles: alt, gs, climb, wpdist, batv, yaw. Card header 40 pt. Two tile columns in the Quick drawer.
- Setpoint card: speed block, then altitude, depth or the rover's save button; notes and last result at the end.
- Graph: colour by position in the selection, own legend with the latest value, "now" is the newest sample (so pause stands still).

## Deviations and interpretations
- `actions.alt` default is 30 m (SCREENS-DECISIONS), not the 10 m of the spec table. A non-finite stored value still becomes 10 m.
- Depth target: empty (Apply depth disabled) until the sub's position and depth are known, then the current depth; reset when the
  system id changes.
- The setpoint card always keeps 12 pt free at the right of its scrolling part (coordinator's requirement; always, so that the
  height does not depend on whether it scrolls). The "more below" mark is in the card header.
- Non-finite roll or pitch: no horizon is drawn and NO ATTITUDE DATA is shown.
- Values of 10,000,000 and more show as a dash.
- Extra accessibility identifier `hud.leak` on the display's leak banner (the spec names none).

## Checked and not checked
- `typecheck_app.sh` passes with no warnings from these files.
- `HUDView` alone was compiled with stand-ins for the colours and number format into a throwaway macOS program that rendered it
  to images with `ImageRenderer` (348 x 150 and 348 x 206: level, three banners, non-finite inputs, over a white "video",
  plus 700 x 240 steep and inverted). No overlapping text seen. The throwaway files were removed.
- Not checked: anything running in the app (card, setpoint card, drawer pages, graph), the daylight theme on screen, real video,
  UI tests, narrow and short windows, iPad hardware.
