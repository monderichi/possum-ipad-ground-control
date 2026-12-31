# Design status: what was asked for vs what is built

**What was asked for:** the interactive prototype `prototype/ipad-gcs-ui.html` and its spec `gui.md`. How to open the
prototype is in `prototype/README.md`.
**What is built:** the app on `main`. Still open: PR #7, resizable windows (FA-01).

Status as of 2026-12-27.

Legend: ✅ built · 🟡 partly built or different on purpose · ⬜ not built yet · ⛔ dropped (reason given).
For testers: compare each ✅/🟡 row with the prototype, and report anything that looks or behaves differently (see
"How to report" at the end).

## 1. Look and layout (gui.md §1–2)

| Asked (gui.md) | Status | Where in the app / note |
|---|---|---|
| Cockpit Dark + Field Daylight themes, translucent floating panels | ✅ | `App/UI/Theme.swift`; theme in the top-bar pilot menu |
| Novice / Pro pilot level; Params locked in Novice | ✅ | Top-bar pilot menu; release builds start in Novice |
| 52 pt top bar: Link, Vehicle·Mode (mode grid), ARM, Pre-arm pills, 5 screen tabs, telemetry, voice, ⓘ | ✅ | `RootView.swift` |
| iPad 13" / 11" / 10.9" landscape layouts | 🟡 | PR #7 also handles Split View, Slide Over and Stage Manager; not yet checked on the Mac |

## 2. Fly screen (gui.md §3)

| Asked | Status | Note |
|---|---|---|
| Full-screen map with floating panels | ✅ | `FlyScreen.swift` |
| Map layers Esri / Hybrid / OSM, offline tile download | 🟡 | **Apple Maps only** for licensing (LIC-07/08). Offline download only from a user-supplied, licensed tile server. |
| Altitude Angel airspace / no-fly zones (NFZ button) | ✅ | **FAA Open Data US free default + OpenAIP / Custom GeoJSON / Local GeoJSON/OpenAir replaceable provider** (`AirspaceService.swift`, `NFZ` toggle & `Search NFZ` on Fly and Plan maps). |
| INAV safehome pads on the map | ⛔ | ArduPilot uses rally points (Plan › Rally); safehomes are INAV-only. |
| Map tools: Follow, Measure, Clear trail, layer, zoom ±, Center home | ✅ | `FlightMapView.swift` & `MapCanvas.swift` (`+`/`−` zoom, `Center Home`, pan auto-disables `Follow`). |
| Long-press "Fly here" (Guided) | ✅ | Non-blocking floating `.gcsPanel()` card with altitude input, `Fly here`, `ROI`, and `Measure`. |
| Left speed + altitude / Sub depth card, chips, beginner cap 30 m / 5 m/s | ✅ | `LeftSetpointOverlay.swift`; Sub depth only in GUIDED |
| Bottom-left PFD HUD card, hide to pill, 6 quick tiles | ✅ | `HUDCard.swift` |
| Right action dock: ARM / TAKEOFF / LOITER / RTL / LAND, slide-to-confirm | ✅ | `FlyDock.swift`; the slider moves only when you drag the knob |
| Sub leak banner | ✅ | |
| AutoTune banner (live progress, Save / Discard / Export) | 🟡 | Status word and the latest AUTOTUNE messages (no progress bar), `Switch to LOITER (Discard PIDs)`, `Land & Disarm in AUTOTUNE to save PIDs` hint, and `AutoTune Report` shortcut to Novice › AutoTune. |
| Bottom drawers: Checklist, Messages, Graph, Servo, Control, + Quick/Actions/Status | ✅ | `FlyDrawer.swift` |
| Novice 5-step coach bar | ✅ | `NoviceCoachBar.swift`; explains only, never sends commands |

## 3. Plan (gui.md §4)

| Asked | Status | Note |
|---|---|---|
| Full map + right-docked 344 pt mission card | ✅ | Narrower or hideable in small windows (PR #7) |
| Mission / Fence / Rally switch; + Takeoff, + Grid, + RTL, Clear | ✅ | Also + Land, Survey and Circle |
| Waypoint list, tap to edit, drag on the map | ✅ | |
| Read / Write with progress, .waypoints file | ✅ | |

## 4. Setup (gui.md §5)

| Asked page | Status | Note |
|---|---|---|
| Armed write-lock with "Disarm to unlock" | ✅ | Pages stay scrollable; write controls are disabled |
| Sidebar grouped by stage | ✅ | |
| Pre-arm & sensors, Geofence & max alt, Battery, Failsafe | ✅ | |
| Accelerometer, Compass, Radio & flight modes, Motor test | ✅ | |
| Motor direction wizard (props-removed gate, spin, reverse) | ✅ | "Motor direction": per-motor test and reverse. The Props In / Props Out presets were removed: they reversed the motors without changing the yaw direction in `FRAME_TYPE`. |
| Frame / Rover / Sub vehicle setup | ✅ | |
| Rates curve + presets | 🟡 | "Rates & expo" (Copter). Presets differ from the prototype: Gentle, Normal, Sport, ELRS, Long-Range instead of Cinema, Freestyle, Indoor. |
| DataFlash logs + review | ✅ | |
| Backups & auto-diff (snapshot before every bulk write) | ✅ | "Backups & diff" |
| Field CLI | ✅ | Local commands only (get/set/diff/dump/status); `set` refused while armed |
| Units & app settings | 🟡 | "Planner settings". Units apply to its preview and Flight Conditions only, not yet to the Fly and Plan screens. |
| Ports / UART matrix | 🟡 | "Serial ports" page lists SERIALx protocol/baud; no conflict-matrix view yet |
| Offline maps page | 🟡 | Only for a licensed custom tile server (see §2) |
| Easy Configuration (Betaflight-style) | 🟡 | "Easy configuration": flow strip + staged system/safety parameters + reboot. Missing: craft name, max arm angle, accelerometer switch, beeper test, feature switches, beginner defaults. |
| Flight Conditions GO / NO-GO (wind, Kp, NOTAM) | ✅ | MET Norway (CC BY 4.0) + NOAA SWPC Kp + replaceable Open-Meteo endpoint. Shows **UNKNOWN** when weather, Kp or airspace data is missing, old, or does not cover the area. The free airspace source (FAA) covers the US only. No NOTAMs. |
| 3D model & alignment | ✅ | "3D alignment": live 3D quadcopter Canvas twin (or bench preview) + `AHRS_ORIENTATION` / `COMPASS_ORIENT` |
| FPV OSD layout, VTX band & power | 🟡 | "FPV OSD": type, units, screens and a preview; items can't be moved and no positions are written. "VTX band & power": 40-channel 5.8 GHz table + `VTX_*` parameters. |
| Safehomes & failsafe simulator | ⛔ | INAV concept; ArduPilot failsafes are on "Failsafe" |

## 5. Params (gui.md §6)

| Asked | Status | Note |
|---|---|---|
| Search, category chips, inline write, reboot banner, .param save/load | 🟡 | A row opens an edit sheet instead of writing inline. "Modified" chip hidden: parameter defaults aren't available |
| Parameter descriptions | 🟡 | Downloaded from ArduPilot on request (licensing); without the download only names/values show |

## 6. Novice Pilot Academy (gui.md §7)

| Asked | Status | Note |
|---|---|---|
| Tabs: anatomy, GCS guide (horizon tester), flight modes, quiz | ✅ | No "try mode live" buttons (safety) |
| AutoTune & AI check: agent `.md` report + `.tlog` share | ✅ | |
| Build & PIDs calculator (prop/cells → filters, accel, expo, battery volts) | ✅ | Own implementation, unit-tested; writes only those parameters, with confirmation; frame/ESC/GPS presets are information only |

## 7. Links (gui.md §8) and firmware (§9)

| Asked | Status | Note |
|---|---|---|
| ExpressLRS Wi-Fi, ESP32 TCP bridge, UDP, BLE, tlog replay | ✅ | Plus a 4G/VPN link and a demo mode (built-in replay) |
| PX4 adapter, INAV MSPv2 | ⛔ | ArduPilot only in this release (claims and testing) |

## 8. Added since the prototype (not in gui.md)

- Demo mode, first-launch safety notice, About & legal screen, privacy manifest (App Store requirements).
- Resizable windows (PR #7): checked by `WindowSizeUITests`.

## How to report

Open an issue on GitHub. For design differences, name the prototype screen and element (for example "Fly ›
action dock › RTL colour"), say what the prototype shows and what the app shows, and attach a screenshot of each.
