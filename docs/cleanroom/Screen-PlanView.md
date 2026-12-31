# B-7: App/UI/PlanView.swift

Target: the *Plan* screen, whose old version was modelled on Mission Planner's flight planner. This text describes results only.
Items marked **(new)** were not, or not fully, so in the old build; they are repeated under "Open points" for the lead.

## 1. Interface

| Declaration | Used by |
|---|---|
| `struct PlanView: View`, created as `PlanView()` without arguments | `App/UI/RootView.swift`, shown when the Plan screen is selected |

Nothing else in this file is used elsewhere (`App/`, `testing/`, `Packages/` were searched). Everything else can be private.

From the environment (put there by `PossumPilotApp` / `RootView`): `VehicleModel`, `MissionStore` (environment objects), `\.gcsTheme`,
`\.gcsWindow`. The sheets need the two objects as well.

Readable building blocks it needs:
- `MissionStore` ([App-MissionStore.md](App-MissionStore.md)): `mission`, `items`, `add`, `move`, `update`, `delete`, `moveItems`, `insert`, `clear`,
  `ensureHome`, `read`, `write`, `setCurrent`, `addSurvey`, `addCircle`, `surveyPolygon`, `missionDistance`, `defaultAltitude`,
  `defaultFrame`, `isAttached`, `busy`, `progress`, `banner`, `version`, `save`, `load`, `savedFiles`, `altitudeRange`; also
  `MissionCommandCatalog` and `MissionCommandInfo`.
- MAVLinkKit: `MissionItem`, `MissionType`, `MissionCmd`, `MAVFrame`, `SurveyGrid`, `Geo`, `GeoPoint`.
- `MapCanvas` and `MapEditTarget` (`App/Map/MapCanvas.swift`, itself a target of this rewrite: use its interface from its spec or stub).
- `MapToolsMenu` (`FlightMapView.swift`), `MapAttributionLabel` (`CustomTileServerViews.swift`), `TileSource` ([Screen-TileCache.md](Screen-TileCache.md)).
- `AirspaceService.shared`, `NFZPlanWarning`, `NFZPlanBanner`; `GroundHazardService.shared`, `HazardPlanWarning`, `HazardPlanBanner`,
  `HazardCard`, `HazardAttribution`.
- `ParamFilePicker` (`ParamEditViews.swift`, also a target), `DecimalField`, `Steady`, `LaunchHook`, `Theme.swift`.

## 2. Purpose and content

The pilot prepares, on a map, what the vehicle will do, and exchanges it with the vehicle. Nothing on the map or in the lists reaches the
vehicle until *Write* is pressed (exception: "fly to this waypoint now", 3.5).

Five working modes, one at a time, chosen with a **segmented control** named exactly `Mission`, `Fence`, `Rally`, `Survey`, `Circle`; the
screen starts in Mission. The first three edit a list that exists on the vehicle (`MissionType`); the last two are generators that append to the
mission and have no Read or Write of their own.

- **Map**, filling the screen behind everything: vehicle, home, mission path and markers, fences, rally points, survey corners, circle
  preview, no-fly zones, ground hazards, attribution.
- **Top left, over the map**: the *add on tap* switch with a short hint for the current mode, mission size and length; the map layer menu;
  the *NFZ* and *Hazards* switches; below them the warnings, the details of tapped hazards and the transfer message.
- **Plan card, docked right**: mode control, quick inserts, clear, the list or generator of the mode, a quick editor for the selected
  item, transfer progress, Read / Write / file menu.
- **Item editor** as a sheet, with every field of one item.

There is **no** place search on the map, **no** undo, **no** button that cancels a transfer, and no unit conversion: everything is in metres
(km from 1000 m of path). None of these is required; do not suggest them in texts.

## 3. Behaviour

### 3.1 Map editing
Adding is on when the screen opens.

| | Mission | Fence | Rally | Survey | Circle |
|---|---|---|---|---|---|
| Tap on empty map, adding on | waypoint | vertex of an inclusion polygon | rally point | corner at the end of the outline | sets or moves the centre |
| Drag a marker, adding on | moves it | moves it | moves it | moves the corner | not draggable |
| Tap a marker | selects the item, opens its editor | same | same | nothing | nothing |

- Points are added through `MissionStore.add`, so the home item, frame, altitude and numbering rules of its spec apply.
- With adding off nothing can be added **or dragged**, so the map can be panned without changing the plan; tapping a marker still opens the
  editor. A tap on empty map then shows the ground hazards near the finger (only while the hazard layer is shown; none found closes the card).
- A marker of another list (for example a fence marker in Mission mode) opens the editor of *that* item. **(new)** It must not select the item
  with the same number in the list on show.
- A tap on any marker never adds a point. The home marker cannot be selected or dragged; home is edited from the list.
- An index that no longer exists is ignored for moves, never a crash.
- The circle preview (centre and radius ring) is drawn only in Circle mode and follows the typed radius.

### 3.2 Plan card
**Quick inserts**, only in Mission mode, labels exactly `+ Takeoff`, `+ Grid`, `+ RTL`, `+ Land` (review GUI-2 R8: *Land* had once been lost):

| Button | Item | Place | Altitude |
|---|---|---|---|
| + Takeoff | MAV_CMD_NAV_TAKEOFF (22) | right after home | default altitude |
| + RTL | MAV_CMD_NAV_RETURN_TO_LAUNCH (20) | end | 0 |
| + Land | MAV_CMD_NAV_LAND (21) | end | 0 |
| + Grid | none; changes to Survey mode | | |

The three items use the current default frame and no position. Home is ensured first, with the vehicle's position as fallback.

**SIM-5**: these labels and *Clear* must never wrap, break inside a word or be cut ("Takeof / f"). When they do not fit in one row, use more
rows, with the destructive *Clear* kept apart.

**Clear** (label exactly `Clear`) is available in every mode and always asks; the confirming button is also labelled exactly `Clear` and is
destructive. The question names what is cleared and says that only the plan on the iPad is affected and that Write is needed to change the
vehicle. It then clears the list of the mode (the mission keeps its home item), the survey outline, or the circle centre.

**List** (Mission, Fence, Rally), in flight order:
- Mission item 0 is home and is marked as home, not as a number. Other mission items show their mission index; fence and rally items count from 1.
- Each row shows number, command name (`MissionCommandCatalog.name`), position with 6 decimals if the item has one, and altitude in whole
  metres if it has a position or is a takeoff.
- The mission item the vehicle is flying to (`VehicleModel.currentWaypoint`) has a green mark (test plan G2). The selected row is highlighted.
- Rows in an airspace conflict carry a warning sign, red or amber (3.7), with the accessibility labels `In a no-fly zone` / `In caution airspace`.
- **A tap on a row selects it and opens the full editor** (review GUI-2 R7; UI tests E3 and Z5 rely on it).
- Rows can be deleted by swipe and re-ordered in edit mode. Home can be neither deleted nor moved and nothing can go before it. Re-ordering
  must really work with the edit button outside the list (review GUI-2 R9: SwiftUI's `EditButton` acts on the `editMode` in its environment).
- An empty list, or a mission with only home, explains how to fill it (tap the map, or Read).

**Selection**: cleared by a change of mode, by a deletion (review GUI-2 item 12: otherwise it pointed at the next item, which *Delete* would
then remove) and by *Clear*. **(new)** Also cleared, or moved along with its item, when the list is replaced by Read or by a file, or is
re-ordered, for the same reason.

**Defaults** for new points, for Mission and Rally: default altitude in metres (`MissionStore.defaultAltitude`) and altitude frame:

| Choice | MAV_FRAME |
|---|---|
| relative to home (start value; not kept between launches) | GLOBAL_RELATIVE_ALT, 3 |
| above mean sea level | GLOBAL, 0 |
| above terrain | GLOBAL_TERRAIN_ALT, 10 |

The summary shows the number of items without home and the path length (`missionDistance`): metres without decimals, km with 2 decimals from 1000 m.

**Quick editor** for the selected item of any of the three lists: its number, altitude, a way to the full editor, and delete. Home has no
delete. Mission items other than home also get a command picker from the vehicle type's catalogue; a command that is not in the catalogue
stays selectable and unchanged. Changes go to the plan at once through `MissionStore.update`; the other fields stay as they are.

### 3.3 Item editor
A sheet that edits a **copy**: Cancel drops it, `Done` stores it.
- Command (mission items except home): catalogue of the vehicle type; an unknown command is shown by name or number and kept.
- Parameters 1 to 4, with the labels from the catalogue (`MissionCommandInfo.p`). A parameter without a label is hidden, and its value is kept.
  Items without a catalogue entry: polygon vertices 5001 / 5002 have a vertex count in parameter 1, fence circles 5003 / 5004 a radius in
  metres in parameter 1, and nothing else; any other command shows four neutral parameter names.
- Latitude and longitude (up to 7 decimals) and altitude (1 decimal), parameters with 2 decimals. The field accessibility names `Latitude` and
  `Longitude` are fixed. Opening and closing the editor must not round values that have more digits than are shown.
- Altitude frame, except for home. A frame other than 0, 3 or 10 (items read from a vehicle can have one) is shown by number and kept.
- "Use the vehicle's position", only when it is known. **(new)** It uses the position at the moment of the tap.
- Delete, except for home; closes the sheet.
- Title: home, or the kind of list and the item's number as in the list.

**BUG-007**: `Done` must refuse a latitude outside -90...90 or a longitude outside -180...180, or a non-finite one, for commands that have a
position (`MissionCmd.hasLocation`, `MissionItem.isValidCoordinate`). It shows an alert with the allowed ranges, keeps the sheet open and
stores nothing. Reason: 214.75 and more used to crash the app, and 90...214 was stored silently and uploaded.

**(new)** `Done` and *Delete* must not touch another item when the list changed under the open sheet (a Read finished meanwhile): refuse and say so.

### 3.4 Numbers
- Every numeric field accepts "." or "," as the decimal mark and never a grouping separator (**SIM-10**: with a Greek region "1.64" became 164).
  `DecimalField` does this, reverts invalid text (**NT-09**) and marks it.
- **P-12 / NT-04**: altitudes must be finite and within `MissionStore.altitudeRange` (-1000...10000 m), on **every** path to the vehicle. The
  store refuses others in `update`, `insert`, `addCircle` and file loading, with a banner; the screen must let that banner be seen.
  **(new)** The store does not check two paths, so this screen must: the **default altitude**, which each map tap uses, and the **survey
  altitude**. Out of range: not accepted, or the action is disabled, with the reason shown.
- A generate button never uses the last valid number while a field shows empty or invalid text: it is disabled (use the `isValid` binding).

### 3.5 Read, write, busy
- `Read` and `Write` (labels exact; Write is the primary button) act on the list of the mode and are **disabled while no vehicle is attached
  or a transfer of any kind is running**. Disconnecting, replay and the demo have no attached vehicle. `MissionStore` also refuses writes and
  set-current in replay and demo with its own text (**FA-02**); do not work around it.
- A heartbeat loss alone does not detach: the session's retries and time limit decide. The screen shows the result, never success on its own.
- Read replaces the list on the iPad without a question when the download is complete. Write sends the list as it was when pressed. Neither
  depends on the armed state.
- While `busy` is set, show what is being transferred, done / total and percent from `progress`, or an indeterminate indicator before the
  first count (never divide by zero).
- `MissionStore.banner` is shown on the map and disappears when tapped. It is the only place for success, failure and "the vehicle may hold a mix
  of old and new" (**CA-09**, **BUG-033**): never hide it with the plan card, shorten it to one line or reword it.
- The editor of a mission item other than home offers **"fly to this waypoint now"**, only while attached: `MissionStore.setCurrent(index)`,
  one MISSION_SET_CURRENT, sent once without retry or question. A note says that the vehicle continues the mission from there when it is in AUTO.

Protocol work (MISSION_COUNT, MISSION_ITEM_INT, MISSION_ACK, retries, read-back) belongs to `MissionStore` / `MissionSession`, not here.

### 3.6 No-fly-zone switch and hazard switch
Two buttons, identifiers `plan.nfz` and `plan.hazards`, with the same wording as on the Fly map: `NFZ` / `Hazards` when off, `NFZ: ON` /
`Hazards: ON` when the loaded data covers the map centre, and `NFZ: ?` / `Hazards: ?` when it does not. "?" matters: an empty map must never
read as "checked and clear".
- They toggle `showOnMap` of the two services, which Fly shares.
- Switching NFZ on starts a search at the map centre only if there is no live result yet, the source has no problem and the centre is not covered.
- Switching hazards on starts a search if the centre is not covered. The source is the server address the user entered in Setup; the
  service reports a missing one. Either tap on the hazard switch closes the hazard details.
- The map centre is the middle of the visible map; before the map has reported it, the vehicle's position, else home, else unknown (no search).

### 3.7 Checks before writing
- `NFZPlanWarning.evaluate` and `HazardPlanWarning.evaluate` run on the **mission** with the vehicle's home: when the screen appears and
  whenever the plan, home, zones, hazards, either layer switch, the airspace source or its loading / last search / failure / lost-data state
  changes. The banners, including the quiet "airspace not checked" note (**CA-11**), come from `NFZPlanBanner` and `HazardPlanBanner`.
- **Write of a mission evaluates the zones again at that moment.** If the mission touches a red zone (`redMessage`), nothing is sent and an
  **alert** (not a sheet) shows that text, with the buttons `Write anyway` (destructive, then sends) and `Cancel` (sends nothing).
- Amber zones, unchecked airspace and hazards only warn; they never ask or block. Fence and rally writes are not checked.
- The hazard caution never blocks. No text may say that the airspace or the ground is clear.

### 3.8 Files (Mission mode)
One menu, accessibility label exactly `File` (**BUG-035**), identifier `plan.file` (**TEST-031**), next to Read and Write, usable without a vehicle.
- `Save .waypoints` (exact label): disabled while the mission has fewer than 2 items. `MissionStore.save()` writes **QGC WPL 110** as
  `mission yyyy-MM-dd HH-mm-ss.waypoints` in `Documents/missions`. The confirmation contains the words `Saved to Files` and the file name; an
  error is shown with its reason.
- Load: a sheet lists `MissionStore.savedFiles()` (`.waypoints`, `.txt`, `.mission`) and leads to the system file browser, which allows any
  file type (`.waypoints` has no registered type). The only format is QGC WPL text; the content decides, not the extension.
- A loaded file replaces the mission and the screen changes to Mission mode. A bad file changes nothing and the message names the file and the
  reason: not a waypoint file, the bad line's number, or more than 10 000 items (**BUG-007**, **BUG-010**). An altitude out of range is reported by the
  store's banner, not by an error.
- Fence, rally and survey outline cannot be saved to or loaded from a file.

### 3.9 Survey generator
Works on `MissionStore.surveyPolygon`; shows the number of corners and the area in hectares (2 decimals), and can remove the last corner.

| Setting | UserDefaults key | Default | Rule |
|---|---|---|---|
| line spacing, m | `survey.spacing` | 20 | must be above 0.5, else there are no lines |
| line angle, degrees, 0 = north-south | `survey.angle` | 0 | also a slider 0...180 in steps of 5 |
| altitude, m | `survey.alt` | 50 | in the default frame; range see 3.4 |
| overshoot past each line end, m | `survey.overshoot` | 0 | |
| camera trigger distance, m | `survey.trigger` | 0 | 0 = off |

- A preview gives the number of waypoints and of lines (two waypoints per line). **(new)** Calculate it only when outline or settings change,
  not on every telemetry redraw: a large area with narrow lines is expensive.
- `Generate into mission` (exact label) is disabled with fewer than 3 corners or an invalid field. It calls `MissionStore.addSurvey`, which
  **appends** to the mission; with a trigger distance it puts MAV_CMD_DO_SET_CAM_TRIGG_DIST (206) before the lines and one with 0 after them.
- Afterwards say how many waypoints were added, or why none were: too few corners, spacing too small **(new)**, or the store's banner about the
  10 000 item limit (**BUG-010**). Pressing it twice appends twice. Tell the pilot to review under Mission and then Write.
- The panel is a `Form` or `List` and the first collection view on the screen, so UI test E6 can scroll to the button.

### 3.10 Circle generator

| Setting | Kept as | Default | Limits |
|---|---|---|---|
| centre | not kept | none | set by a tap on the map |
| radius, m | not kept | 100 | above 0 |
| altitude, m | `circle.alt` | 50 | see 3.4 |
| direction | `circle.clockwise` | true | clockwise or counter-clockwise |
| turns | `circle.turns` | 1 | 1...5 |
| points per turn | `circle.points` | 12 | 4...36; only for separate waypoints |
| one loiter item instead of waypoints | `circle.loiter` | false | |

- Shows how many items will be added: 1 as a loiter, else points x turns.
- `Generate into mission` is disabled without a centre, with a radius of 0 or less, or with an invalid field. It calls `MissionStore.addCircle`,
  which appends the waypoints or one MAV_CMD_NAV_LOITER_TURNS (18: param1 = turns, param3 = radius, negative = counter-clockwise).
- Afterwards say how many items were added, or why none were.

## 4. Fixed names

| Kind | Exact value |
|---|---|
| Identifiers set here | `plan.nfz`, `plan.hazards`, `plan.nfzAttribution`, `plan.showCard`, `plan.hideCard`, `plan.file` |
| Identifiers from shared views on this screen | `plan.nfzWarning`, `plan.nfzNotChecked`, `plan.hazardWarning`, `map.menu`, `map.attribution`, `map.hazardCard`, `map.hazardError`, `map.hazardAttribution` |
| Accessibility labels | `Add on tap` (a toggle whose value is 0 / 1), `Show plan card`, `File`, `In a no-fly zone`, `In caution airspace`, fields `Latitude`, `Longitude` |
| Button texts in UI tests | `+ Takeoff`, `+ RTL`, `Read`, `Write`, `Clear` (button and confirmation), `Done`, `Save .waypoints`, `Generate into mission`, `Write anyway`, `Cancel`, and the segments `Mission`, `Fence`, `Rally`, `Survey` |
| Texts in UI tests | `Waypoint` (row text of a plain waypoint), `accepted` and `Read ... items` (store banner), `Saved to Files` |
| UserDefaults | `map.source` (shared with Fly; default and fallback `TileSource.appleHybrid`), the `survey.*` and `circle.*` keys above; `plan.defaultAlt` belongs to the store |
| Launch hook | `MPReadMission` through `LaunchHook` |

Conditions of the UI tests:
- Each row's command name is its own static text, reached one by one (do not merge a row into one accessibility element), and no other
  static text on the screen is exactly `Waypoint`: the tests count them. Four waypoints must be visible without scrolling.
- Map taps at 25...60 % of the width and 30...70 % of the height must reach the map: the card stays right of that and the top-left stack above it
  (window 1024 x 768 and larger).
- The write question is a system alert.

`-MPReadMission YES` (`scripts/sim_screenshots.sh`): after the screen appears, wait up to 15 s for an attached vehicle and read the mission
once. It only reads. It must go through `LaunchHook`, which is dead in release builds (**FA-05**, App Review 2.5: no hidden features).

## 5. Window sizes, theme, redraw

**FA-01** (`AdaptiveLayout.swift`):

| Window | Card |
|---|---|
| from 900 pt wide | 344 pt wide, always there |
| below 900 pt (`isCompact`) | 296 pt wide, with a button that hides it (`plan.hideCard`) |
| below 780 pt (`isTight`) | hidden at first so the map keeps the window; a button at the bottom right brings it back (`plan.showCard`) |

The pilot's choice wins over the window's from then on. The top-left stack keeps clear of the card and uses the space when it is hidden. All
controls stay reachable at 700 x 600; below `isTooSmall` RootView covers the screen. List and generators scroll inside the card; Read, Write and
progress stay visible under them.

- **Attribution** (**LIC-08, LIC-17**), bottom left, readable on any map, not catching touches: `AirspaceService.attributionText` while zones are
  shown and loaded (`plan.nfzAttribution`), `HazardAttribution`, `MapAttributionLabel`. Keep Apple's logo and *Legal* link below them uncovered
  (Apple's terms; about 34 pt).
- Dark and daylight theme only through `gcsTheme` and its text colours. Every `.plain` button needs a content shape on its label (**BUG-042**).
- **BUG-037**: do not observe `FastTelemetry` in this screen; only `MapCanvas` gets it (`vehicle.fast`).
- **BUG-040**: menus and menu-style pickers (file menu, frame, command, in card and editor) are wrapped in `Steady`, whose key holds everything
  they show or capture, including the theme; otherwise iPadOS rebuilds an open menu once a second and taps are lost.
- **SIM-9**: map callbacks may change state; never change state while the view is being computed.

## 6. Sources
- MAVLink mission protocol and file format: https://mavlink.io/en/services/mission.html , https://mavlink.io/en/file_formats/#mission_plain_text_file
- MAV_CMD, MAV_FRAME, MISSION_SET_CURRENT: https://mavlink.io/en/messages/common.html
- ArduPilot mission commands, fences, rally points: https://ardupilot.org/copter/docs/mission-command-list.html ,
  https://ardupilot.org/copter/docs/common-geofencing-landing-page.html , https://ardupilot.org/copter/docs/common-rally-points.html
- Apple: SwiftUI `EditButton`, `fileImporter`, `ViewThatFits`; MapKit `MKMapView` (legal link).

## 7. Free choices
All wording not quoted above, icons, colours within the theme, grouping and order inside the card, whether the quick editor is a strip or
part of the row, how the generators are laid out, the hint texts, badge shapes, and how the code is split.

### Open points (for the lead)
1. The **(new)** items: selection after Read / load / re-order / marker of another list (3.1, 3.2), editor over a changed list and position at tap
   time (3.3), range check for default and survey altitude (3.4; a gap in P-12 / NT-04, better closed in `MissionStore.add` and `addSurvey`
   too), survey preview cost and spacing message (3.9). Written as requirements; strike what you do not want.
2. Read and Load replace an edited plan without asking. A question would be safer, but test E4 reads right after Clear and expects none (ask only
   when there are unsent edits?).
3. "Fly to this waypoint now" sends the index of the plan **on the iPad**. If that plan was not written, the vehicle jumps to a different
   waypoint, also while flying in AUTO, and without a confirmation. Recommended: ask first, or allow it only for a plan that matches the vehicle.
4. The novice cap (30 m) does not apply to planned altitudes or *+ Takeoff*. Kept as is; decide whether Plan should warn.
5. A fence polygon with 1 or 2 vertices can be written; the vehicle has to refuse it. The app can only draw one inclusion polygon.
6. Editing stays possible during a transfer: edits made during a Read are lost when it completes, edits during a Write are not sent.
7. After an out-of-range altitude the old editor closed and only the banner told it; staying open would be better.
