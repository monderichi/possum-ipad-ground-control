# Screen: App/Map/MapCanvas.swift

Target: `App/Map/MapCanvas.swift`, the map on the Fly and Plan screens (its old header names Mission Planner's map as the model).
It is Apple's `MKMapView` inside SwiftUI. It draws the vehicle, its trail, home, the plan, no-fly zones, ground hazards and air traffic, and reports taps, long presses and drags
to its parent. It holds no mission data, sends nothing to the vehicle and shows no buttons: what a gesture *means* is decided by the parent.

## 1. Interface

Used by `App/UI/FlightMapView.swift` (Fly) and `App/UI/PlanView.swift` (Plan). Nothing in `testing/` or `Packages/` uses this file.

```
enum MapEditTarget: Equatable { case none, mission, fence, rally, survey, circle }     // also used by PlanView's own types

struct MapCanvas            // usable as a SwiftUI view; memberwise initialiser, arguments in this order
```

| Argument | Type, default | Meaning |
|---|---|---|
| `vehicle` | `VehicleModel` | type, position staleness, home, traffic |
| `fast` | `FastTelemetry` | position, yaw, trail; callers pass `vehicle.fast` (BUG-037) |
| `mission` | `MissionStore` | `mission`, `fence`, `rally`, `surveyPolygon`, `version` |
| `tileSource` | `TileSource` | base map |
| `editTarget` | `MapEditTarget`, `.none` | what taps and drags edit |
| `follow` | `Bool`, false | keep the vehicle in the centre |
| `measureStart`, `measureEnd` | `GeoPoint?`, nil | distance tool |
| `previewCenter` | `GeoPoint?`, nil | orbit preview, centre |
| `previewRadius` | `Double`, 0 | orbit preview, metres |
| `onTap` | `((GeoPoint) -> Void)?` | tap on the map while editing |
| `onMove` | `((MapEditTarget, Int, GeoPoint) -> Void)?` | a marker was dragged: kind, index in its list, new place |
| `onSelect` | `((MapEditTarget, Int) -> Void)?` | a marker was tapped |
| `onLongPress` | `((GeoPoint) -> Void)?` | long press |
| `regionChanged` | `((MKMapRect, Int) -> Void)?` | visible area and zoom level |
| `attributionInsets` | `UIEdgeInsets`, `.zero` | room for Apple's logo and Legal link |
| `onUserPan` | `(() -> Void)?` | the pilot moved the map by hand |
| `zoomCommand` | `(id: Int, delta: Double)?`, nil | one zoom step |
| `centerTarget` | `(id: Int, point: GeoPoint)?`, nil | centre once on a point |
| `airspaceZones`, `airspaceVersion`, `showAirspace` | `[AirspaceZone]` `[]`, `Int` 0, `Bool` false | no-fly zones |
| `hazards`, `hazardVersion`, `showHazards` | `[GroundHazard]` `[]`, `Int` 0, `Bool` false | ground hazards |
| `onInspect` | `((GeoPoint, Double) -> Void)?` | tap while not editing: place, and metres a fingertip covers there |

All callbacks default to nil. The callers use trailing-style labels in exactly this order, so the order matters.

Other interfaces it needs: `TileSource` (`template`, `allowsCaching`) and `CachedTileOverlay(source:)` from `App/Map/TileCache.swift`; `MissionItem` (`hasLocation`, `latitude`, `longitude`, `command`, `param1`), `MissionCmd`,
`GeoPoint`, `Geo.distance`, `MAVType`, `AirspaceShape`, `AirspaceSeverity`, `GroundHazardKind`, `GroundHazardShape` from `MAVLinkKit`; `VehicleModel.Traffic`.

## 2. Purpose and content

| What | Shown as |
|---|---|
| Vehicle | An arrow pointing along its yaw, above all other markers |
| Home | A marker with a letter for home |
| Trail | A thin solid line |
| Mission | Numbered markers joined by a solid line from home on |
| Fence | A marker per item; polygons and circles as lightly filled outlines |
| Rally points | A marker each |
| Survey area (Plan) | Corner markers; from 3 corners on a lightly filled outline |
| Distance tool | One or two markers, a dashed line between them |
| Orbit preview (Plan) | A centre marker and a dashed, lightly filled circle |
| No-fly zones | Filled outlines in the colour of their severity |
| Ground hazards | Yellow lines and areas |
| Air traffic (ADS-B) | An aircraft symbol along its heading, with a text label |

The base map has a compass and a scale, cannot be tilted, and shows no points of interest (they hide the flight data).

## 3. Behaviour

### 3.1 Coordinates (safety, all layers)
**BUG-004:** a vehicle that reported latitude 200 closed the app, because `MKMapView` throws an exception nobody can catch when it is given an invalid centre.
- Every coordinate from outside (vehicle, home, traffic, mission files and downloads, zones, hazards, measure and preview points, `centerTarget`) must be finite and pass `CLLocationCoordinate2DIsValid` before it reaches MapKit. One bad item is left out; the rest is still drawn.
- Never set a region with a non-finite or non-positive span.
- Radii must be finite and greater than 0.
- An invalid vehicle position counts as no position: the vehicle marker is removed.
- **BUG-003:** never build a rotation from a non-finite angle (Core Animation throws). Keep the last good rotation.
- A tap or drop that converts to an invalid coordinate (far zoomed out, beside the world) reports nothing.

### 3.2 Vehicle
- Position from `position`, rotation = yaw minus the map's own rotation, so the arrow is also right when the pilot has turned the map.
- **BUG-015 (safety):** while `vehicle.positionStale` is true, the arrow is clearly faded (old: about a third of full strength), so nobody takes the last known place for the current one. Back to full strength with fresh data.
- Rover (`MAV_TYPE` 10) and boat (11) have their own arrow shapes; everything else has the standard arrow. All must show the heading without doubt, so no side views of cars or ships.
- The arrow stays visible on satellite pictures in both themes: a strong fixed colour that no system tint can change, with a dark shadow. (It once turned black.)
- MapKit may throw away and recreate the marker's view, for example after it left the screen. A new view must get the correct rotation, shape and fading at once, not at the next change of position (review R3-1, note 5: the old file pointed it north until then).
- The marker disappears when there is no position (after Disconnect).
- Always visible: never hidden or grouped by MapKit because other markers are near. The same holds for all markers here.

### 3.3 First view, follow, user pan
- With the first valid position a map view gets, it jumps there, without animation, showing about 400 x 400 m. Once per map view, also when `follow` is false (Plan needs it).
- While `follow` is true, every change of position, yaw or map rotation centres the vehicle again, without animation and without changing the zoom. Switching `follow` on centres at once.
- `onUserPan` is called when a region change comes from the pilot's fingers, never for a change the app made itself. The Fly screen switches *Follow* off on it; a false call would switch it off by itself in flight, a missing one would pull the map out of the pilot's hands.

### 3.4 Commands from the parent
- `centerTarget` and `zoomCommand` are carried out once per `id`; the same `id` again does nothing. If both are new, centre first.
- Centre: animated, zoom unchanged. An invalid point is ignored.
- Zoom: `delta` above 0 shows half the span, below 0 twice the span, 0 does nothing. Span limits: 0.0002° at the closest; 90° latitude and 180° longitude at the widest. Centre unchanged.
- Animated, **except** while following a shown vehicle: then apply it at once. **Reason:** the next heading update centred the map again and cancelled the animation half-way, so + and - did nothing on a live vehicle (`test_flyMap_zoomButtonsWorkWhileFollowing`).

### 3.5 Tap, long press, select, drag
| Gesture | Result |
|---|---|
| Tap on the map, `editTarget` not `.none` | `onTap` with the point, once |
| Tap on the map, `editTarget` `.none` | `onInspect` with the point and the ground distance of 22 screen points there, in metres |
| Tap on a mission, fence, rally or survey marker | `onSelect` with its kind and index, whatever is being edited. Never also `onTap` or `onInspect`: selecting a marker must not add a waypoint under it. The marker does not stay selected, so it can be tapped again, and shows no callout |
| Tap on vehicle, home, traffic, measure or preview marker | nothing |
| Long press (0.6 s) anywhere, markers included | `onLongPress` once, when the press is recognised, not again on release. The Fly screen opens *Fly here* or sets a measure point with it |
| Drag of a marker | Only markers of the kind in `editTarget` can be dragged. On release `onMove` once. A cancelled drag reports nothing and the marker returns to its place |

- Home (item 0 of the mission) is never draggable. With `.none` and `.circle` nothing is.
- Indexes are positions in the store's lists: mission index 1 is the first item after home.
- The recognisers must work beside MapKit's own ones for pan, zoom and rotate. Without that, MapKit cancelled the long press.
- Wanted: a plan change that arrives during a drag must not end the drag at a wrong place.

### 3.6 Plan drawing
- Mission: a marker for every item with `hasLocation`. Its number is the item's index, the same as in the Plan list. The line joins these places in list order, starting at item 0.
- Home: the vehicle's own home (`vehicle.home`) has priority. Item 0 gets a home marker only while the vehicle reports no home. Exactly one home marker, also when the vehicle's home arrives later.
- Fence: commands 5001 and 5002 (`MAV_CMD_NAV_FENCE_POLYGON_VERTEX_INCLUSION`, `_EXCLUSION`) that follow each other with the **same** command form one polygon; another command ends it. Fewer than 3 corners: markers only.
  5003 and 5004 (`MAV_CMD_NAV_FENCE_CIRCLE_INCLUSION`, `_EXCLUSION`) are circles with radius `param1` in metres. Any other command ends a polygon and gets only a marker.
- Fence, rally and survey markers carry 1-based numbers (the Plan list counts them the same way) and must be told apart by letter or shape, not only by colour.
- Redraw when `mission.version` or `editTarget` changes (`editTarget` decides which markers can be dragged).

### 3.7 Trail
- From `fast.trail`, needs 2 points. `VehicleModel` adds a point per metre moved and keeps the newest 3000 (`VehicleModel.maxTrail`).
- A full trail keeps its count while it moves on: detect changes by the last point too, not by the count alone, or the line freezes after 3000 points (review R3-1, note 9).
- An empty trail (Clear Trail, Disconnect) removes the line at once.

### 3.8 No-fly zones and hazards
- Drawn only while their `show...` value is true; removed at once when it becomes false; drawn again when their version changes.
- All zones are drawn, whatever their severity. Red must be the strongest, then amber, then yellow (dashed) and green, all with a light fill so the map stays readable. Polygons need 3 valid corners.
- Hazards are yellow (the README says so). High-voltage and local power lines are the most visible and **dashed**, so they cannot be mistaken for the mission line; roads and railways are fainter. A point hazard (mast, wind turbine) is a filled circle of about 20 m radius on the ground.
- This view never says that a place is free of zones or hazards. The parent shows whether data is missing.

### 3.9 Air traffic
- One marker per ICAO address in `vehicle.traffic`; it moves instead of being recreated, and is removed when the entry is gone. `VehicleModel` limits the table to 300 aircraft and 60 s (**BUG-039**).
- Label: callsign, altitude in whole metres, and, when the own position is known, the distance: whole metres below 1000 m, else kilometres with one decimal.
- Symbol along its heading minus the map's rotation; must differ clearly from the own vehicle.
- The label is readable on any map and is a text for VoiceOver and UI tests (`test_ADSB_trafficShownOnMap` looks for a static text containing `TEST0` or `TEST1`).

### 3.10 Base map and layer order
- `TileSource`: `.appleHybrid` = satellite with labels, `.appleStandard` = map, `.appleImagery` = satellite without labels. `.custom` = the user's own tile server: a `CachedTileOverlay` over the standard map; without a usable `template` only the standard map.
- **LIC-07:** rebuild the custom layer when the source, its template or the permission to cache changes, so an edited server or a withdrawn permission takes effect at once. No other tile server may ever be built in.
- Order from bottom to top, whatever was switched on last:
  1. Base map
  2. Custom tiles
  3. Ground hazards
  4. No-fly zones
  5. Plan outlines and lines, trail, distance line, orbit preview
  6. Markers, the vehicle on top
- **Reason (safety, review of ground hazards, finding 2):** the custom tiles are opaque. When they were added last they covered all hazards and zones, while the buttons still said "ON".

### 3.11 Attribution (SIM-3)
Apple's terms require the Maps logo and the *Legal* link to stay visible; the flight display once covered them. `attributionInsets` becomes the map's layout margins; `.zero` means 8 pt on every side. Set the margins only when the value changes.
The margins also move the visible centre: a centred vehicle sits in the middle of the free part, beside the flight display. That is wanted (`NFZUITests` counts on it).
The credits for custom tiles, zones and hazards are drawn by the parent.

### 3.12 Region reports (SIM-9)
- `regionChanged` after every change of the visible region, with `visibleMapRect` and the zoom level: the whole part of log2(360 × map width in points / (256 × longitude span in degrees)). The Fly badge shows it as `Z18`; `test_flyMap_zoomButtonsWorkWhileFollowing` expects Z18
  after connecting, Z16 after two steps out and Z17 after one step in. Offline downloads use the same value.
- Report nothing while the map has no size, and guard the conversion to a whole number: a zero width gives minus infinity, which would close the app (found while writing this spec; the old file has no guard).
- Deliver `regionChanged` and `onUserPan` on the **next** turn of the main loop. MapKit calls back while SwiftUI is still updating, and changing the parent's state there is undefined behaviour ("Modifying state during view update", logged at every launch).

## 4. Fixed names
- Notification names, files, accessibility identifiers, `UserDefaults` keys, launch hooks, vehicle commands and ArduPilot parameters: none in this file. The buttons around the map (`map.follow`, `map.zoomIn`, ...) belong to the parents.
- UI tests find the map as `app.maps.firstMatch` and tap, press (1.2 s) and count on normalised positions in it. So it must be a real `MKMapView` whose element fills the space it is given.

## 5. Window sizes, themes, redraw rules
- It fills the space it gets, from 480 x 400 pt to a 13-inch iPad, and keeps region and zoom when the window is resized.
- Colours follow the content, not the app theme: lines and markers must be readable on satellite pictures and on the light map.
- **BUG-037:** the canvas observes `vehicle`, `fast` and `mission`, because its parents must not observe `FastTelemetry`. It is therefore updated up to 10 times a second. An update that changes nothing must do **no** MapKit work, and each layer is touched only when its own input changed:

| Layer | Redrawn when |
|---|---|
| Vehicle | position, yaw, type, staleness, follow or map rotation changed. Compare exactly, and so that NaN equals NaN |
| Home | its position changed |
| Trail | count or last point changed |
| Traffic | the table changed, the own position moved more than 5 m, or the map was rotated. Nothing at all while there is no traffic |
| Plan | 3.6 |
| Measure and preview | one of their values changed |
| Zones, hazards | version or switch changed. Never compare the arrays |
| Base map | 3.10 |

- Many items: a town has hundreds of hazards and a saved area up to 30,000. Put all lines and all areas of one kind into one overlay each (`MKMultiPolyline`, `MKMultiPolygon`). One overlay per hazard is too slow.
- Missions can have hundreds of markers. Moving the vehicle, the trail or traffic must never rebuild them.
- Flood test: `test_perf_adsbFlood` (200 new aircraft a second), `test_perf_highRateAndFlood`.

## 6. Tests that pin it
`test_Z1_BUG003_nanAttitudeDoesNotCrash`, `test_Z2_BUG004_badLatLonDoesNotCrash`, `test_Z7_adsbOutOfRangeCoordinate`, `test_ADSB_trafficShownOnMap`, `test_E3_E4_planEditWriteRead` (each tap adds one waypoint),
`test_E6_surveyGrid`, `test_E7_fenceAndRally`, `test_flyMap_zoomButtonsWorkWhileFollowing`, `test_hazards_flyMap_switchTapAndCredit` (tap finds a line, long press opens the map-point card), `test_flyHere_intoRedZone_asksFirst`.
**Not** covered by any test: dragging markers, layer order, cancelling a drag, the faded vehicle, `onUserPan`. Check these by hand.

## 7. Sources
- Apple MapKit: `MKMapView`, `MKAnnotationView` (dragging, `zPriority`, `displayPriority`), `MKOverlayLevel`, `insertOverlay(_:at:level:)`, `MKMultiPolyline`, `MKMultiPolygon`, `MKTileOverlay`; Core Location `CLLocationCoordinate2DIsValid`; `UIGestureRecognizerDelegate`
- MAVLink: https://mavlink.io/en/messages/common.html (`MAV_TYPE`, fence commands, ADSB_VEHICLE); https://mavlink.io/en/services/mission.html
- Zoom levels of web maps: https://wiki.openstreetmap.org/wiki/Zoom_levels

## 8. Free choices
Every colour except the hazards' yellow and the meaning of the severity colours, line widths, dash patterns, marker shapes and symbols, letters on markers, label style, how gestures and drawing are organised. If the trail is not red, tell the lead: the README calls it red.
The fingertip size (22 pt) and long-press time (0.6 s) may change a little; tests press for 1.2 s.

Dropped on purpose: the old argument `showMission` (default true). No caller passes it.

## Open points
1. **Two fence polygons of the same kind next to each other** are drawn as one polygon, and `MissionStore` also numbers them as one when it writes. So the map shows what would be written, but a fence *read* from a vehicle with two separate inclusion polygons looks wrong and is **changed when
   written back**. This is a fault in `App/Vehicle/MissionStore.swift` (vertex count in `param1`), outside this file. If the lead fixes it, the map should split polygons by the same rule.
2. **Mission line through places that are not flown to.** The line also joins items such as a region of interest (`MAV_CMD_DO_SET_ROI_LOCATION`, 195). The no-fly-zone check follows only commands below 95. Specified as it was; following the same rule as the check would be more honest.
3. **Home after Disconnect** stays on the map until a new home arrives, although `vehicle.home` is empty then. Harmless for *Center Home* (disabled then), but it could be taken for the home of the next vehicle. Suggested: remove it. Lead decides; without a decision, remove it.
4. Inclusion and exclusion fences looked the same. Telling them apart (for example by fill) is recommended.
