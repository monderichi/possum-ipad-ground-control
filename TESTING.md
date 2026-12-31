# Possum Pilot: test plan

Thank you for testing. The app is a native iPad ground station for ArduPilot. It was tested with simulated vehicles, and it has read a real copter on the
bench. **Nobody has flown a real vehicle with it yet.** That is what this test is for.

Work through the sections in order. Sections A–F are bench tests (no flying; **propellers off** for
anything that can spin a motor). Only do section G (flight) when A–F pass and you are at a legal,
safe flying site.

For every test, record **Pass / Fail / Partly / Skipped**, plus a short note. For any failure,
also attach the diagnostics report and the telemetry log (see "How to send feedback").

---

## What you need

- An iPad on iPadOS 16 or newer, a Windows or Mac computer with **Sideloadly**, and an Apple ID.
- The app file (`.ipa`) from the Releases page (`README.md`, *Install*); the build number is in the app under ⓘ › Version.
- An ArduPilot vehicle (tested setup: ArduCopter 4.7.x) and one of these links:
  - **ExpressLRS** with *Link Mode = MAVLink* and *Backpack Telemetry = WiFi* (main target), or
  - a Wi-Fi telemetry bridge (ESP8266/ESP32, DroneBridge), or
  - SITL / MAVProxy on a computer on the same Wi-Fi.
- Optional: the desktop ground station, to compare values.

## How to send feedback

1. Open a *Test report* under *Issues* on GitHub, with a list like `B3 Fail: HUD frozen, orange banner shown`.
2. For a failure, add ⓘ (top bar) › **Share diagnostics report**. The telemetry log (**Share latest telemetry log**) helps most, but it contains the **GPS positions of your
   flight**, and everybody can read an issue: attach it only if you do not mind.
3. Screenshots help a lot: on iPad, press the top button and volume-up together.

---

## A. Install and first launch

| ID | Steps | Expected |
|---|---|---|
| A1 | Install the `.ipa` with Sideloadly. On the iPad, trust the Apple ID (*Settings › General › VPN & Device Management*); enable Developer Mode if asked. | The app icon appears and the app opens in landscape, showing the Connect sheet. |
| A2 | Tap ⓘ in the top bar. | Diagnostics shows a version like `1.0.0 (build N, abc1234)`. Write the build number in your report. |
| A3 | Open the Files app › *On My iPad* › *Possum Pilot*. | Folders `logs`, `params`, `missions` and `tiles` exist. |

## B. Connection and live data

| ID | Steps | Expected |
|---|---|---|
| B1 | Power the drone **from a battery** and turn on the transmitter. Join the `ExpressLRS TX Backpack …` Wi-Fi (password `expresslrs`). In the app choose **ExpressLRS WiFi** › Connect, and allow **Local Network**. | Within ~5 s the top bar shows the firmware (e.g. ArduCopter), the mode and the GPS state. The Connect sheet footer shows "Read from the backpack: …" with the ports. |
| B2 | Tilt and turn the drone by hand. | The **HUD horizon** rolls and pitches and the heading tape turns. No orange "NO ATTITUDE DATA" banner. *(This failed in an earlier build; please test carefully.)* |
| B3 | Check **Quick** and **Status**. | Altitude, speed, battery voltage and GPS look plausible and match the desktop ground station if you have it. |
| B4 | Status › ESC telemetry (DShot/BLHeli ESCs only). | RPM and temperature per motor are shown (0 RPM when disarmed is fine). |
| B5 | Walk away until the link drops, then come back. | The red "NO HEARTBEAT" banner appears and clears when the link returns. Voice says "Telemetry lost" / "Link restored". |
| B6 | ⓘ › look at **Heartbeat sources** and **Messages received**. | Lists the flight controller (e.g. `1/1: quadrotor, autopilot 3`); ATTITUDE is counted. |

## C. Parameters

| ID | Steps | Expected |
|---|---|---|
| C1 | Top bar › **Params**. | All parameters download (progress top right; up to ~1 min over ExpressLRS). Count matches the desktop ground station. |
| C2 | Tap **Save**. | A `.param` file appears in Files › Possum Pilot › params. |
| C3 | Search `MAV6_` (ArduPilot 4.7+; `SR6_` on older firmware) or any group; open one; change it slightly; **Write to vehicle**; then set it back. | The banner confirms the value the flight controller stored. |
| C4 | Open a parameter with a list (e.g. `FRAME_CLASS`) and one with checkboxes (e.g. `ARMING_CHECK`). | Options and bit names are shown with descriptions. **Don't write unless you mean it.** |
| C5 | **Load** the file from C2. | "0 differ" (or only the values you changed). |

## D. Setup (bench, props off)

| ID | Steps | Expected |
|---|---|---|
| D1 | Setup › Pre-arm & sensors › **Run pre-arm checks now**. | "PreArm: …" messages appear for any problems; sensors show OK/Unhealthy. |
| D2 | Setup › Accelerometer › **Calibrate accelerometer**. Follow the six positions. | The app asks for each position in turn; ends with "successful". Reboot afterwards. |
| D3 | Setup › Compass › **Start**, rotate the vehicle in all directions. | Progress bars reach 100%, then report success with fitness and offsets. |
| D4 | Setup › Radio calibration. Move the sticks and switches. | Bars follow the sticks. *Calibrate* writes RC*_MIN/MAX/TRIM only if you tap Save. |
| D5 | Setup › Flight modes. Flip the mode switch. | The active position is highlighted green. |
| D6 | **PROPS OFF.** Setup › Motor test, tick "props removed", tap A, B, C, D at 5 %. | Each motor spins briefly in the expected order. |
| D7 | Setup › Geofence & max altitude: set e.g. 60 m, **Apply altitude limit**. | FENCE_ALT_MAX = 60, FENCE_ENABLE = 1, FENCE_TYPE includes bit 0 (check in Params). |
| D8 | Setup › Battery monitor. | Voltage/current match a multimeter, or Calibrate voltage fixes it. |
| D9 | Setup › DataFlash logs › **List**, then download the smallest log. | Progress and speed are shown; the `.bin` appears in Files › Possum Pilot › logs › dataflash and opens in the desktop ground station. |

## E. Maps and planning (no flight needed)

| ID | Steps | Expected |
|---|---|---|
| E1 | Only if you have a map tile server of your own: set it as **Custom tile server (licensed)** and tick that you may cache its tiles. **At home with internet**: Map › Offline maps… › centre on your flying field, radius 10 km › Download. | Finishes in a few minutes; the area appears under "Saved areas". Apple's maps cannot be saved. |
| E2 | After E1: turn Wi-Fi/mobile data off (or be on the ExpressLRS hotspot), choose the custom layer, pan around the saved area. | The imagery shows without internet; zooming past the saved level shows enlarged (blurry), not blank, imagery. |
| E3 | Top bar › **Plan**. Tap the map to add ~5 waypoints, drag one, tap one to edit (try "Loiter Time"), add +Takeoff and +RTL. | Markers, path and list update; the editor shows the desktop ground station's parameter names. |
| E4 | **Write**, then **Clear**, then **Read**. | The same mission comes back from the vehicle. |
| E5 | File › Save .waypoints; open it in the desktop ground station (Load WP File). | Same waypoints in the desktop ground station. |
| E6 | Plan › Survey: outline 4 corners, Generate. | A lawn-mower grid is appended to the mission. |
| E7 | Plan › Fence: tap 4 points, Write. Plan › Rally: 1 point, Write. Read both back. | They round-trip, and the desktop ground station shows them too. |

## F. Flight Data extras (bench)

| ID | Steps | Expected |
|---|---|---|
| F1 | Flight Data › **Checklist**. | GPS, satellites, link, battery, altitude, EKF and pre-arm show green/red correctly. |
| F2 | Flight Data › **Actions**: tap a quick mode (e.g. Loiter, or Stabilize on the bench). | The mode changes; voice announces it; the banner says "accepted" or explains the refusal. |
| F3 | Arm and disarm from Actions (**props off**). | Confirmation dialogs; the vehicle arms/disarms; any refusal reason appears in Messages. |
| F4 | Flight Data › **Servo**: on a non-motor output (e.g. a servo or camera trigger), tap Low/High. | The output moves; motor outputs are greyed out. |
| F5 | Connect sheet › *Replay a telemetry log* › pick a log. | The HUD and map replay it; play/pause, scrub and speed work. |

## G. Flight (only after A–F pass, at a safe legal site, with a pilot ready on the sticks)

| ID | Steps | Expected |
|---|---|---|
| G1 | Fly manually in Loiter/AltHold. | The HUD, altitude, speed and map position follow the vehicle smoothly; the trail is drawn. |
| G2 | Upload a short mission (takeoff 10 m, 2 waypoints, RTL). Switch to **Auto**. | The vehicle flies it; the current waypoint is highlighted green in Plan. |
| G3 | In Guided, **long-press the map** › Fly here (low altitude, nearby). | The vehicle flies to the point. |
| G4 | With the altitude fence set low (D7), climb towards it. | The fence triggers the configured action (RTL/Land). |
| G5 | After landing, ⓘ › share the report and the latest log. | Both files open on your computer. |

---

## Known limitations (no need to report)

- Firmware flashing, ESC calibration, joystick input and desktop Python scripts aren't
  available on a sideloaded iPad.
- Only one vehicle at a time.
- With a free Apple ID the app must be re-installed (re-signed) every 7 days; your files stay.
- Don't connect the desktop ground station and the iPad to the same ExpressLRS backpack Wi-Fi at the
  same time (the backpack talks to only one ground station).
