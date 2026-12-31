# Possum Pilot — Complete GUI & Engineering Handoff Specification (`gui.md`)

> **Interactive Reference Prototype:** [`prototype/ipad-gcs-ui.html`](prototype/ipad-gcs-ui.html) (100% offline self-contained HTML5/JS prototype using 175 real cached Web Mercator tiles in `prototype/tiles/` (not in the repository) via [`prototype/fetch_tiles.py`](prototype/fetch_tiles.py))  
> **Target Codebase:** SwiftUI iPadOS App in `App/` + `Packages/MAVLinkKit/`  
> **Purpose:** Complete UI/UX, interaction, telemetry, formula, and Swift integration specification so an iOS/MAVLink engineer can wire every prototyped screen and feature directly to live vehicles (**ArduPilot** primary, **PX4** adapter, optional **INAV MSPv2**).

---

## 1. Viewport Targets, Design System & Pilot Modes

### 1.1 Supported iPad Viewports (Landscape Only / First)
| Profile | Logical Canvas (`pt`) | Notes |
|---|---|---|
| iPad Pro 13" | `1366 × 1024` | Primary full-canvas layout |
| iPad Pro 11" | `1194 × 834` | Ensure `.coach-bar` and left panel never collide |
| iPad 10.9" / Air | `1180 × 820` | `.novice-tabs` wraps cleanly; minimum 44 pt touch targets |

### 1.2 Theme Tokens (`Cockpit Dark` & `Field Daylight`)
- **Cockpit Dark (Default):**
  - Background: `#0a101a`, Translucent Panel: `rgba(17, 25, 39, 0.88)` + `backdrop-filter: blur(12px)`, Solid Panel: `#111827`, Card: `rgba(255,255,255,0.055)`, Border: `rgba(148,163,184,0.22)`
  - Accents: Primary `#0ea5e9` / `#38bdf8`, Success `#10b981` / `#34d399`, Warning `#f59e0b` / `#fbbf24`, Danger `#ef4444`
- **Field Daylight:** High-contrast outdoor sunlight theme (`#eef2f7` background, `#0f172a` ink, crisp borders).
- **Non-Blocking UI Rule:** Critical controls (`ARM`, `RTL`, `LAND`, PFD HUD, Left Setpoints) live on floating translucent cards over the full-screen map canvas — **never** use modal alerts that obscure the map during flight.

### 1.3 Pilot Level Toggle (`Novice Mode` vs `Pro Mode`)
- **Novice Mode:**
  - Defaults vehicle to **ArduCopter** (`LOITER`), opens the **5-Step Guided Flight Coach** bar on `Fly`.
  - Locks raw **`Params`** tab behind a safety shield (`#btn-unlock-pro` / `#btn-back-novice`) so beginners cannot accidentally disable failsafes or reverse motors.
- **Pro Mode:**
  - Unlocks all tabs (`Fly`, `Plan`, `Setup`, `Params`, `Novice`), full parameter table, and multi-vehicle selection (`ArduCopter`, `ArduRover`, `ArduSub`).

---

## 2. Global Top Avionics Bar (`52 pt` Height)
Maps to [`App/UI/RootView.swift`](App/UI/RootView.swift):

| Slot | Control | Behavior / Data Binding |
|---|---|---|
| Left | **Link Pill** (`ELRS`, `ESP32 Bridge`, `UDP`, `BLE`, `Replay`) | Opens `ConnectView` modal (`App/UI/ConnectView.swift`) |
| Left | **Vehicle + Mode Pill** (`Copter · LOITER`, `Rover · AUTO`, `Sub · DEPTH_HOLD`) | Opens Mode Grid Popover (`VehicleModel.setMode`) |
| Left | **ARM / DISARM Status Pill** | Reflects `HEARTBEAT.base_mode` armed flag |
| Left | **Pre-Arm Health Pill** | Green `Pre-Arm OK` or Amber `Warning` (taps open Checklist/Pre-Arm) |
| Center | **5-Screen Switcher** | `Fly` \| `Plan` \| `Setup` \| `Params` \| `Novice` |
| Right | **Telemetry Strip** | GPS Sats & HDOP (`14 sats · 0.8`), Battery Voltage & `%`, Voice Alerts mute toggle (`SpeechAlerts.swift`), Diagnostics `i` button (`DiagnosticsView.swift`) |

---

## 3. Screen 1: `Fly` (Map, Left Setpoints, HUD, Actions, Drawers, AutoTune)

### 3.1 Map Workspace ([`App/Map/MapCanvas.swift`](App/Map/MapCanvas.swift), [`OfflineMaps.swift`](App/Map/OfflineMaps.swift))
- **Layers:** `Esri World Imagery` (offline tiles `tiles/esri_world_imagery/z/y/x.jpg`), `Hybrid` (`esri_world_imagery` + `esri_labels`), `OSM Street` (`tiles/osm/z/y/x.png`).
- **Overlays Rendered on Map:**
  - `FENCE_ENABLE == 1` circular fence (`FENCE_RADIUS` meters) + polygon fence vertices.
  - Planned waypoint path (`mission` items) + numbered pins.
  - Home pin (`H`).
  - **INAV Safehome Pads (`S1`, `S2`, `S3`):** Emerald diamond pins + dashed landing ring when `safehomes.enabled == true`.
  - **Altitude Angel Airspace & No-Fly Zones (Possum Pilot Feed):** Translucent color-coded circles (`Red` Prohibited NFZ, `Amber` CTR Authorization Required, `Yellow` Advisory NOTAM, `Green` Open Facilitated Zone) toggled via map **`NFZ: ON/OFF`** button and configured under `Setup › Flight Conditions`. Also supports voluntary flight reporting on Arm/Disarm.
  - Active Guided target crosshair (`flyTarget`), red flight trail polyline, ADS-B traffic chevron (`ADSB_VEHICLE`), and rotating vehicle heading chevron.
- **Map Interactions:**
  - Drag to pan (auto-disables `Follow` when panning).
  - Tap on map in `Fly` opens a non-blocking **Guided Fly-Here** action pill (`Fly Here` switches/sends Guided target).
  - Measure tool places ruler pins and displays distance in meters/ft.
- **Right Map Tools Column:** `Layer` switcher, `NFZ: ON/OFF`, `+` / `−` Zoom, `Follow ON/OFF`, `Center Home`, `Measure`, `Clear Trail`.

#### 3.1.1 Where Offline Maps Are Downloaded & Stored on iPad
Already wired in [`App/Map/TileCache.swift`](App/Map/TileCache.swift), [`App/Map/OfflineMaps.swift`](App/Map/OfflineMaps.swift), and [`App/Storage/DocumentsStore.swift`](App/Storage/DocumentsStore.swift):
- **Primary Offline Download Provider:** `Esri World Imagery` (`https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}`, up to `40,000` tiles per download circle around Home/target, Zoom `6..maxZoom` plus inner `2 km` high-resolution takeoff detail).
- **OSM Policy:** `OpenStreetMap` (`https://tile.openstreetmap.org/{z}/{x}/{y}.png`) caches viewed tiles automatically on disk, while bulk pre-fetch is restricted to Esri imagery (`TileSource.allowsAreaDownload`).
- **iPad Storage Folder:** Stored inside the iPad app `Documents/` container at **`On My iPad › Possum Pilot › tiles/esri_world_imagery/{z}/{x}/{y}.jpg`** (and `tiles/osm/{z}/{x}/{y}.png`). Storing under `Documents/` ensures tiles remain visible in the iPadOS Files app, survive Sideloadly 7-day re-signs, and load completely offline when connected to an ExpressLRS Wi-Fi hotspot without internet.

### 3.2 Left-Screen Speed & Target Altitude / Sub Depth Card (`#left-setpoint-panel`)
Positioned top-left directly under the map badge (`top: 56 pt, left: 12 pt, width: 244 pt`), collapsible into `#left-setpoint-pill` so it never overlaps the bottom-left PFD HUD or centered Novice Coach bar:

| Vehicle | Speed Range & Step | Speed Preset Chips | Altitude / Depth Range | Height/Depth Presets | Live Telemetry & MAVLink Wire Action |
|---|---|---|---|---|---|
| **ArduCopter** | `0.0 – 20.0 m/s` (`0.5`) | `2`, `5`, `10`, `15` | **Altitude High:** `0 – 120 m` (`1 m`) | `10`, `25`, `50`, `100` | Displays `Now <gs> / <targetSpeed>`; warns in amber if `targetAlt > FENCE_ALT_MAX`. Sends `MAV_CMD_DO_CHANGE_SPEED` + `MAV_CMD_DO_CHANGE_ALTITUDE` (or Guided alt setpoint). |
| **ArduRover** | `0.0 – 12.0 m/s` (`0.5`) | `1`, `2.5`, `5`, `8` | Hidden (`Ground Vehicle — Alt 0.0 m`) | — | Syncs `CRUISE_SPEED` parameter & sends `MAV_CMD_DO_CHANGE_SPEED`. |
| **ArduSub** | `0.0 – 3.0 m/s` (`0.1`) | `0.5`, `1.0`, `1.5`, `2.5` | **Depth (`0` to minus):** `-100 – 0 m` (`0.5 m`) | `0`, `-5`, `-15`, `-30`, `-50` | Strictly `<= 0` (`0 m` surface down to `-100 m` deep). Top Sub badge and HUD right box also display negative depth (`-3.4 m`). Sends `SET_POSITION_TARGET_GLOBAL_INT` (`z = targetDepth` or `DEPTH_HOLD` setpoint). |

### 3.3 Bottom-Left PFD HUD Card ([`App/UI/HUDView.swift`](App/UI/HUDView.swift))
- `348 pt` wide collapsible card (`Hide` shrinks to bottom-left `#hud-pill` with `ALT/DEPTH • GS • HDG`).
- Sky/ground artificial horizon pitch ladder + roll bank arc + top heading tape.
- Centered left box: `GS m/s`; Centered right box: `ALT m` or negative `DEPTH m` (ArduSub); Bottom armed/mode pill.
- **6 Customizable Quick Tiles:** Click any tile to swap metric (`alt`, `gs`, `dist`, `vs`, `batt`, `hdg`, `volt`, `curr`, `sats`, `roll`).

### 3.4 Right Thumb Action Dock & Non-Blocking Bars ([`App/UI/ActionsView.swift`](App/UI/ActionsView.swift))
- Vertical right dock: `ARM/DISARM`, `TAKEOFF` (Copter only; opens `5 / 10 / 20 / 30 m` selector bar), `LOITER` / `HOLD` / `DEPTH_HOLD`, `RTL` (amber), `LAND` / `SURFACE`.
- **Slide-to-Confirm Bar (`#confirm-bar`):** Required for `ARM`, `DISARM` (includes `Force Disarm` option), and `RTL`.
- **Leak Banner (`#sub-leak-banner`):** Red alert bar shown when ArduSub hull leak sensor triggers.
- **AutoTune Banner (`#autotune-banner`):** Non-blocking live Roll/Pitch/Yaw percentage banner when `mode == AUTOTUNE`:
  - During/after completion: **`Land & Disarm in AutoTune (Save PIDs)`** commits candidate gains (`mod = true`).
  - Safety cancel: **`Switch to LOITER (Discard PIDs)`** exits AutoTune and keeps original gains.
  - Once saved: **`Export .md + Log for Agent`** exports `.tlog` + `.md` brief.

### 3.5 Bottom Floating Drawers & Virtual Joysticks
- Drawers (`App/UI/FlightDataTabs.swift`): **Checklist** (auto Pre-Arm checks + interactive walkaround ticks + min voltage field), **Messages** (`STATUSTEXT` stream + badge count), **Graph** (`TelemetryHistory.swift` rolling multi-series chart), **Servo** (`SERVO_OUTPUT_RAW` bars), **Control** (dual touch virtual sticks for Rover/Sub with gain slider `JS_GAIN_DEFAULT`).

### 3.6 Novice Safety Guardrails & Teaching Know-How (Unified GCS Interface)
**`Novice Mode` keeps the exact same Possum Pilot `Fly` layout as `Pro Mode`** so beginners learn on the real cockpit tools rather than switching between two completely different interfaces:
- **Beginner 30 m / 5 m/s Safety Cap (`beginnerCap`):** When `Novice Mode` is active on Copter, the Left Setpoint Card caps `targetAlt` at **`30 m`** and `targetSpeed` at **`5.0 m/s`** (with a green `Beginner Cap Active` indicator) and restricts Guided Takeoff presets to `3 / 5 / 10 m`.
- **Top 5-Step Guided Flight Coach (`#novice-coach-bar`):** Walks the student step-by-step on `Fly` (`NFZ & Checklist` → `LOITER` → `Takeoff 5m` → `Tap Green Map Fly Here` → `RTL`).
- **Interactive Lesson & Teaching Curriculum (`Novice › 2. iPad GCS Guide`):** Teaches first-time pilots **Mode 2 Stick Controls** (Left = Climb/Yaw, Right = Pitch/Roll), **Speed Ladder (`Cine 2 m/s` → `Normal 5 m/s` → `Sport 12 m/s Pro-only`)**, a **5-Minute Instructor Checklist** (verifying Altitude Angel `Green Open` zones + `GO` conditions, `GPS 3D Fix`, `LOITER` air-brake, `D / H / H.S. / V.S.`, and `RTL`), plus a live toggle for the Beginner `30 m / 5 m/s` Cap.

---

## 4. Screen 2: `Plan` ([`App/UI/PlanView.swift`](App/UI/PlanView.swift), [`MissionStore.swift`](App/Vehicle/MissionStore.swift))
- Right-docked `344 pt` Mission Card over interactive offline map:
  - Segmented mode switcher: **`Mission` | `Fence` | `Rally`**
  - Quick generators: **`+ Takeoff`**, **`+ Grid`**, **`+ RTL`**, **`Clear`**
  - Waypoint list with alt, command (`WAYPOINT`, `TAKEOFF`, `LOITER_TIME`, `RTL`), drag-to-move on map, click map to append.
  - MAVLink Mission Transfer bar (`MissionProtocol.swift`): **`Read`**, **`Write`** (progress `%`), **`.waypoints`** QGC/MP file export.

---

## 5. Screen 3: `Setup` — Complete 22-Page Field & Workshop Suite
Maps to [`App/UI/SetupView.swift`](App/UI/SetupView.swift), [`SetupExtraPages.swift`](App/UI/SetupExtraPages.swift), [`RoverSetupPage.swift`](App/UI/RoverSetupPage.swift), [`SubSetupPage.swift`](App/UI/SubSetupPage.swift), plus new SwiftUI views to add.

### 5.1 Global Armed Safety Write-Lock Rule (Betaflight for iOS Pattern)
> Whenever `vehicle.armed == true`, Setup pages (`easyconfig`, `fence`, `battery`, `motordir`, `ports`, `rates`, `osd`, `vtx`, `alignment`, `backups`) **MUST disable write/save/apply/restore buttons** and prepend a red `#setup-armed-lock` banner with a **Disarm to Unlock** action.

### 5.2 All Pages by Stage

| Stage | `setupPage` ID | Title & Inspiration | Key UI Controls & Parameter / MAVLink Mapping |
|---|---|---|---|
| **1. Pre-Flight** | `easyconfig` *(default)* | **Easy Configuration** *(Betaflight Config Tab)* | **5-Step Guided Flow Strip** (`Frame & PIDs` → `Easy Config` → `Ports & 3D Align` → `Motor Spin` → `Rates & Failsafe`). **System & Sensors:** Gyro `2kHz`/`1kHz` (`INS_GYRO_RATE`), PID loop `400Hz`/`300Hz` (`SCHED_LOOP_RATE`), Accel/Baro/Mag ON/OFF switches (`COMPASS_USE`, `BARO_PRIMARY`). **Craft Name** text field (`ATHENS-QUAD-01`). **Max Arm Angle** slider (`10°–180°`, presets `25° Safe` / `180° Any`). **DShot Beacon:** `RX_LOST`, `RX_SET`, Tone `1–5`, **Test ESC Beep** (`NTF_BUZZ_TYPES`). **Other Features:** `AIRMODE`, `OSD`, `GPS`, `TELEMETRY`, `BLACKBOX LOGGING`, `LED_STRIP` toggles + **Save & Reboot** (auto-records backup first). |
| 1. Pre-Flight | `conditions` | **Flight Conditions** *(Betaflight iOS)* | Saved flying site selector, **GO / CAUTION / NO-GO** verdict (`NO-GO` if `wind@120m >= 32 km/h` OR `Kp >= 5.0` OR `rain >= 50%`; `CAUTION` if `w120 >= 22` OR `Kp >= 4.0`). Displays Wind `@10m / 80m / 120m`, **Geomagnetic Kp Index**, **Airspace / NOTAM**, offline last-reading cache note, and threshold test sliders. |
| 1. Pre-Flight | `prearm` | **Pre-Arm & Sensors** | Live health tiles (Gyro/Accel, Compass, Baro, GPS1, EKF3, Pre-Arm check) + test warning toggle. |
| 1. Pre-Flight | `fence` | **Geofence & Max Alt** | `FENCE_ALT_MAX`, `FENCE_RADIUS`, `FENCE_ENABLE`. |
| 1. Pre-Flight | `battery` | **Battery & Failsafe** | `BATT_ARM_VOLT`, `BATT_LOW_VOLT`, `BATT_CRT_VOLT`, low/critical action selectors (`BATT_FS_LOW_ACT`, `BATT_FS_CRT_ACT`). |
| 1. Pre-Flight | `failsafe` | **Safehomes & Failsafe** *(INAV)* | Alternate Safehome pads (`S1–S3` plotted on Fly/Plan maps), max distance slider, `+ Add Current Drone Pos`, `Set Target`, plus **Stage 1 Guard Delay → Stage 2 Action (`RTH_SAFEHOME`, `LAND`, `LOITER`)** live failsafe countdown simulator. |
| **2. Calibrate** | `alignment` | **3D Model & Alignment** *(INAV / Betaflight iOS)* | Interactive 3D Quadcopter Digital Twin (`SceneKit` / `RealityKit` or `Canvas` projection in Swift) synced to live `ATTITUDE` or manual bench Roll/Pitch/Yaw sliders; `AHRS_ORIENTATION` & `COMPASS_ORIENT` selectors + **Write Alignment Params**. |
| 2. Calibrate | `accel` | **Accelerometer (6-Axis)** | 6-step `MAV_CMD_PREFLIGHT_CALIBRATION` Level/Left/Right/NoseDown/NoseUp/Back flow (`CalibrationStore.swift`). |
| 2. Calibrate | `compass` | **Compass (MagCal)** | `MAV_CMD_DO_START_MAG_CAL` spherical fitness sphere (`CalibrationStore.swift`). |
| 2. Calibrate | `radio` | **Radio & Flight Modes** | Live RC channel bars (`RC_CHANNELS`) + `FLTMODE1..6` assignment. |
| 2. Calibrate | `motors` | **Motor Test** | Mandatory safety confirmation + individual `MAV_CMD_DO_MOTOR_TEST` (`10%` throttle). |
| 2. Calibrate | `motordir` | **Motor Direction Wizard** *(SpeedyBee)* | Red mandatory **"ALL PROPELLERS ARE REMOVED"** unlock checkbox. **Props In (ArduCopter Default: M1=CCW, M2=CCW, M3=CW, M4=CW)** vs **Props Out** preset + per-motor **Reverse Spin** & **Spin 12%** buttons + **Save to BLHeli / AM32 ESCs** (`SERVO_BLH_AUTO=1` passthrough). |
| 2. Calibrate | `ports` | **Ports / UART Matrix** *(Betaflight)* | Table for `SERIAL1, 2, 3, 4, 6` assigning ArduPilot `SERIALx_PROTOCOL` (`0=Disabled, 2=MAVLink2, 5=GPS, 9=Rangefinder, 16=ESC Telem, 23=RCIN CRSF, 33=MSP DisplayPort`) and `SERIALx_BAUD` (`57–921`), with duplicate protocol conflict warning. |
| **3. Vehicle** | `vehicle` | **Frame & Vehicle Setup** | Copter frame / Rover steering (`RoverSetupPage.swift`) / Sub gain & thruster (`SubSetupPage.swift`). |
| 3. Vehicle | `rates` | **Rates Curve & Presets** *(Betaflight)* | Real-time stick deflection vs deg/s curve (`ACRO_RP_RATE`, `ACRO_Y_RATE`, `ACRO_RP_EXPO`, `ANGLE_MAX` centidegrees) + filterable **One-Click Presets** (`Novice Smooth Cinema`, `ELRS 250Hz/500Hz`, `Long-Range + Safe RTH`, `5" Freestyle`, `Indoor MTF-01`). |
| 3. Vehicle | `osd` | **FPV OSD Layout** *(SpeedyBee / INAV)* | 3 profiles (`1: Cruise`, `2: Minimal`, `3: Failsafe`), Video Backend (`MSP HD DJI/Walksnail`, `HDZero`, `Analog`), `16:9` interactive drag/tap preview box, visibility checkboxes, writes `OSD_TYPE` & `OSD1_ENABLE`. |
| 3. Vehicle | `vtx` | **VTX Band & Power** *(Betaflight iOS)* | Standard 5.8 GHz `VTX_TABLE` across Bands `A, B, E, F, R` × Channels `1–8` (`5658–5945 MHz`), Power `25 / 200 / 400 / 800 mW`, **Pit Mode (`1 mW`)** toggle, writes `VTX_FREQ`, `VTX_POWER`, `VTX_OPTIONS`. |
| **4. Logs & App** | `logs` | **DataFlash Log Review** | Channel plotters (`CTUN.Alt`, `ATT.Roll`, `CTUN.ThO`), `.bin` / `.tlog` download (`DataFlash.swift`, `LogStore.swift`), plus **Copy Agent `.md`**, **Save Session `.tlog`**, and **Export Agent `.md` + Setup**. |
| 4. Logs & App | `backups` | **Backups & Auto-Diff** *(Betaflight iOS)* | Records automatic pre-write parameter snapshots (`recordAutoBackup`) before Easy Config, Rates, Build & PIDs, or AutoTune writes. Shows firmware compatibility badge, live diff count, **Inspect Diff**, **Restore Backup**, and **+ Take Manual Snapshot**. |
| 4. Logs & App | `cli` | **Field CLI Terminal** *(SpeedyBee / Betaflight)* | Interactive command prompt with quick-tap chips supporting `help`, `status`, `diff`, `dump`, `tasks`, `ports`, `safehome`, `version`, `get <prefix>`, `set <PARAM> = <VAL>` (`PARAM_SET`), `save`, `clear`, and **Copy Output**. |
| 4. Logs & App | `offline` | **Offline Maps** | Field radius slider (`1–20 km`), zoom `16–18`, tile cache estimator, saved regions (`TileCache.swift`). |
| 4. Logs & App | `planner` | **Units & App Settings** | Metric/Imperial (`PlannerSettings.swift`), speed units (`m/s`, `km/h`, `mph`, `knots`), keep-screen-awake. |

---

## 6. Screen 4: `Params` ([`App/UI/ParametersView.swift`](App/UI/ParametersView.swift), [`ParameterStore.swift`](App/Vehicle/ParameterStore.swift))
- Search bar (`FENCE`, `SR6_`, `ATC_RAT_`, `BATT_`, etc.).
- Category chips: **`All` | `Tuning` | `Battery` | `Fence` | `ELRS / SR6` | `Modified`**.
- Inline numeric editing with per-row `Write` (`PARAM_SET`), `Mod` badge, `Reboot` badge banner (`PREFLIGHT_REBOOT_SHUTDOWN`), and `.param` Save / Load.

---

## 7. Screen 5: `Novice Pilot Academy` (New `App/UI/NoviceAcademyView.swift`)

### Tabs 1–4: Interactive School
1. **Drone Anatomy:** Top-down SVG/image with 6 clickable numbered hotspots (`FC & Gyro/IMU`, `GPS + Compass`, `ELRS Telemetry`, `LiPo Battery`, `4-in-1 ESC`, `Propellers & Frame`).
2. **iPad GCS Guide:** Live interactive Pitch (`-25°..+25°`) & Roll (`-35°..+35°`) sliders driving a miniature PFD Artificial Horizon.
3. **Flight Modes:** Beginner cards (`LOITER`, `GUIDED`, `RTL`, `LAND`, `AUTO`, `AUTOTUNE`, `STABILIZE`) with **Try `<MODE>` Live →** shortcuts.
4. **First-Flight Quiz:** Interactive multi-choice safety quiz with explanations and `Novice Ready to Fly!` badge at score `>= 4/5`.

### Tab 5: `5. AutoTune & AI Check`
- **AutoTune Rules & Simulator:**
  - Controls for `AUTOTUNE_AXES` (`7=All`, `3=R+P`, `1=Roll`, `2=Pitch`, `4=Yaw`) and `AUTOTUNE_AGGR` (`0.05..0.10`).
  - Live Roll → Pitch → Yaw calibration progress bars + **Before vs After PID Gains** diff table (`ATC_RAT_RLL_P/I/D`, `ATC_RAT_PIT_P/I/D`, `ATC_RAT_YAW_P/I`, `ATC_ANG_RLL_P`, `ATC_ANG_PIT_P`).
  - Enforces ArduPilot's exact rule: land & disarm in `AUTOTUNE` to save gains; exit to `LOITER` first to discard.
- **Save Flight Log + Drone Setup + AI Agent Brief (`.md` + `.tlog`):**
  - Buttons: **Copy `.md` for Agent**, **Download Agent `.md`**, **Save Flight Log (`.tlog`)**, **Save Both (Log + `.md`)**.
  - On iPadOS, use `UIActivityViewController` / SwiftUI `ShareLink` + save into `DocumentsStore.swift` (`Files › Possum Pilot › logs/`).
  - Exact `.md` Report Structure (`buildAgentReviewMarkdown()`):
    1. Questions for the AI Agent (PID D-gain safety / oscillation check, Battery/Geofence novice safety, log anomaly check).
    2. Drone Setup & Radio Link (Vehicle/Firmware, **Hardware Build Profile**, **Easy Configuration** toggles & Craft Name, Current Mode/Armed, Link rate/loss, EKF/GPS sats/HDOP, `FLTMODE1–6`, Geofence & Battery guardrails).
    3. AutoTune Session Summary + Markdown table of **Before vs After PIDs & Delta `%`**.
    4. Flight Telemetry Summary (`Max Roll`, `Max Pitch`, `Peak Alt`, `Min Volt`, `Peak Current`) + recent CSV telemetry block (`t_s,mode,roll_deg,pitch_deg,yaw_deg,alt_m,gs_ms,volt_v,curr_a`).
    5. Recent `STATUSTEXT` messages list.
    6. Full `.param` snapshot (`# modified` tagged).

### Tab 6: `6. Build & PIDs` — Hardware Dropdown Builder & Verified Official ArduPilot Formulas

> **IMPORTANT FOR PROGRAMMER:** All formulas below are taken verbatim from [`ArduPilot/MissionPlanner ConfigInitialParams.cs`](https://github.com/ArduPilot/MissionPlanner/blob/master/GCSViews/ConfigurationView/ConfigInitialParams.cs) and [`ArduPilot/MethodicConfigurator`](https://github.com/ArduPilot/MethodicConfigurator/blob/master/ardupilot_methodic_configurator/configuration_steps_ArduCopter.json). Do NOT invent arbitrary curves.

#### 7.1 Hardware Dropdown Selections & Parameter Mappings
- **Quick Real-Build Presets** (`MethodicConfigurator` verified rigs):
  1. `micoair_fy680` — MicoAir743 v2 + Tarot FY680 Hexa (`10"` 3-Blade, 6S LiPo, BlueJay BDShot600, MG-A01 M10)
  2. `marmotte5` — Armattan Marmotte 5v2 (`5"` 3-Blade Quad X, 6S LiPo, BDShot600, RTK F9P)
  3. `chimera7` — iFlight Chimera7 LR (`7"` 2-Blade Quad H, 6S LiPo, Matek H743-SLIM, M8Q)
  4. `x500v2` — Holybro X500 V2 Starter (`10"` 2-Blade Quad X, 4S LiPo, Pixhawk 6C, DShot300, M10)
  5. `x650v2` — Holybro X650 V2 Heavy-Lift (`15.5"` 2-Blade Quad X, 6S LiPoHV, Pixhawk 6C, AM32 BDShot600)
- **Chassis / Frame (`FRAME_CLASS`, `FRAME_TYPE`):**
  - Quad X (`1, 1`), Quad H/Deadcat (`1, 3`), Quad Plus (`1, 0`), Quad BetaFlightX (`1, 12`), Hexa X (`2, 1`), Octa X (`3, 1`), Y6 Coaxial (`5, 10`)
- **Flight Controller / IMU:**
  - MicoAir743 v2 BMI088+BMI270 (`SCHED_LOOP_RATE=400, INS_GYRO_RATE=1`), MicoAir F405 v2 (`400, 0`), Pixhawk 6C/6X (`400, 1`), Matek H743-SLIM (`400, 1`), CubeOrange+ (`400, 1`)
- **ESC Protocol:**
  - Bi-Dir DShot600 (`MOT_PWM_TYPE=6, SERVO_BLH_AUTO=1, INS_HNTCH_MODE=3`)
  - Bi-Dir DShot300 (`MOT_PWM_TYPE=5, SERVO_BLH_AUTO=1, INS_HNTCH_MODE=3`)
  - BLHeli_S Standard DShot300 (`MOT_PWM_TYPE=5, SERVO_BLH_AUTO=1, INS_HNTCH_MODE=1`)
  - Standard PWM / T-Motor (`MOT_PWM_TYPE=0, SERVO_BLH_AUTO=0, INS_HNTCH_MODE=1`)
- **GPS / Flow:**
  - u-blox M10 UART (`GPS1_TYPE=2, SERIAL3_PROTOCOL=5`), M9N/M8N UART (`2, 5`), RTK F9P (`2, 5`), DroneCAN GNSS (`GPS1_TYPE=9, CAN_P1_DRIVER=1, CAN_D1_PROTOCOL=1`), Optical Flow + LiDAR Indoor MicoAir MTF-01 (`GPS1_TYPE=0, SERIAL3_PROTOCOL=2`)

#### 7.2 Exact Swift Translation of Verified Formulas (`D = propInches`, `N = battCells`)
```swift
func roundToArdu(_ value: Double, precision: Int) -> Double {
    if precision >= 0 {
        let f = pow(10.0, Double(precision))
        return (value * f).rounded() / f
    }
    let p = pow(10.0, Double(abs(precision)))
    let v = value + (5.0 * p) / 10.0
    return (v - v.truncatingRemainder(dividingBy: p)).rounded()
}

let insGyroFilter = max(20.0, (289.22 * pow(D, -0.838)).rounded())
let halfGyro = max(10.0, ((insGyroFilter / 2.0) * 10.0).rounded() / 10.0)
// ATC_RAT_RLL_FLTD = ATC_RAT_PIT_FLTD = ATC_RAT_RLL_FLTT = ATC_RAT_PIT_FLTT = ATC_RAT_YAW_FLTT = halfGyro
// ATC_RAT_YAW_FLTD = 0, ATC_RAT_YAW_FLTE = 2, INS_ACCEL_FILTER = 10

let atcAccelYMax = max(8000.0, roundToArdu(-900.0 * D + 36000.0, precision: -2))
let atcAccelPMax = max(10000.0, roundToArdu(-2.613267 * pow(D, 3) + 343.39216 * pow(D, 2) - 15083.7121 * D + 235771.0, precision: -2))
let atcAccelRMax = atcAccelPMax
let acroYawP = ((0.5 * atcAccelYMax / 4500.0) * 100.0).rounded() / 100.0
let motThstExpo = min(((0.15686 * log(D) + 0.23693) * 100.0).rounded() / 100.0, 0.80)

// Battery Chemistry: LiPo (4.20 / 3.30), LiPoHV (4.35 / 3.30), LiIon (4.10 / 2.80)
let motBatVoltMax = cellMax * N
let motBatVoltMin = cellMin * N
let battArmVolt   = (N - 1.0) * 0.1 + (cellMin + 0.3) * N
let battLowVolt   = (cellMin + 0.3) * N
let battCrtVolt   = (cellMin + 0.2) * N
```
- **Verified Spot-Check Values (use in unit tests):**
  - `5"` prop → `INS_GYRO_FILTER = 75`, `MOT_THST_EXPO = 0.49` *(matches `Marmotte5v2`)*
  - `10"` prop → `INS_GYRO_FILTER = 42`, `ATC_ACCEL_P_MAX = 116700`, `MOT_THST_EXPO = 0.60` *(matches `Holybro_X500_V2` & `TarotFY680Hexacopter`)*
  - `15.5"` prop → `INS_GYRO_FILTER = 29`, `MOT_THST_EXPO = 0.67` *(matches `Holybro_X650_LTE`)*

---

## 8. Wireless Links & Diagnostics ([`App/Link/`](App/Link/LinkManager.swift))
| Link Option | Transport File | Protocol / Port Notes |
|---|---|---|
| ExpressLRS Wi-Fi (**Bench Only**) | [`App/Link/ELRSBackpack.swift`](App/Link/ELRSBackpack.swift) | `http://10.0.0.1` MAVLink UDP `:14555 <-> :14551`. Display warning: RC link pauses while ELRS Wi-Fi is active. |
| ESP32-S3 USB-to-Wi-Fi Bridge | [`App/Link/NetworkTransports.swift`](App/Link/NetworkTransports.swift) | TCP client `192.168.4.1 :5761` (and SITL `127.0.0.1 :5760`). |
| UDP Listen / Unicast | [`App/Link/NetworkTransports.swift`](App/Link/NetworkTransports.swift) | Listen iPad port `14550` (SiK / DroneBridge). |
| Bluetooth LE UART | [`App/Link/BLETransport.swift`](App/Link/BLETransport.swift) | CoreBluetooth scan for `FFE0` (HM-10/HC-08) & Nordic UART Service (`6E400001-...`). |
| TLog Replay | [`App/Link/ReplayTransport.swift`](App/Link/ReplayTransport.swift) | Scrubbing bar (`0.5× .. 10×`) playing `.tlog` from [`DocumentsStore.swift`](App/Storage/DocumentsStore.swift). |

---

## 9. Multi-Firmware Reality (`ArduPilot` vs `PX4` vs `INAV`)

> Recommended Swift Architecture: introduce a `FirmwareAdapter` protocol in `App/Vehicle/` (`ArduPilotMAVLinkAdapter` default, optional `PX4MAVLinkAdapter`, and future `INAVMSPv2Adapter`).

| Prototype Capability | ArduPilot (`MAVLink v2`) | PX4 (`MAVLink v2`) | INAV (`MSPv2` Required) |
|---|---|---|---|
| Map / HUD / Missions / `.tlog` Replay | Native | Native (`.ulg` logs) | Telemetry only over MAVLink; full via `MSPv2` |
| Flight Modes | `LOITER / GUIDED / RTL / LAND / AUTOTUNE` | Translate to `POSITION / OFFBOARD / RETURN / LAND` | Translate via `MSPv2` AUX mode ranges |
| AutoTune | `AUTOTUNE` flight mode | Parameter trigger `MC_AT_START=1` | `AUTOTUNE` mode / CLI |
| Build & PIDs Calculator | `ATC_RAT_*`, `INS_GYRO_FILTER`, `MOT_THST_EXPO` | Map to `MC_ROLLRATE_P/I/D`, `IMU_GYRO_CUTOFF`, `DSHOT_CONFIG` | Map via `MSPv2` PIDs / CLI |
| Safehomes & Failsafe | Maps to MAVLink Rally Points + `FS_THR_ENABLE` | Maps to Mission/Rally + `COM_RC_LOSS_T` | Native `safehome 0..7 <en> <lat*1e7> <lon*1e7>` |
| Ports / UARTs | `SERIALx_PROTOCOL` + `SERIALx_BAUD` | Per-driver (`GPS_1_CONFIG`, `MAV_0_CONFIG`) | Native `serial` MSPv2 |
| FPV OSD Editor | `OSD1_*` params | Not supported natively | Native MSP DisplayPort profiles |
| Field CLI Terminal | Local wrapper mapping `set/get/diff/dump` -> `PARAM_SET/GET` | Native **MAVLink Shell (`SERIAL_CONTROL` nsh)** | Native INAV serial/BLE CLI |

---

## 10. Swift File Integration Map & Suggested Delivery Order

### 10.1 Existing Files to Extend vs New Files to Create
- **Extend Existing Swift Files:**
  - `App/UI/RootView.swift` — Top Avionics Bar + `Novice / Pro` pilot mode toggle + `Novice` tab.
  - `App/UI/FlightMapView.swift` & `App/Map/MapCanvas.swift` — Left Setpoint card (`#left-setpoint-panel`), `AutoTune` non-blocking banner, Novice 5-step Coach bar, and Safehome diamond overlay.
  - `App/UI/HUDView.swift` — Centered Sub negative depth (`0` to `-100 m`).
  - `App/UI/SetupView.swift` & `App/UI/SetupExtraPages.swift` — Armed Write-Lock wrapper + Easy Configuration, Conditions, Motor Direction Wizard, Ports Matrix, Rates & Presets, 3D Alignment, OSD, VTX, Backups & Auto-Diff, Field CLI.
  - `App/UI/ConnectView.swift` — ESP32-S3 (`:5761`), BLE `FFE0`/NUS labels, ELRS Wi-Fi Bench-Only warning.
  - `App/Vehicle/ParameterStore.swift` & `App/Vehicle/CommandCenter.swift` — Auto-backup snapshot diff store before writes, batch `PARAM_SET`, speed/alt/sub-depth MAVLink commands.
- **Suggested New Swift Files:**
  - `App/UI/LeftSetpointOverlay.swift` — Speed + Copter Altitude (`0..120m` or `30m` Novice Cap) / Sub Depth (`0..-100m`) card.
  - `App/Map/AirspaceService.swift` — Altitude Angel airspace zone layers (`Red / Amber / Yellow / Green`) + voluntary flight reporting on Arm/Disarm.
  - `App/UI/NoviceAcademyView.swift` — Interactive Drone Anatomy, Horizon Tester, Modes, Quiz, AutoTune monitor & AI Agent `.md` + `.tlog` Share Sheet exporter.
  - `App/Vehicle/InitialTuneCalculator.swift` — Exact `ConfigInitialParams.cs` + `MethodicConfigurator` formulas & presets.
  - `App/Vehicle/AgentReportExporter.swift` — Generates `agent-drone-check-<timestamp>.md` + `.tlog` bundle.

### 10.2 Phased Delivery Plan
1. **Phase 1 (Core In-Flight UX):** Left Speed & Alt/Sub-Depth (`0` to `−m`) overlay, Armed Write-Lock in Setup, Connect modal updates (`ESP32-S3 :5761`, BLE `FFE0`, ELRS Bench note).
2. **Phase 2 (Novice Onboarding & Safe Tuning):** `NoviceAcademyView` (6 tabs), `InitialTuneCalculator` (`Build & PIDs`), AutoTune progress banner + Save/Discard rules, and **Agent `.md` + `.tlog` Share Exporter**.
3. **Phase 3 (Field Configurator Parity):** `Easy Configuration`, `Flight Conditions (GO/NO-GO)`, `Backups & Auto-Diff`, `3D Model & Alignment`, `Motor Direction Wizard`, `Ports/UART Matrix`, `Rates Curve & Presets`, `OSD Layout`, `VTX Band/Power`, `Safehomes & Failsafe Simulator`, and `Field CLI`.
4. **Phase 4 (Multi-Firmware):** `PX4MAVLinkAdapter` (`POSITION`/`OFFBOARD`, `MC_AT_START`, MAVLink Shell `nsh`) and optional `INAVMSPv2Transport`.
