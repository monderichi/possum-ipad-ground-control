# Lead's decisions on the open points of the screen specs (2026-12-27)

These win over the "Open points" of the specs. Everything marked **(new)** or **[changed]** in a spec is accepted unless it is changed here.

| Spec | Decision |
|---|---|
| HUDView, HUDCard | Neutral state instead of DISARMED while no vehicle was ever seen (add an optional input to `HUDView`). Battery colour from "at most 20 %". |
| LeftSetpointOverlay | The depth target starts at the sub's current depth, limited to the allowed range. Shared keys stay as they are. |
| ActionsView, LeftSetpointOverlay | With `actions.alt` never stored both start at 30 m (within the novice cap), unless a UI test pins another number. |
| ActionsView | *Change altitude* only for Copter and Plane. *Restart mission* asks first. Mode buttons stay one tap. |
| FlightDataTabs | Block every output that drives propulsion: `SERVOn_FUNCTION` 31, 32, 33-40, 70, 73, 74, 81, 82-85, 160-179, and any unknown one (checked against ArduPilot's list). Ticks of the checklist may be lost when the drawer closes. |
| ControlView | Manual control stays on when the drawer closes, as before: switching it off would make ArduSub act on a lost pilot input. |
| LogReviewView | Show the mode number beside the name unless the log is certainly from a Copter. |
| RootView | The mode grid keeps working after a lost heartbeat. |
| MapCanvas | Fence polygons come from `MissionStore.fencePolygons(_:).groups`. The mission line joins only places that are flown to (commands below 95 with a location). The home marker goes away when `vehicle.home` is nil and there is no item 0. Inclusion and exclusion fences look different. The trail is red. |
| PlanView | *Fly to this waypoint now* asks first, and says so when `MissionStore.matchesVehicle(.mission)` is false (the vehicle may hold another mission). Read and Load ask before they replace a list with `hasUnsavedEdits`; never for an empty list. Out-of-range altitude keeps the editor open. `MissionStore` now refuses out-of-range default and survey altitudes and fences with unclear borders or fewer than 3 corners, with a banner. The novice cap does not apply to planned altitudes: show a quiet note when Novice's cap is on and an item is above it. |
| TileCache | The caching confirmation is switched off when the host of the template changes. Tiles are excluded from the iPad backup. |
| ParametersView | Button text "Switch to Pro mode" instead of "Unlock Pro mode" (tests follow). |
| SetupBackupsPage | Restore only after a complete parameter download. Never claim a backup that was not written. |
| AcademyBuildTab, InitialTune | Usable in Novice as before. A battery chemistry without published values is not offered. |
| SetupView | Rover motor test 3 = left, 4 = right for skid steering, 1 = throttle, 2 = steering otherwise. ArduSub: an explanation without buttons. Corrected numbers of test positions. `CalibrationStore.motorTest` is sent once now. |
| SetupMotorDirPage | No reverse switch for a motor without a known output. |
