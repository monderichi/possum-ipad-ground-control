# Independent code audit, 2026-12-27

`main` at `ee3a41f`, changes since `ae71163` (`App`, `Packages`, `Config`, `project.yml`, `tools`, `scripts`).

**SAFE TO SELL AFTER FIXES (code)**

It must not be sold as it is: 2 blockers and 4 majors. All six have small, local fixes.

How to read the evidence:

- **Probe**: I ran the app's real code (`App/Link`, `App/Vehicle`, MAVLinkKit, unmodified copies) on macOS against simulated vehicles
  on loopback, or fed it input directly.
- **Trace**: I followed the code by reading. ArduPilot's side was read in the local 4.7.3 source.
- The app itself, its screens, the simulator and real hardware were not run by me.

## Findings

| ID | Severity | Status | Where |
|---|---|---|---|
| CA-01 | blocker | CONFIRMED (probe) | `App/Link/LinkManager.swift:268`, `:609`; `App/Link/NetworkTransports.swift:193-198` |
| CA-02 | blocker | CONFIRMED (trace), already known to the project | `App/Map/GroundHazardService.swift:4-5`, `:15` |
| CA-03 | major | CONFIRMED (probe + ArduPilot source) | `MissionProtocol.swift:389-393`; `App/Vehicle/MissionStore.swift:200-213`, `:228` |
| CA-04 | major | CONFIRMED (probe) | `App/Link/LinkManager.swift:729`; `App/UI/ConnectView.swift` backup footer |
| CA-05 | major | CONFIRMED (probe) | `FlightConditionsParser.swift:532-558`; `SetupFlightConditionsPage.swift` verdict card |
| CA-06 | major | CONFIRMED (probe) for the behaviour; meaning of the codes from a third-party list | `AirspaceParser.swift:899-927`, `:975` |
| CA-07 | minor | CONFIRMED (probe) | `FlightConditionsParser.swift:151-159` |
| CA-08 | minor | CONFIRMED (probe) | `FlightConditionsParser.swift:226-242` |
| CA-09 | minor | CONFIRMED (probe) | `App/Vehicle/MissionStore.swift:154-160`, `:275-278` |
| CA-10 | minor | PLAUSIBLE (trace) | `MissionProtocol.swift:441`, `:525` |
| CA-11 | minor | CONFIRMED (trace) | `App/UI/NFZWarnings.swift:64`, `:142-192` |
| CA-12 | minor | CONFIRMED (trace) | `App/UI/SetupEasyConfigPage.swift:81-86`, `:319` |
| CA-13 | minor | CONFIRMED (probe) | `AirspaceParser.swift:526-531`, `:749-760` |
| CA-14 | minor | CONFIRMED (probe) | `AirspaceParser.swift:1069-1074`, `:342-345`; `AirspaceService.swift:520`, `:567` |
| CA-15 | minor | CONFIRMED (probe) | `AirspaceParser.swift:840-861` |
| CA-16 | minor | CONFIRMED (trace) | `AirspaceService.swift:100-111`; `FlightConditionsService.swift:54` |
| CA-17 | minor | PLAUSIBLE (trace of both sides, not run) | `App/Vehicle/CalibrationStore.swift`; `App/Vehicle/LogStore.swift` |

### CA-01 blocker: an ARM that the app reported as failed can reach the drone a minute later (TCP link)

- **What happens:** on the plain *TCP* link nothing drops a stalled connection. Commands wait in it and are delivered when the path works
  again. The buttons stay enabled for up to 5 s after the link dies.
- **Probe:** link stalls at 4 s; ARM at 7 s; the app says "Arm/disarm: no answer from vehicle" at 12 s; the path works again at 67 s; the
  vehicle then receives **three ARM commands, 60 s after the tap**.
- **Harm:** the pilot sees "no answer", walks to the drone with the iPad, the Wi-Fi reconnects, and the drone arms beside them. Mode changes
  and takeoff behave the same.
- **4G:** protected by the 8 s watchdog, with a smaller gap. Retries sent while the new connection is still being set up are queued in it. In
  the probe a 10 s old ARM arrived that way.
- The code comments and `FIX_LOG.md` name this danger, but it was only fixed for 4G. It is older than this diff.
- **Fix:** (1) watch stalls on `.tcp` too (`watchStalls = kind == .cellular4G || kind == .tcp`; the scenario `nc_tcp_no_stall_restart`
  expects the opposite and has to change); (2) in `NWClientTransport.send`, drop data unless the connection is `.ready`; (3) when a
  command times out over TCP, restart the connection before saying "no answer".
- **Verify:** a scenario that stalls a TCP proxy for 60 s after an ARM: the vehicle must receive no COMMAND_LONG after the path returns.

### CA-02 blocker: the hazard layer uses a server that does not allow commercial apps

- `defaultServer` is the public `overpass-api.de`. The file itself says "RELEASE BLOCKER"; `docs/APP_STORE_READINESS.md` 3.14 has it as open.
  I did not check the server's terms myself.
- **Fix:** use an own server, or remove the layer from version 1. Nothing in the build stops a release with the public address: add a check.
- **Verify:** the release build contains no `overpass-api.de`.

### CA-03 major: "Vehicle accepted" for a mission that is only partly on the vehicle

- **What happens:** any `MISSION_ACK` with result 0 ends an upload as successful, whatever was asked for so far. "Fly here" and *Change
  altitude* stay available during an upload, and ArduPilot answers them with exactly such an ACK (`GCS_Common.cpp:985-1008`).
- **Probe (real `MissionStore`):** 21 items, 5 sent, then "Fly here". Result: "Wrote 20 mission items. Vehicle accepted." The vehicle then asks
  for item 5 and gets nothing.
- **Harm:** ArduPilot has already cut the old mission to the new length, so it holds 5 new items followed by old ones. Starting AUTO flies
  that mixture. On ExpressLRS an upload is slow enough for this to happen.
- An ACK addressed to another ground station, or one that arrives before the first request, is accepted too (probe).
- **Fix:** accept result 0 only when the last item was requested (or the list is empty) and the ACK is for this ground station; refuse
  `guidedGoTo` while `busy != nil`.
- **Verify:** unit tests for the three cases; a scenario with "Fly here" during an upload.

### CA-04 major: with the ExpressLRS backup, commands can go to another drone

- **What happens:** the backup counts as the same vehicle when system ID and type match. ArduPilot's default system ID is 1, so two copters
  with factory settings match.
- **Probe:** 4G vehicle disarmed in Loiter, another copter on the backup armed in RTL. The app shows "Backup: Ready". After the 4G stall it
  shows armed / RTL, and the user's DISARM goes to the **other** copter.
- **Harm:** a disarm or RTL meant for one aircraft hits another one in the air. Two receivers with the same binding phrase are enough.
- Only `docs/CAMERA_SETUP.md:118` warns about it. The app does not.
- **Fix:** compare both links before saying "Ready": armed state and mode for several seconds, better the board's unique ID
  (`AUTOPILOT_VERSION`). Refuse on a mismatch, and put the warning beside the switch.
- **Verify:** the two-vehicle probe as a scenario: the backup must stay "different vehicle", and no command may reach it.

### CA-05 major: green "GO" without gusts, and in fog or thunder

- The default weather source reports no gusts, so gusts are **never** checked by default. The card still shows GO, with a small amber note.
- The weather symbol is read but not used. Probe: `fog` gives GO, and a thunderstorm symbol with 0 mm of rain gives GO.
- Temporary flight restrictions are not part of the FAA layers used here, and the card does not say so (only a general "verify NOTAMs" line
  further down the page).
- **Harm:** GO is the strongest word on the page, and buyers will rely on it.
- **Fix:** without gusts the best result is CAUTION; fog and thunder give at least CAUTION; or replace "GO" by "Within your limits" and list
  what was not checked in the same card.
- **Verify:** unit tests for no gusts, fog and thunder.

### CA-06 major: some OpenAIP restrictions are drawn green and never warn

- Codes the app does not know become "Other", and "Other" without an ICAO class is **green**: no warning in Plan or Fly, no alert for "Fly here",
  and it does not stop a GO.
- **Probe** with ICAO class 8 (none assigned): types 25, 31 and 36 all come out green with no warning. A
  [third-party description of the API](https://kevin-mcisaac.github.io/the_paragliding_app/api/OPENAIP_API_STRUCTURE.html) lists them as military
  training area, **temporary flight restriction** and military control zone. The app treats type 29 as the flight restriction instead, and 33
  (flight information sector in that list) as a UAS zone. The official schema could not be read by me: check it.
- **Fix:** take the list from the official schema; unknown or unclassified types must be amber, never green.
- **Verify:** a test over all codes 0 to 36 and one unknown code.

### Minor findings

- **CA-07, old forecast read as current:** the first MET Norway entry is taken without looking at its time, and its age is counted from the
  download. Probe: an entry from 2020 gives GO. *Fix:* choose the entry for the current hour, else UNKNOWN. *Verify:* unit test.
- **CA-08, wind units ignored:** a custom Open-Meteo address that asks for m/s is read as km/h, although the answer names its unit. Probe:
  13 m/s with gusts of 18 m/s gives GO. *Fix:* read `current_units` / `hourly_units`, refuse unknown ones. *Verify:* unit test per unit.
- **CA-09, broken-off upload:** after Disconnect during an upload the banner stays at "Writing 21 mission items…". A failed upload does not say
  that the vehicle may now hold a mixture of the old and the new mission. *Fix:* say both, and "do not start AUTO before a complete write".
  *Verify:* disconnect during an upload.
- **CA-10, check of the last item:** when the final answer is lost, only the last item is compared, and for items without a position only the
  command number. A changed `DO_JUMP` or speed at the end could pass as uploaded. *Fix:* compare the parameters too. *Verify:* unit test.
- **CA-11, silence without data:** Plan says nothing when the zone layer was never used, and the Fly banner never says that the drone is where
  no zones were loaded. The only sign is "NFZ: ?" for the middle of the map. *Fix:* a quiet "airspace not checked" in both. *Verify:* fly out
  of a saved area.
- **CA-12, switches lose the value:** in Easy configuration, off and on again turns `FS_THR_ENABLE` 3 (always land) into 1 (always RTL). The
  dialog shows only the number of changes. *Fix:* restore the vehicle's own value; list old and new values. *Verify:* unit test on staging.
- **CA-13, zones read wrongly without a note:** an unreadable OpenAir centre (`V X=`) reuses the previous centre, so the circle lands in the
  wrong place and is not counted as unreadable. GeoJSON corner points beyond ±180° are dropped and the zone gets smaller, also uncounted.
  *Fix:* clear the centre and count both. *Verify:* unit tests with the probe's inputs.
- **CA-14, frozen app from a bad file:** one OpenAir line with 20,000 digits takes 21 s, and the time grows with the square of the length; 8,000
  zones with the same id take 2.7 s (debug build). This runs on the main thread, and downloads have no size limit. *Fix:* limit line and file
  size, number duplicate ids with a dictionary, parse off the main thread. *Verify:* timing tests.
- **CA-15, Class E is amber by accident:** the words "CLASS" and "CLASS_E2" next to each other contain "class c". The result is safe today, but
  every Class E area warns, and a harmless clean-up would remove the warning for surface Class E. *Fix:* decide by the `CLASS` field and
  whether the zone starts at the surface. *Verify:* unit tests for E2 and E5.
- **CA-16, API keys in plain settings:** the OpenAIP, airspace and weather keys are in `UserDefaults`, unlike the camera password (Keychain).
  *Fix:* Keychain. *Verify:* the preferences file holds no key.
- **CA-17, calibration and log download after a link switch:** ArduPilot sends accelerometer steps and log data only to the link they began on
  (`AP_AccelCal.cpp`, `AP_Logger_MAVLinkLogTransfer.cpp`). After a switch the app would stay on the old step or wait. *Fix:* stop both with a
  message when the link changes. *Verify:* a backup scenario for each.

## Checked and found correct

**Links and commands**
- A switch to the backup drops the 4G connection hard, so waiting commands are lost, not late. The retry goes out on the new link only.
- Only the 1 Hz ground station heartbeat goes out on both links. Data from the waiting link is not applied.
- Going back to 4G waits for running commands and mission transfers. Time in the background is not counted as silence.
- Disconnect and reconnect: generation checks drop late data on both queues.
- Demo and replay send nothing: the replay transport ignores `send`, and commands, writes, missions and calibration are refused.
- Mission restarts always begin with a new count, at most 3 times. I found no path where a restart alone reports a partial mission.

**Rewritten app layer, compared with `ae71163`**
- Lost-link flag (5 s), stale attitude and position (3 s), `reset()` after Disconnect, vehicle lock, and the checks for NaN and impossible values.
- Manual control stops when the link, the vehicle type or the app's focus is lost, with one neutral frame. NaN gives zero.
- Calibration, speech, history, inspector, settings and replay: no safety regression found.

**Parameters**
- Writes are refused while armed, also for a queue that was filled before arming. New pages write only what the user changed.
- Copter 4.7 names and units (cdeg/deg, cm/m) on Rates, Tuning, Easy configuration and initial tune. Broken values from the vehicle are not used.

**Airspace and hazards**
- Failed, partial, cut-off, old (24 h) and out-of-area results read as unknown and prevent GO. FAA data outside the US reads as not covered.
- Legs are sampled for missing data. Damaged saved files are kept aside and reported.

**Camera**
- RTP, RTSP and MJPEG parsing: lengths are checked before every access, buffers are limited, and I found no overflow or out-of-bounds read.
- The password is in the Keychain, is not logged, not written into request lines, and not sent to a redirect host or a newly typed host.
- A picture older than 2 s is hidden and the drawn horizon returns. Growing delay is detected for RTP. MJPEG has no clock; the app says so.

**Crashes**
- No new force unwrap or unchecked `Int(...)` on network or vehicle values in the changed files.

## Not checked

- Unit tests, scenarios, SITL and UI tests: not run by me (the lead is running them).
- The app on a screen: layout, SwiftUI redraw behaviour, open menus, VoiceOver.
- Real iPad, real vehicle, real 4G modem, real ExpressLRS backpack, real cameras, USB receivers, Bluetooth.
- Live answers of the FAA, OpenAIP, MET Norway, NOAA and Overpass servers, and their terms of use.
- Decoder behaviour with hostile H.264/H.265 or very large JPEG pictures (Apple's code).
- Speed and memory with 30,000 hazards or 20,000 zones on an iPad.
- Novice Academy texts and quiz answers, colours and design changes: only skimmed for code problems.
- `tools/` and `scripts/`: only `pi_camera.sh` was read. Its stream has no password; the script says so.
- Code that did not change since `ae71163`, except where a changed file calls it.
