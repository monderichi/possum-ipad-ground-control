# Clean-room log: screens, group Plan (2026-12-27)

## Read
Only files in the workspace:
- `BRIEF.md`, `docs/cleanroom/SCREENS-DECISIONS.md`, `Screen-PlanView.md`, `Screen-TileCache.md`, `Screen-MapCanvas.md`, `Screen-ParamEditViews.md` (file picker part), `Screen-SetupView.md` (one search hit).
- `App/UI`: `Theme`, `AdaptiveLayout`, `Steady`, `DecimalInput`, `LaunchHook`, `FlightMapView`, `HazardViews`, `NFZWarnings`, `CustomTileServerViews`, `SetupRatesPage` (part), stubs `PlanView`, `ParamEditViews`, `SetupView`.
- `App/Map`: `MapCanvas` (stub), `OfflineMaps`, `AirspaceService` and `GroundHazardService` (declarations), stub `TileCache`.
- `App/Vehicle`: `MissionStore`, `VehicleModel` (parts), `PilotSettings`. `App/Storage/DocumentsStore`.
- `App/Resources/MissionCommands.json`; MAVLinkKit `MissionProtocol` (parts), `AirspaceParser` (coverage enum).
- `testing/unit/typecheck_app.sh`, parts of the UI tests (`BreakTestUITests2`, `NFZUITests`).

No web pages were opened. Nothing outside the workspace was read for the code.

## Written
- `App/Map/TileCache.swift`: `TileSource`, settings snapshot, `CustomTileServer`, `TileCache`, area download, `CachedTileOverlay`.
- `App/UI/PlanView.swift`: screen, map wiring, top-left overlay, attribution, checks, questions, files.
- `App/UI/PlanCard.swift`: card, list, quick editor, shared pickers and texts.
- `App/UI/PlanItemEditor.swift`: the editor sheet.
- `App/UI/PlanGenerators.swift`: survey and circle.

## Free choices
- Card order: mode, quick inserts (one row or 2 x 2), Reorder / hide / Clear, defaults, list or generator, quick editor, progress, Read / Write / file.
- The re-order button reads `Reorder` / `Finish`, so that no second `Done` is on screen.
- The quick editor is a strip under the list.
- All questions on the screen are one system alert.
- Tiles are checked for readability with ImageIO; tiles enlarged from a parent are delivered as PNG.

## Deviations and additions
- Survey: the button is disabled, with a reason, when there would be more than 5000 lines (the 10 000 item limit), so that measuring a huge outline cannot freeze the app.
- Circle: radius limited to 100 km; the spec only says above 0.
- Survey and Circle show Read and Write acting on the mission (read from "stay visible under them"), with a line saying so. No file menu there.
- In Survey and Circle a tap on any marker does nothing.
- The selection is also cleared when any transfer ends (needed after a Read; harmless after a Write).
- "Fly to this waypoint now" is disabled during a transfer.
- The caching confirmation is switched off when host or port of the template changes, also while the address is being retyped.

## Found, not changed (not this group's files)
- `MissionStore.matchesVehicle` and `hasUnsavedEdits` compare with `==`. A list holding a NaN parameter (usual for yaw from a vehicle) never equals itself, so Plan then asks before Read / Load and warns before "fly to" without need. The safe direction, but a bit-pattern comparison would fix it.

## Checked and not checked
- `WARN=1 bash testing/unit/typecheck_app.sh`: typecheck OK, no warnings from these files.
- Not checked: nothing was run. Layout at the window sizes, four rows visible, map taps beside the overlays, the UI tests, tile loading, offline fallback and download need a build. `MapCanvas`, `ParamFilePicker` and `gcsFormStyle` were stubs.
