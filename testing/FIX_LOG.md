# Fix log (branch `bug_fixes`)

> Reviews (`REVIEW_*.md`), audits and plans named here are in the authors' private archive. The codes in comments, such as BUG-042 or CA-03, are explained in this file and in
> `TESTING_RESULTS.md`; LIC, AR and RA numbers come from the archived audits.

One entry per fix: bug id → cause → change → proof (test). Bug details and repros: `TESTING_RESULTS.md`.
Code comments at each change are tagged `// BUG-0xx:`.

## MAVLinkKit (unit-tested with `testing/unit/run_unit_tests.sh`)

| Bug | Change | Proof |
|---|---|---|
| BUG-002 | `CommandSession` queues a second command with the same id until the first one is resolved (COMMAND_ACK has no request id), then sends and retries it on its own; force-disarm is never queued. `pendingCommands` includes queued ones. | `test_BUG002_disarmNotCompletedByEarlierArmAck`, `test_BUG002_secondModeChangeRetriedAfterFirstAck`, `test_BUG002_forceDisarmGoesOutImmediately`, `probe_command_overwrite.sh` |
| BUG-007 | `MissionItem.e7()` converts degrees without trapping (non-finite → 0, clamp); `isValidCoordinate`; legacy `MISSION_ITEM` scales x/y only for location commands (others are param5/6); `WaypointFile.parse` rejects non-finite values and impossible positions (`badLine`). | `test_BUG007_*`, `probe_waypoint_file_nan/_huge_lat.sh`, `probe_mission_item_nan_coord.sh`, `probe_fuzz_pipeline.sh` |
| BUG-010 | `WaypointFile.parse` stops at `maxItems` (10 000) with `tooManyItems`. (App side: see below.) | `probe_waypoint_file_huge.sh` |
| BUG-016 | Loss estimate: late/duplicate packets no longer move the sequence baseline; a late packet that had been counted missing is un-counted. | `test_BUG016_reorderedPacketsAreNotLoss`, `test_cov_duplicatesDoNotCountAsLoss`, `reorder.sh` |
| BUG-020 | `ParamFile.parse` skips nan/inf. | `test_BUG020_paramFileRejectsNonFinite`, `probe_param_file_nan.sh` |
| BUG-033 | Mission upload: MISSION_ACK INVALID_SEQUENCE (13) is not fatal (ArduPilot keeps the upload open); after the last item, MISSION_ACK ERROR (1) or exhausted retries start a read-back (`uploadVerify`: MISSION_REQUEST_LIST → MISSION_COUNT must equal the uploaded count). The unit tests' simulated vehicle gained an `arduPilotLike` mode that behaves like SITL 4.7.3. | `testUploadToArduPilotLikeVehicleSurvivesLoss` (60 runs at 30 % loss), `sitl_lossy*.sh` |

## App (compiled as the full app for Mac Catalyst; behaviour checked by the headless harness scenarios/probes)

| Bug | Change | Proof |
|---|---|---|
| BUG-001 | NO HEARTBEAT shows whenever a vehicle was seen and its heartbeat stopped (`linkAlive: heartbeatAlive \|\| systemID == nil`); TCP reconnects every 2 s after failure/remote close; status bar shows "—" when not live. | `tcp_drop.sh` PASS |
| BUG-003 | `VehicleModel` drops non-finite/absurd ATTITUDE and VFR_HUD values; HUD label via `HUDView.whole()`; map marker transform only with finite angles. | `nan/inf/huge_values.sh`, `probe_hud_label_*` PASS |
| BUG-004 | Positions/home/ADS-B outside ±90/±180 rejected; `MapCanvas` only centres on `CLLocationCoordinate2DIsValid` coordinates. | `bad_latlon.sh` PASS |
| BUG-005 | Flight-mode channel 0 = "Mode switch disabled"; picker and Rover page use `UInt32(exactly:)`/finite checks. | `probe_fltmode_ch0`, `param_nan.sh` PASS |
| BUG-006 | `ActionLimits` ranges (takeoff 1–500, speed 0.1–50, alt 1–1000, fly-here 2–500 m); labels without `Int()`; persisted bad values repaired on appear. | `probe_takeoff_alt_huge` PASS |
| BUG-007 (UI) | Waypoint editor refuses invalid positions on Done. | UI `test_Z5_…` |
| BUG-008 | `VehicleModel.warning`: failsafe/fence/EKF/battery STATUSTEXT (≤ WARNING, 15 s) or battery ≤ 20 % / ≤ 10 %; HUD banner as a real accessible view; battery item coloured. | `battery_failsafe.sh`, UI `test_BUG008_…` |
| BUG-009 | `CalibrationStore.handle` uses `UInt32(exactly:)` and only codes 1–6/success/failed. | `accelcal_live_nan.sh`, `probe_accelcal_*` PASS |
| BUG-010 (app) | `MissionStore.setItems`/`addSurvey` refuse > 10 000 items with a banner; seq clamps. | `probe_waypoint_file_huge`, `probe_survey_huge` PASS |
| BUG-011 | Fly-here validates altitude, waits (≤ 5 s) for GUIDED before sending, and reports the vehicle's MISSION_ACK. | `fly_here.sh` |
| BUG-012 | `disconnect()` resets the vehicle model (armed/mode/attitude/battery/GPS cleared). | `stale_after_disconnect.sh` PASS |
| BUG-013 | Disconnect / Reconnect / Replay ask for confirmation when the vehicle is armed. | UI `test_BUG013_…` |
| BUG-014 | Servo overrides blocked while `SERVOn_FUNCTION` is unknown. | `servo_before_params.sh` PASS |
| BUG-015 | `VehicleModel.positionStale` (no valid position for 3 s or no fix); vehicle marker faded. | `gps_loss.sh` PASS |
| BUG-016 (UI) | Link % over the last 5 s (`LinkManager.linkQualityPct`), "—"/0 % when nothing arrives. | `reorder.sh` PASS |
| BUG-017 | Command timeout checks HEARTBEAT mode/armed before reporting failure. | `no_ack.sh` PASS |
| BUG-018 | Battery calibration refused while armed; changes outside ±20 % need confirmation. | UI `test_Z6_…` |
| BUG-019 | DataFlash downloads above 256 MB refused with a message (whole-log RAM buffer kept for now). | code |
| BUG-020 (app) | `ParameterStore.set`/`setMany` refuse non-finite values; NaN == NaN in compare. | `param_set.sh`, `param_nan.sh` |
| BUG-021 | Accel cal resends a lost confirm when ArduPilot keeps asking for the same position; STATUSTEXT result fallback. | `accel_cal_lossy*.sh` |
| BUG-022 | Fence page asks before applying a limit below the current altitude while armed. | `fence_breach.sh` PASS |
| BUG-023 | Backpack port 0 falls back to typed ports; `enabled:false` → failed state with instructions. | `probe_elrs_backpack_json` PASS |
| BUG-024 | Connect disabled with an inline error for ports outside 1–65535. | code |
| BUG-025 | No "Telemetry lost" on a deliberate Disconnect; speech muted during replay. | code |
| BUG-026 | Replay controller reset on open; a failed replay ends replay mode. | `replay.sh` |
| BUG-027 | Pending command banner resolved when sessions re-attach/detach. | code |
| BUG-028 | Compass progress 100 % only on success. | `compass_cal_fail.sh` |
| BUG-029 | Radio calibration requests RC_CHANNELS at 10 Hz while capturing, default afterwards. | code |
| BUG-032 | Transport callbacks are never mutated after wiring; generation checks drop late callbacks (no TSan race). | TSan re-run |
| BUG-036 | `Text(verbatim:)` for PWM/RPM/counts (no locale grouping). | UI `test_D4_radioBars` |
| BUG-037 | Packets reach the UI in batches every 50 ms instead of one main-queue hop per datagram. | `catalyst.sh perf` |
| BUG-038 | ManualControl treats non-finite stick values as centre. | `manual_control_rover/sub.sh` |
| BUG-039 | ADS-B: only valid positions, at most 300 aircraft. | code + UI `test_Z7_…` |
| BUG-033 (SITL) | Re-run against ArduCopter 4.7.3 SITL at 30 %/30 %/15 % loss: 3/3 uploads succeed (were 4/5 failing). | `sitl_lossy*.sh` PASS |
| BUG-034 | New `tools/gen_param_meta_ardupilot.py` converts ArduPilot's own `apm.pdef.json` (generated from the Copter-4.7.3 source with `param_parse.py`) into the app's metadata JSON for Copter/Rover/Sub/Plane/Tracker. Coverage of a 4.7.3 SITL dump: 99.9 % (was 57.9 %). TESTING.md C3 and README now say `MAV6_` (4.7+) / `SR6_` (older). Names only older firmware has (e.g. `ARMING_CHECK`, replaced by `ARMING_SKIPCHK` in 4.7; `SRn_*`) are kept from the previous metadata, so 4.6 vehicles keep their descriptions. | `testing/tools/param_meta_coverage.py`, UI `test_C4_…` |
| BUG-035 | Setup rows, Map and File menus get accessibility labels (SF Symbol names were read aloud); top-bar captions use primary colour (contrast). Partial: the remaining contrast findings are on system-styled controls. | UI `test_a11y_audit` |
| TEST-030 | Regression tests moved into `Packages/MAVLinkKit/Tests` (run by CI's `swift test`); new CI job `break-test` builds the headless harness and runs `run.py -j 3 ci` (all fake-drone scenarios + probes). | CI |
| TEST-031 | Identifiers: `connect.button`, `status.link`, `actions.arm`, `actions.disarm`, `plan.file`, `map.menu`, `setup.<page>`, `banner.noHeartbeat`, `banner.noAttitude`, `banner.warning`. | UI tests |
| (regression) | Batched UI updates could re-populate the model after Disconnect: the main-queue apply now checks the connection generation. | `stale_after_disconnect.sh` ×3 PASS |
| Version | `MARKETING_VERSION` 0.4.0 → 0.5.0 (project.yml, TESTING.md A2). | — |

## Review 1 (testing/REVIEW_1.md): required changes applied

| # | Change | Proof |
|---|---|---|
| 1 | BUG-002 redesigned: a newer arm/disarm or mode command is **sent immediately** and the superseded one is never resent. ACKs within one timeout are ambiguous and ignored; the command is confirmed by a later ACK or by the HEARTBEAT armed flag / custom mode received ≥ 0.3 s after sending (`CommandSession.confirmByState`, `CommandCenter.confirmFromVehicleState`). | `test_BUG002_disarmSentAtOnceAndArmNotResent`, `test_BUG002_secondModeChangeRetriedAfterFirstAck`, `sitl_arm.sh` |
| 2 | Force-disarm after an in-flight ARM is not "accepted" by the ARM's ACK; it is retried until a later ACK or a disarmed heartbeat. | `test_BUG002_forceDisarmNotAcceptedByArmAck` |
| 3 | Other commands (servo, relay, motor test, REQUEST_MESSAGE) queue FIFO per id: every tap is sent. Labels follow the queue, so results name the right channel, and a released command shows "…" again. | `test_BUG002_servoTapsAreNotDropped` |
| 4 | BUG-033 verification reads back the **last item** after the count matches (command, position, altitude ±5 cm); a vehicle that is still receiving gets its re-requested item (back to upload), and DENIED means "keep waiting". | `testUploadNotConfirmedWhenVehicleKeptOldLastItem`, `testUploadToArduPilotLikeVehicleSurvivesLoss` (200 runs, 0 failures), `sitl_lossy*.sh` |
| 5 | Speech announces Armed/Disarmed only for a live vehicle; replay mutes speech before disconnecting. | code |
| 6 | RC page: layout modifiers restored (a `//` comment had swallowed them); capture min/max use `Text(verbatim:)`. | UI `test_D4_radioBars` |
| 7 | Disconnect is shown whenever a link exists (also while failed/retrying) or a replay runs. | code |
| opt. | CI comment moved to the simulator job and `-j 2`; UI batch flag reset on disconnect; fly-here 5 s no-answer message and its ACK window cleared by other mission operations; a failed replay fully disconnects. Also: the accel-cal start is resent (≤ 3×) when no position request arrives within 5 s. | `accel_cal_lossy*.sh` |

## Review 2 (testing/REVIEW_2.md): required changes applied

| # | Change | Proof |
|---|---|---|
| 1 | Heartbeat confirmation of a superseding arm/disarm or mode command only counts after its ambiguity window (`CommandSession.confirmByState(_:now:)`, `CommandCenter.markSent`): a heartbeat from before the superseded command took effect can't confirm a lost DISARM. | `test_BUG002_forceDisarmNotAcceptedByArmAck` (no confirmation inside the window), `sitl_arm.sh` |
| 2 | Fence uploads are verified by reading back **every** vertex (ArduPilot keeps the whole old fence on timeout); missions/rally keep the last-item check. | `testFenceUploadNotConfirmedWhenVehicleKeptOldFence`, `sitl_fence_rally.sh` |
| opt. | Released queued commands ignore ACKs for a short window (a duplicate ACK of the previous one can't accept them); heartbeat marks the link alive before `armed`, so arm/disarm during a dropout is still announced; an old link's 50 ms flush no longer takes the new link's batch; read-back compares only the command for non-location items, rally altitude ±1 m; `Int()` of huge SERVOn_FUNCTION values clamped. | unit 60/60, fake drone 86/86, SITL 21/21, UI suite 1 9/9 |

## Review 3 (testing/REVIEW_3.md): required changes applied

| # | Change | Proof |
|---|---|---|
| 1 | The "count matches and ≤ 1 item → done" shortcut applies only to a home-only **mission**. A one-item fence (single circle) or rally upload is read back like any other. | `testSingleFenceCircleAndRadiusChangeAreVerified` (moved single circle) |
| 2 | Fence read-back compares `param1`: circle radius ±1 m, vertex count of polygon vertices exact. | `testSingleFenceCircleAndRadiusChangeAreVerified` (radius-only change), `sitl_fence_rally.sh` |
| opt. | The short ACK window for released queued commands was removed: ignoring a command's own fast ACK made each queued servo/motor/camera command go out twice. A rare duplicate ACK of the previous command is the smaller risk. | `test_BUG002_servoTapsAreNotDropped`, unit 61/61, fake drone 86/86, SITL subset 5/5 |

## Review 4 (testing/REVIEW_4.md): required change applied

| # | Change | Proof |
|---|---|---|
| 1 | A queued command released after its predecessor's ACK is not resolved by an ACK before it has been sent (`attempts == 0`): that ACK can only be a duplicate for the predecessor. If the predecessor was resent, the released command's first send gets a short window (`min(0.5 s, timeout/3)`) for late duplicates. On a clean link each command still goes out once. | `test_BUG002_duplicateAckDoesNotAcceptUnsentQueuedCommand`, `test_BUG002_servoTapsAreNotDropped` |
| opt. | One-item rally upload verified (`testSingleRallyPointMoveIsVerified`). The simulated mission vehicle's RNG is seeded (SplitMix64), so the 200-run lossy test is repeatable. With `LOSSY_RUNS=3000` about 1 run in 3000 ends in "No answer from vehicle": 16 tries in a row for one item lost at 30 % each way (0.51^16), which is the dead-link limit working as designed. | unit 63/63, fake drone 86/86, SITL subset 4/4 |

## Review 5 (testing/REVIEW_5.md): required change applied

| # | Change | Proof |
|---|---|---|
| 1 | The short ACK window after a resent predecessor (added for review 4) is removed. It cascaded: the next command's own fast ACK was ignored, so it was resent, which marked the following one as "after a resend", and so on (every later motor test or photo went out twice). Only the review-4 guard stays: an ACK can't resolve a queued command that hasn't been sent yet. Known limit, documented in the code: COMMAND_ACK has no request id, so a late duplicate ACK of the previous command can still resolve the next one once it is sent. | `test_BUG002_queueRecoversAfterLostAckAndTimeout` (6, 7, 8 go out once each after a lost ACK and after a timeout), `test_BUG002_duplicateAckDoesNotAcceptUnsentQueuedCommand` |
| CI | The user has no GitHub Actions minutes left. The `break-test` job now runs only on a manual workflow run, and pushes from here on carry `[skip ci]`. All checks run locally. | unit 64/64, fake drone 86/86, SITL subset 3/3 |

## Round 2 (branch `bug_fixes_2`, after the 0.5.0 merge)

| Item | Change | Proof |
|---|---|---|
| BUG-019 | `LogDownloadSession(fileURL:)` writes each 90-byte chunk at its offset in a file (`FileHandle` seek + write), truncates to the real size at the short EOF chunk and ends with `.finishedFile(url, bytes:)`. RAM use is 1 byte per chunk instead of 2× the log. `LogStore` streams to `<name>.partial` and moves it into place on success; cancel, failure and detach delete the partial file. The 256 MB cap is replaced by a free-space check (keep 200 MB free). | `testFileBackedDownloadThroughLoss` (20 % loss, oversize LOG_ENTRY), `testFileBackedDownloadReportsUncreatableFile`, `log_download` + `sitl_log_download` (size matches, no `.partial` left) |
| REVIEW_5 opt. 3 | Quiet `requestMessage` results are counted per id instead of a set, so overlapping requests never show a "Request message: accepted" banner; reset on link change. | code (harness scenarios) |
| REVIEW_5 opt. 2 | The one-item fence/rally tests also require the read-back failure ("differs"), so a hang can't pass them. | `testSingleFenceCircleAndRadiusChangeAreVerified`, `testSingleRallyPointMoveIsVerified` |

Verified: unit 66/66, fake drone 86/86, SITL `sitl_log_download`, `sitl_arm`, `sitl_mission_roundtrip`.

Review R2-1 (`testing/REVIEW_R2_1.md`): **APPROVED**; its optional items were applied too:
- A zero-size log finishes at once ("is empty: nothing to save"; handle closed, partial deleted): `testFileBackedZeroSizeLogEndsAtOnce`.
- An existing `.bin` is replaced in one step (`replaceItemAt`).
- Leftover `*.partial` files from a killed run are swept on attach.
- A start error deletes the partial file.
- Background (quiet) requests don't get a red "link changed" banner.

BUG-037 (still PARTIAL): UI batches now publish at 10 Hz (was 20 Hz), and `messageCounts` (changes on every packet) is
no longer `@Published`. Measured with `testing/sim/catalyst.sh perf BreakTestUITests2/test_perf_highRateAndFlood`
(after the user approved macOS UI automation): avg CPU **34 % → 29 %** (50 Hz phase 34 → 26 %, STATUSTEXT flood 34 → 32 %),
RSS flat (322 → 321 MB; before +24 MB). Target < 15 % not reached: the remaining cost is re-rendering the whole view tree per
batch (next step: split VehicleModel into smaller ObservableObjects so the map/status don't redraw with the HUD).

Verified after these: unit 67/67, fake drone 86/86, SITL `sitl_log_download` + `sitl_arm` 2/2.

## Round 3 (branch `bug_037_split_model`, 2026-11-28): written on Windows, NOT compiled or measured yet

BUG-037 (still PARTIAL until measured): the whole view tree no longer redraws with every 10 Hz batch.
- New `App/Vehicle/FastTelemetry.swift` holds the high-rate fields: attitude, VFR_HUD, position, trail, RC/servo,
  vibration and ESCs. `VehicleModel.fast` owns it, and VehicleModel keeps read-only forwarders with the old names.
- Only the views that display these fields observe `FastTelemetry`: `HUDContainer` (the HUD, extracted from RootView),
  Quick/Status tabs, checklist, servo, ESC, radio/modes/prearm/servo setup pages, and the map. RootView no longer observes
  the vehicle.
- VehicleModel publishes only real changes:
  - low-rate fields (heartbeat, GPS, SYS_STATUS, EKF, home, radio, SCALED_PRESSURE2, mission current) are assigned
    only when they change;
  - `lastHeartbeat` is no longer `@Published`;
  - STATUSTEXT is buffered and `messages` is published at most every 0.5 s (and from the 1 Hz tick). Before, a flood
    published it on every batch. `reset()` flushes the buffer first (review R3-2), so a replay's last warnings
    are never spoken as if they came from the next link (BUG-025).
- `SpeechAlerts` speaks every new warning in a batch (at most 3), not only the newest.
- `MapCanvas.updateUIView` caches what it last drew (vehicle key, home, trail count + last point, traffic). An
  unchanged update does no MapKit work, and a full 3000-point trail now keeps redrawing while it scrolls.

Stale names in the Rover tuning list: `WP_OVERSHOOT` and `TURN_MAX_G` removed (not in Rover 4.7.3; `ATC_TURN_MAX_G` is the
current name). `tools/audit_params.py`: 0 names in no firmware.

Reviews: `testing/REVIEW_R3_1.md` (APPROVED; its optional notes 1–2 were applied here) and `testing/REVIEW_R3_2.md`
(1 required change, the `reset()` flush: applied). Proof still needed on the Mac:
unit tests, harness `run.py -j 4 all`, `catalyst.sh build` + `uitest`, and `catalyst.sh perf
BreakTestUITests2/test_perf_highRateAndFlood` (target < 15 %; round 2 was 26 % / 32 % per phase).

## GUI round 1 (branch `gui_phase1_2`, 2026-11-28): gui.md phases 1–2, written on Windows, NOT compiled yet

These are new features, not bug fixes; the spec is `gui.md` and the mockup is `prototype/ipad-gcs-ui.html`.
- **Pilot level:** `App/Vehicle/PilotSettings.swift` holds Novice/Pro and the beginner cap (30 m / 5 m/s, takeoff 3/5/10 m).
- **Fly screen:**
  - `LeftSetpointOverlay` (speed + altitude / Sub depth):
    - DO_CHANGE_SPEED;
    - the guided altitude goes through `guidedGoTo`;
    - Sub depth = SET_POSITION_TARGET_GLOBAL_INT with mask 4088, GUIDED only.
  - `AutoTuneBanner` (real STATUSTEXT only, discard = LOITER).
  - `NoviceCoachBar` (sends nothing).
  - The cap is also applied in ActionsView and to the fly-here altitude.
- **Top bar:** mode / armed / pre-arm pills (the pre-arm pill opens Setup through `AppNavigation`), a 5th Novice screen,
  the Novice/Pro menu and the theme. Params is locked in Novice and has category chips. Connect has the ESP32/SITL hints
  and the ELRS bench note. The HUD shows Sub depth negative.
- **Setup:**
  - The armed write-lock (gui.md §5.1) is an environment value plus `.writeLocked()` on write controls, so pages still
    scroll. The Servo output page is locked too.
  - `ParameterStore.setMany(_:reason:)` saves an `auto-*.param` snapshot first; the newest 20 are kept.
  - New pages: Backups & diff, Field CLI (local; `set` validated and refused when armed), Rates & expo,
    Motor direction (props-removed + disarmed gate).
- **Novice Academy:**
  - Tabs: anatomy, horizon tester, modes, quiz, AutoTune & AI report, Build & PIDs.
  - `MAVLinkKit/InitialTune.swift` implements MP `ConfigInitialParams.cs`, with 8 tests; the spot values were verified in
    Python.
  - `AgentReportExporter` writes `agent-drone-check-*.md`.

Review: `testing/REVIEW_GUI_1.md` (2 required changes plus 1 from the re-check: all applied). Proof still needed on the Mac:
`testing/GUI_ROUND1_MAC_CHECKS.md`.

## Possum Pilot rebrand + GUI round 2 hardening (branch `gui_phase1_2`, 2026-11-30): written on Windows, NOT compiled yet

- **Rebrand to Possum Pilot (`PossumPilot`):**
  - Renamed XcodeGen project/target/scheme/product/bundle ID (`project.yml`, `testing/sim/project.yml`, `testing/sim/project-catalyst.yml`, `scripts/package_ipa.sh`, `scripts/sim_screenshots.sh`, `testing/sim/sim.sh`, `testing/sim/catalyst.sh`, `.github/workflows/build-sideloadly-ipa.yml`) to `PossumPilot` / `io.github.possumpilot.app` and IPA `PossumPilot-iPad-Sideloadly.ipa`.
  - Updated `Config/Info.plist` (`CFBundleDisplayName = Possum Pilot`, local network & BLE usage strings), renamed `App/MissionPlannerPadApp.swift` → `App/PossumPilotApp.swift`, and updated all user-facing strings, Files paths (`Files › Possum Pilot › ...`), prototype (`prototype/ipad-gcs-ui.html`, `prototype/fetch_tiles.py`), and docs (`README.md`, `gui.md`, `TESTING.md`, `TESTING_SIMULATOR.md`).
- **GUI round 2 & prototype parity fixes:**
  - `VehicleModel` + `FlyDrawer`: monotonic `messageSequence` incremented in `flushMessages` (keeps 2 Hz BUG-037 throttle) so `MessagesBadge` continues counting past `maxMessages` (300).
  - `CommandCenter` + `FlyDock`: monotonic `lastResultSeq` so `FlyResultToast` fires on repeated identical strings; auto-dismiss `FlyConfirmBar` / `FlyTakeoffBar` on heartbeat loss; two-step VoiceOver `.accessibilityAdjustableAction`.
  - `LeftSetpointOverlay`: synced `speed` / `altitude` with `@AppStorage("actions.speed")` / `actions.alt`, matched Novice header `"Speed & Alt (30m Cap)"`, and capped card body in a `ViewThatFits` + `ScrollView` (`maxHeight: 250`) to prevent colliding with `HUDCard` on 11"/10.9" iPads.
  - `ParamEditViews` + `ParametersView`: armed write-lock banner & disabled write buttons while armed; renamed `"Link"` chip to `"ELRS / SR6"`; added `"Back to Novice Academy"` button on Novice lock shield.
  - `TelemetryHistory`: always records core diagnostic series (`roll`, `pitch`, `alt`, `batv`, `bati`) so `AgentReportExporter` always has flight stats.
  - `PlanView` (`onDelete` clears `selected`), `NoviceAcademyView` (`AutoTuneTab` Copter-only guard), `SetupRatesPage` (`0...1080` step `2.5` clamped `>= 1` on write so `360`/`202.5` are reachable), `HUDCard` (`.receive(on: RunLoop.main)`), `RootView` (theme passed to `DiagnosticsView`), and UITests (`BreakTestUITests2` `openMenu("map.menu")`, `BreakTestUITests` `status.link` value check).
  - `scripts/sim_screenshots.sh`: added shots `24-novice-academy` through `28-setup-motordir`.

Proof still needed on the Mac: `testing/GUI_ROUND1_MAC_CHECKS.md` + `testing/sim/catalyst.sh build && uitest && perf`.

## Production round (2026-12-01/02, branch `prod_fixes`): PRs #3/#4 merged, then fixes

Inputs: `testing/REVIEW_PROD_1.md` (P-01…P-13), `testing/SIM_FINDINGS.md` (SIM-1…SIM-10, iPad Pro 13" simulator),
`testing/NEW_CODE_TESTS.md` (NT-01…NT-09, independent edge-case tests), `docs/APP_REVIEW_AUDIT.md` (AR-02).

| Item | Change | Proof |
|---|---|---|
| P-01 | Setpoint card clamps to the Novice cap at send time and writes back over-cap values | UI `test_P01_*` ×5, harness `nc_setpoint_messages` |
| P-02/P-03 | 4G mavlink-router template firewalled to the VPN, UDP server endpoint, VPN-only footer, public-host warning | probe `nc_host_heuristic` |
| P-04 | 4G: TCP keepalive + restart after 8 s without heartbeat (≤ 1 per 10 s, 4G only) | `nc_4g_stall`, `nc_4g_stall_silent`, `nc_4g_udp_stall`, `nc_tcp_no_stall_restart` |
| P-05 | `RateCurve` (ArduPilot `input_expo`) for the Rates page | unit tests |
| P-06/NT-05 | InitialTune ACCEL_*_MAX clamped; rows outside metadata range shown amber (FLTD/FLTT for 3–3.5", MOT_BAT_VOLT for 1S/≥13S remain amber-only) | unit, probe `nc_initial_tune_ranges` |
| P-07, NT-02, NT-06 | Restore never writes SYSID/DEV_ID/INS*_ID/COMPASS_PRIOn_ID/STAT_*/read-only; snapshot META + vehicle mismatch warning | `nc_restore_filter`, `nc_bug_restore_devid_params`, unit `testBUG_NT02/06` |
| P-08 | Field CLI `set` refused in Novice | UI `test_P08_*` |
| P-09 | finite-safe Int/UInt32 conversions on new Setup/Academy pages | `nc_param_nan_setup`, `nc_param_huge_setup`, UI `test_P09_*` |
| P-10 | Apply altitude/depth disabled while the position is stale | UI `test_P10_*` |
| P-11, NT-01 | ParameterStore refuses writes while armed (unless `allowArmed`); a queue started disarmed is cancelled when the vehicle arms | `nc_param_armed_guard`, `nc_bug_param_armed_midqueue`, UI `test_P11_*` |
| P-12, NT-04 | Mission altitude range check on every user edit path (update, insert, circle, file load) | probes `nc_mission_alt`, `nc_bug_mission_alt_other_paths` |
| P-13 | `ParamEntry: Identifiable` moved into MAVLinkKit | build: 0 warnings |
| NT-03 | Rates page: NaN/Inf/huge ACRO rates no longer crash (values taken only when finite and sane) | UI `test_ZZ_NT03_*` (Catalyst) |
| NT-07 | AutoTune banner looks back 3 s, not 30 s (old session's result no longer shown) | UI `test_Z_NT07_*` |
| NT-08 | Field CLI tolerates iOS "double space → period" | UI `test_Z_NT08_*`, probe `nc_cli_parse` |
| NT-09 | known, minor: a field with two decimal marks keeps the last valid value until it is re-formatted on commit | documented |
| SIM-1…6, 8 | layout/contrast fixes (setpoint card, dock contrast, Maps attribution, Params action column, Plan buttons, HUD text, Pre-Arm pill) | iPad simulator, `testing/SIM_FINDINGS.md` |
| SIM-9 | "Modifying state during view update" (every launch): map region callback deferred | sim runtime-issue log: 2 → 0 |
| SIM-10 | Locale-tolerant decimal input for all 14 numeric fields ("1.64" was read as 164 with a "." grouping locale) | sim, UI `test_SIM10_*` |
| AR-02 | **Demo mode**: "Try the demo" on the Connect sheet replays a bundled ArduPilot SITL flight (`App/Resources/Demo/demo-flight.tlog`, recorded with `run.py sitl_auto`, trimmed to start 8 s before arming, parameters/mission/home kept) in a loop with an orange DEMO badge. It is a replay: `ReplayTransport.send` is a no-op, nothing reaches any network or Bluetooth device | iPad simulator |
| Tests | `fence_breach` scenario updated for P-11 (refusal is correct, then `allowArmed`); D6/F5/Z6 UI tests adapted to the new layout | harness 105/105 |

## Final audit (testing/FINAL_AUDIT.md): fixes

| Item | Change | Proof |
|---|---|---|
| FA-02 | Demo/replay: CommandCenter, ParameterStore, MissionStore and CalibrationStore refuse user commands/writes with "Demo / replay: commands are not sent to any vehicle." (no auto-backups); Fly dock and setpoint card disabled while replaying | builds, harness 106/106, UI suite |
| FA-03 | About & legal: placeholder text replaced by the final privacy summary (hosted policy URL still to add before release) | build |
| FA-04 | FENCE_TYPE, bitmask rows, SERVOn_FUNCTION and downloaded bit keys use finite-safe conversions (no trap on NaN/Inf/huge) | build, harness |
| FA-05 | All `MP*` UI-automation hooks read through `LaunchHook`, which returns nothing in Release builds | Release build |
| FA-06 | Demo loop flag set before the replay transport starts (no cross-queue race) | build |
| FA-07 | RateCurve header no longer points at GPL source; clean-room log notes own code + remaining dev tooling | docs |
| FA-01 | open, user decision: build with the Xcode 26.x SDK (full screen honoured) or support resizable windows (iPadOS 27) | docs/APP_STORE_READINESS.md 3.7 |
| FA-08 | open, minor (NT-09) | documented |
| FA-09 | open, info: tell sideload testers that Esri/OSM offline areas are removed on upgrade (licensing) | release notes |
| G11 (UI suite) | Field CLI refuses `set` when no parameter descriptions are installed (LIC-03 removed the bundled ranges; a typo like 5000 would otherwise be written) | UI `test_G11_cliWeirdInput` PASS |
| C4 (UI suite) | test adapted to LIC-03: without downloaded descriptions it checks the "Download parameter descriptions" prompt | UI `test_C4_*` PASS |

**Catalyst UI suite (automation approved, 2026-12-02 11:20):** 64 tests; after the G11/C4 fixes the remaining failures are
ADS-B labels and B4 ESC rows (known XCUITest limits), F5 (scroll hit-point in the longer Link sheet), D6 (props switch lookup on
Catalyst) and Z6 (alert not exposed on Catalyst): the app behaviour behind D6/Z6/F5 was verified by hand in the iPad simulator.
NT-09 remains a known minor bug (its test documents it). 0 "Modifying state during view update" warnings across the run.

## FA-01 resizable windows (App Store readiness 3.7)

| Item | Change | Proof |
|---|---|---|
| FA-01 | `UIRequiresFullScreen` removed from `Config/Info.plist` (shared by `project.yml`, `testing/sim/project.yml`, `project-catalyst.yml`); iPad orientations are now all four. `UIWindowScene.sizeRestrictions?.minimumSize` = 700 x 600 pt, applied from RootView (`WindowSizeRestrictor`). New `App/UI/AdaptiveLayout.swift`: RootView measures the window and publishes `\.gcsWindow` (`isNarrow` < 1000, `isCompact` < 900, `isTight` < 780, `isShort` height < 700, `isTooSmall` < 480 x 400 shows a "Window too small" cover). Top bar: 4 variants (regular, compact, tight = icon-only nav pills / no telemetry strip / voice switch in the pilot menu, then a sideways scroll). Fly: HUD pill and setpoint pill by default below 1000 pt (own key `fly.hudHiddenNarrow`, so the full-screen choice is kept), 96 pt dock with smaller labels, bottom-stack reserves follow the HUD/dock, confirm and takeoff bars shrink (`maxWidth: 430`), short windows: dock at the bottom, HUD card without tiles, shorter drawer and setpoint card. FlyBanners uses the same HUD key so NO HEARTBEAT still shows when the HUD is a pill. Plan card 296 pt below 900 pt with Hide/Show (starts hidden below 780). Setup rail icon-only below 900. Params group list becomes a Group menu, toolbar buttons icon-only. Accessibility ids and labels unchanged | NOT compiled (Windows). Needs the Mac checks listed in `docs/APP_STORE_READINESS.md` 3.7 |

## Review of PR #11 (2026-12-22, `testing/REVIEW_PR11.md`)

| Item | Fix | Test |
|---|---|---|
| R1 | Motor direction: Props In / Props Out presets removed (yaw inverted, per-motor corrections lost) | - |
| R2 | OSD_TYPE codes corrected to ArduPilot 4.7.3 | `nc_param_staging` |
| R3 | OSD, VTX, 3D alignment and Easy Configuration send only parameters that were received and changed by the user | `nc_param_staging` |
| R4 | FAA `TYPE_CODE` P / R / D zones are red, matched as whole codes | `ConditionsAndAirspaceTests` |
| R5 | Zone de-duplication includes the geometry | `ConditionsAndAirspaceTests` |
| R6 | Explicit airspace coverage state, FAA and OpenAIP paging; "No zones found" only after a complete, fresh search | `ConditionsAndAirspaceTests` |
| R7 | Flight Conditions: UNKNOWN on missing, old or non-covering data; gusts evaluated; Open-Meteo hour covering now | `ConditionsAndAirspaceTests` |
| R8 | NT-09 / FA-08 fixed for Float-backed fields too; text is not rewritten while typing | `nc_decimal_draft`, UI `test_Z_NT09` |
| R9 | Fly here, Takeoff, Change speed / altitude, fence, battery and heading buttons are disabled while their field is empty or invalid | `nc_decimal_draft` |
| R10 | Easy Configuration supports `RTL_ALT_M` / `RTL_ALT` and `ARMING_SKIPCHK` / `ARMING_CHECK` | `nc_setup_version_names` |
| R11 | Privacy answers list the weather and airspace providers; the Flight Conditions UI test needs a real result | UI |
| NFZ-LP | Fly map long press no longer lost to MapKit's own gestures (5 of 24 missed before, 0 of 36 after) | UI `test_flyMap_longPress_isReliable` |
| CR-APP-1 check 5 | New scenario `reconnect_udp`: UDP 14550 connect/disconnect x5, no socket left open | `reconnect_udp` |

Open: Rates & expo needs `ANGLE_MAX`, which ArduCopter 4.7 renamed to `ATC_ANGLE_MAX` (already so before this PR). Fixed below.

## ArduCopter 4.7 parameter names (branch `fix_47_names`, 2026-12-23)

ArduCopter 4.7 renamed parameters and moved them from centi-units to deg, m and m/s. Names and units were checked against
4.7.3: all 14 new names are in the parameter list of a 4.7.3 SITL. Older firmware keeps its names and units.

| Where | Change | Proof |
|---|---|---|
| Rates & expo | The page was hidden on 4.7. It uses `ATC_ANGLE_MAX` (deg) or `ANGLE_MAX` (cdeg), and still opens without either. The "ArduPilot defaults" preset had 45 deg; the default is 30. | `CopterParamNamesTests`, UI `test_names47_ratesPageWritesDegrees`, `test_names46_ratesPageWritesCentidegrees` |
| Tuning | 14 missing rows are back on 4.7 (acceleration limits, lean angle, pilot, waypoint, loiter, RTL and land speeds, waypoint radius). The unit is shown even without downloaded documentation. | `testTuningPageListsBothVariantsOnce`, UI `test_names47_tuningPageShowsNewRowsWithUnits` |
| Build & PIDs | The acceleration limits are suggested as `ATC_ACC_*_MAX` in deg/s/s on 4.7. | `testInitialTuneOn47*` |
| Backups | The drone ID is `MAV_SYSID` on 4.7: it is saved in the snapshot header, compared before a restore and never written by one. Before, a restore could change it. | `testRestorableFilterTable`, `testSystemIDUnderEitherName`, scenario `nc_restore_filter_47` |
| Parameters › Load file | The system ID, device ids and counters are listed but not ticked; before, everything was ticked. | compile only |
| ROV setup | `WP_SPD_DN` (m/s) is listed next to `WPNAV_SPEED_DN` (cm/s). | compile only |
| UI tests Z6, D6 | Test fault, not an app bug: an earlier test left the fake drone armed, so Setup was locked. Every test now starts with `reset` (disarmed, on the ground, full battery). The BUG-018 confirmation itself was already there. | UI `test_Z6_*`, `test_D6_*` |
| Fake drone | Fault `names_47` switches to the 4.7 names and units. | the UI tests above |
| Rates page placeholder, review of #15 | A lean angle that arrived after the page opened, or a broken value (NaN, 1e20), was offered as a change to the 30 deg placeholder and written with the rest. Values now count only when read from the vehicle or set by the user; others show "not read". Presets leave out the angle when the vehicle has no such parameter. | `test_rates_lateLeanAngleIsNotReplacedByPlaceholder`, NT-03 NaN test extended. |
Open: Rates & expo needs `ANGLE_MAX`, which ArduCopter 4.7 renamed to `ATC_ANGLE_MAX` (already so before this PR).

## No-fly zone warnings (branch `nfz_warnings`)

Warnings only, never blocks; red and amber zones; horizontal containment only (zone limits are shown as text).

| Where | Change | Proof |
|---|---|---|
| MAVLinkKit | `AirspaceConflicts.swift`: points inside and legs crossing zones (polygons, circles, antimeridian), mission path (home leg, RTL return, ROI/DO_ items skipped), ground-track look-ahead (30 s / 100 m), 30 s speech repeat limit, 3 s exit delay. | `AirspaceConflictsTests` |
| Plan | Banner and row marks; "not fully checked" when coverage is unknown (NFZ display on); Write asks first on a red conflict. | UI `test_planBanner_missionInZone_andWriteAsks` |
| Fly | Banner + speech inside a zone, "red zone ahead"; independent of the overlay switch; none on a stale position. "Fly here" asks first. | UI `test_flyBanner_*`, `test_flyHere_intoRedZone_asksFirst` |
| Review: mission path | LOITER_TURNS circle flown (outward ring); active DO_JUMP adds its leg; takeoff positions ignored. | `test{LoiterTurnsCircleIsFlown,DoJumpLeg,TakeoffPositionIsIgnored}` |
| Review: warnings | "Not fully checked" also with the overlay off after a search; amber rows read "caution"; a lost position keeps "Last known position was inside"; speech muted on entry is said later. | `testPresence*` |
| Review: OpenAir | DA/DB arcs were skipped (zones too small): now sampled every 5 degrees, `V D=` direction; unreadable outline lines mark the file partial. | `testOpenAir*` |

## Offline areas save their no-fly zones (branch `nfz_offline`)

Not compiled or run yet (written on Windows).

| Where | Change | Proof |
|---|---|---|
| MAVLinkKit | `AirspaceSaved.swift`: saved areas, lossy decoding that reports losses, backup before overwriting a damaged file, refresh and limit rules, merge and coverage over all sources. `TileMath.swift`: tile plan and count. | `AirspaceSavedTests` |
| Offline maps | Radius 1 to 100 km for tiles and zones; "Include no-fly zones"; "Save no-fly zones only" (works with Apple maps); per-area zone count, source, date, stale and incomplete marks, Update, delete. Replacing a name elsewhere and deleting ask first. Far above the tile cap the tile count is estimated. | UI `test_offlineArea_*` |
| Zones | Saved in `airspace/saved/areas.json` (max 20 areas, 5000 zones each, 20,000 in total). Saved areas of every source always draw and warn; Update uses the area's own source; attribution names all sources. A damaged file is kept as `areas.corrupt-<time>.json` and a warning stays until dismissed. "Clear" on Conditions drops the live search only. | `AirspaceSavedTests`, UI `test_offlineArea_zonesSurviveRelaunch` |

## Ground hazards from OpenStreetMap (branch `ground_hazards`)

| Where | Change | Proof |
|---|---|---|
| MAVLinkKit | `GroundHazards.swift`: Overpass query and reader, kinds, near / passed-by checks, saved areas with limits (20 areas, 30,000 hazards), "not checked" reasons. | `GroundHazardsTests` |
| Fly, Plan | *Hazards* switch with search; yellow lines and areas; tap for details; credit on the map; `?` when the place was not fully loaded. | UI `test_hazards_flyMap_switchTapAndCredit`, `test_hazards_failedSearch_isNotCalledChecked` |
| Plan | Caution when the mission crosses or passes close to a hazard (power line 30 m, masts 50 m). Never blocks; height is not checked. | UI `test_hazards_offlineArea_survivesRelaunch_andPlanWarns` |
| Offline maps | Hazards saved with an area (up to 15 km), updated and deleted with it. | same UI test |
| Fly map | + and - work while Follow is on: heading updates used to cancel the zoom (older bug, found here). | UI `test_flyMap_zoomButtonsWorkWhileFollowing` |
| Menus (BUG-040) | An open menu or menu picker was rebuilt about once a second while connected and could lose the tap (3 of 10 in the test). `Steady` keeps it still until its own content changes: map layers, Plan file/frame/command, HUD tiles, graph series, pilot menu, replay speed, mode picker, Setup pickers. | UI `test_menus_everyTapCountsWhileTelemetryIsLive`: 3 of 10 lost before, 0 of 10 after |
| Hazards and zones, review of #16 | Plan checked only the waypoints for missing data, so a leg over ground that no download covers showed no caution. It now samples the legs. Zones and hazards stay above a custom tile layer; the map-point card says when hazards are not checked; a lost hazards file keeps warning; an area that would move always asks first; `Steady` keys on the two parameter pickers hold the option texts. | 169/169 unit tests (`testLegBetweenTwoAreasIsNotCovered`, `testPathSamples`). The tile order, card text and same-name question are read, not tested. |
| Menus, root cause (BUG-040) | Open menus were still refreshed 1 to 2 times a second everywhere, because `PossumPilotApp` and `RootView` watched `LinkManager`, whose byte counters change every second: the whole app got its shared objects again. Neither watches it now. A menu held open for 15 s: 16 to 30 refreshes before, 0 after. Taps lost on Flight modes before: about 10 of 140. | `test_steadyPicker_flightModeWritesTheChosenPosition` (30 taps); refreshes counted with a temporary log of `updateVisibleMenu` |
| Number fields (BUG-041) | Typing 100 m for takeoff could end as 10 or 11 m on a slow device: the late report of an earlier key ("1") was taken for an outside change and put back into the field. Reports that no longer match the stored value are ignored, and once typing pauses the field always shows the stored value, which is what gets sent. | Before: 2 of 5 runs of `test_P01_capTakeoffTyped100` wrong; harness "BUG-041" checks |
| Neighbour button (BUG-042) | **Safety.** On the iPad mini simulator (iOS 26.5) a tap in the middle of a speed, altitude or depth preset selected the next one: 25 m gave 50 m, 50 m gave 100 m, -5 m gave -15 m, every time. The wrong value was shown, and sent only after *Apply*. The buttons had no tap area of their own (`contentShape`); with one, every tap is right. All `.plain` buttons and the shared button styles have it now. | UI `test_setpointPresets_selectTheirOwnValue` (copter, rover, sub: every preset, + and -), `test_G7_subDepthMessageOnTheWire` |
| Number fields, Return (BUG-043) | Found on the iPad 10: "1.64" typed fast and confirmed with Return was sent as 1. Return was handled before the last keys, and the field then took the value of the first key. Return (and leaving the field) now writes the text on screen; a value set elsewhere in the meantime, such as a preset, still wins. | harness `probe:nc_decimal_draft`, UI `test_SIM10_decimalInputSpeedField` |
| Camera window with the keyboard open (BUG-044) | Found on the 13-inch iPad: a camera the drone announces adds rows to the camera window, which pushed the address field and Connect behind the keyboard. Connect now sits in the bar at the bottom next to the status, Return connects, and the field being typed in scrolls into view. A saved camera login is no longer sent when only the address is changed to another host. | UI `test_addCamera_fromTheFlightDisplay`, `test_problems_areNamed` |
| Field CLI output | With the keyboard open an iPad mini showed about one line of output, and on the iPad mini and iPad 10 the list stopped following the newest answer. On small screens the title and quick buttons now make room while the keyboard is open, and the list scrolls to a marker below the last line. | UI `test_G11_cliWeirdInput` (each answer must be in view) |
| 4G address warning | The warning row was added and removed at every key, so it flickered while typing a good address. It now appears once typing pauses for 0.6 s. (The minute-long waits in this test come from the iOS 26 simulator: the app is idle and redraws nothing; the test now types less.) | `test_P02_connect4GHostWarning` |
| UI tests on Mac Catalyst | Close the macOS restart message that covers the app, find menus and slider values the way the Mac reports them, skip the iPad-only tests (no-fly zones, menu taps). |
| UI tests: leftover no-fly zones | On the iPad mini `test_E3_E4_planEditWriteRead` found the test zone of an earlier session still selected, so the app asked "Mission enters a red no-fly zone" before writing (correct) and the test never answered. The other suites now start with the default airspace source and no saved zones. No app change. | `test_E3_E4_planEditWriteRead` |
| UI tests: rows outside the list | Final run on `main`: the hazard test did not see the "Saved" line when it came up below the edge of the window, and on the Mac the ESC test swiped past its rows both ways. Both scroll to their rows now. No app change. | `test_hazards_offlineArea_survivesRelaunch_andPlanWarns`, `test_B4_escTelemetryInStatus` |
| Mission transfer on a very bad link (`lossy_link`) | At 30% loss in each direction about one transfer in ten ended with "No answer from vehicle": six tries of a step were not enough, and ArduPilot drops an upload after 8 s without a new item. Now 15 retries on every link, and up to three new starts when the vehicle answers ERROR because it dropped the upload. `MissionTests` (3 new, run with 3000 seeds each: one transfer gave up), `lossy_link` 40 of 40. | `MissionProtocol.swift` |
| Simulated drone: accelerometer calibration | It sent the result once; ArduPilot repeats it every second. On a lossy link the result could get lost and `accel_cal_lossy_retap` failed. Test tool only, the app is unchanged. 10 of 10 repeats passed. | `testing/fake_drone/fake_drone.py` |
| New: ExpressLRS as the backup of 4G | `LinkFailover` decides (pure logic, 9 tests), `LinkManager` keeps both links open. 4 s without a heartbeat, or two unanswered tries of a command: everything goes over ExpressLRS; back after 10 steady seconds. A reconnect drops the old connection hard (`forceCancel`), so a command waiting in a dead TCP connection does not reach the vehicle after a newer one; what the mobile network itself already took over can still arrive late. Scenarios `nc_backup_*`, `BreakTestUITestsBackup`. Not tried with a real modem and backpack. | `LinkFailover.swift`, `LinkManager.swift`, `NetworkTransports.swift`, `ConnectView.swift`, `RootView.swift` |
| ARMED pill | The pulse animation also ran, invisible, while disarmed and kept the screen redrawing. It exists only while armed now. | code |
| Camera feed | Camera picture behind the horizon (user request 2026-12-23): `VideoStream.swift` (RTSP, RTP, H.264/H.265, MJPEG), `App/Video/*`, `CameraViews.swift` | New: unit tests `VideoStreamTests`, UI tests `CameraUITests` against `testing/sim/fake_camera.py`. A picture older than 2 s is taken away and the drawn horizon returns. USB receivers (UVC, iPadOS 17+) not tested: the simulator has no USB |
| Raspberry Pi companion | Camera sheet: *Raspberry Pi on the drone*, one tap, first in the list. `pi_camera.sh`: `LOW=1` for 4G, no services besides RTSP. Router config without an unknown key, camera port in the firewall lines. Takeoff panel: "Set GUIDED" no longer broken into three lines; Fly panels keep their buttons' accessibility names | `PiLinkUITests` over a stand-in Pi (Debian 13 VM, real mavlink-router, real script, ArduCopter SITL on its serial port): connect as 4G, camera, arm, takeoff, weak link, outage, recovery: passed with both picture sizes 2026-12-24. Not tried on a real Pi |

No server is built in since 2026-12-27 (`overpass-api.de` does not allow commercial apps): the user enters one in Setup >
Conditions & NFZ. UI `test_hazards_noServer_saysSo`.

## Fixes from the independent audits of 2026-12-27 (branch `audit_fixes_2026-12-27`)

Findings: `testing/AUDIT_2026-12-27_CODE.md` (CA-xx) and `docs/AUDIT_2026-12-27_RELEASE.md` (RA-xx).

| Finding | Change | Proof |
|---|---|---|
| CA-01 late commands | **Safety.** On a stalled TCP link an ARM reported as "no answer from vehicle" reached the vehicle up to a minute later. A link that is not ready takes no data, "no answer" drops a silent TCP connection with everything in it, and the stall watchdog also covers plain TCP (after a first heartbeat). | `nc_tcp_late_command`, `_early`, `nc_4g_late_command`, `nc_tcp_stall`, `nc_tcp_quiet_port` |
| CA-03 false "Vehicle accepted" | An upload ends only after the vehicle asked for the last item, and only with an ACK for this ground station. "Fly here" and altitude changes are refused during a transfer, before any mode change. | `AuditFixTests`, `nc_mission_guided_mix` |
| CA-04 backup of another vehicle | **Safety.** Both links are asked for the board's unique ID (`AUTOPILOT_VERSION`); while one is unknown, armed state and mode have to agree. A backup that leads to another vehicle is never used; without an ID the app says "not verified". Warning beside the switch. | `AuditFixTests`, `nc_backup_other`, `nc_backup_other_no_id`, `nc_backup_no_id` |
| CA-05 GO without gusts | No gust data, no fog/thunder information, or fog or thunderstorms in the forecast: at best CAUTION. MET Norway is asked for its `complete` forecast, which has gusts in the Nordic countries. The card names what is not checked. | `AuditFixTests` |
| CA-06 OpenAIP types | Type names from the official API specification. Military training areas (25) and military control zones (36) were green; 29 and 33 had wrong names. Unknown or unclassified types are amber, and a harmless class (E to G) no longer hides a military or protected type. | `testEveryOpenAIPTypeWithoutAClass` |
| CA-07, CA-08 weather | The forecast entry of the current hour is used, else UNKNOWN. Open-Meteo answers in m/s, mph, knots, inch or °F are converted; an unknown unit is refused. | `AuditFixTests` |
| CA-09 broken-off upload | Says that the vehicle may hold a mix of the old and the new mission. | `nc_mission_guided_mix` |
| CA-11 silence without data | Small grey notes in Plan (no zones loaded) and Fly (layer in use, but no complete data at the vehicle; Fly still says nothing when the layer was never used: open). | build only; not seen on a screen |
| CA-12 switches | Off and on again keeps the vehicle's own value (`FS_THR_ENABLE` 3). The write dialog lists old and new values. | `probe:nc_param_staging`; dialog: build only |
| CA-13, CA-14, CA-15 zone files | An unreadable circle centre no longer reuses the old one; dropped corners are counted; long lines and thousands of equal IDs are fast; 30 MB limit; FAA Class E warns where it starts at the surface. | `AuditFixTests` |
| CA-16 API keys | OpenAIP, airspace and weather keys moved to the Keychain; existing keys are taken over. The key of a custom tile server was not moved and stays in the settings. | build only |

CA-02: no built-in hazards server since the clean-room round below. Open: CA-10 and CA-17 (plausible, not proven). Reading zone files on the main thread: fixed on 2026-12-28, last section.
README screenshots were not made again: no simulator was allowed in this round. Retaken on 2026-12-28 from the Mac app window
(`scripts/readme_screenshots.sh mac`); the App Store pictures still need the simulator.

## Clean-room screens and licence round of 2026-12-27 (branch `licence_cleanup`)

Bugs of the old code found while the specs were written, all fixed:

| Bug | Change | Proof |
|---|---|---|
| Neighbouring fence polygons | **Safety.** Two polygons of one kind next to each other were written back as a single one, so a fence read from the vehicle changed its shape. They stay apart; unclear or too small ones are refused. | `probe:nc_fence_polygons` |
| Motor test sent twice | **Safety.** With a lost ACK the command was repeated and the motor spun again. It is sent once; "no answer" after 4 s. | `motor_test`, `motor_test_no_ack` |
| Skid-steer rover motor test | Left and Right sent 1 and 2, which move neither side; now 3 and 4 (`AP_MotorsUGV` test order). Positions of tri, coax, single and bicopter frames corrected. | spec against ArduPilot 4.7.3 source; not run on a vehicle |
| Default and survey altitude | Not range-checked when points were added. | `probe:nc_bug_mission_alt_other_paths` |
| "Fly to this waypoint now" | Sent at once, even if the vehicle held another mission. Asks first and says so. | review |
| Unsent edits | Read and Load replaced them without a question. | `probe:nc_fence_polygons` (store part) |
| Servo page | Throttle, rotor, boost and motors 13 to 32 could be moved. | review |
| Bit switches | Two quick changes on a slow link lost the first. | review |
| ARM over *Hazards* | In a 700 x 600 window (PR #7). | `WindowSizeUITests` |

**Known, not fixed: memory grows about 3 MB a minute while the flight display is drawn** (30-minute Mac session: 312 to 446 MB, CPU 12 %). The old and the new
display do the same. `heap` and `malloc_history` show timers and buffers that Apple's RenderBox (SwiftUI `Canvas`) creates about 7 times a second and does not release:
233 to 463 in 40 s with the display open, none with it hidden or on another screen. Seen on macOS only. To do: measure on an iPad (Xcode, Memory gauge, 30 minutes). If
it happens there too, draw `HUDView` with Core Graphics in a `UIView` instead of `Canvas`.

## Version 1.0.0 (branch `appstore_1_0`, 2026-12-28)

| Area | Change | Verified by |
|---|---|---|
| Large no-fly zone files | Reading, sorting, merging, indexing and saving run in the background, also at launch. Zones and the record of what was checked change in one step; the latest search, import or Clear wins. | 5,000 zones (23 MB) on the iPad 10 simulator, Release build: longest pause of the screen 6.9 and 7.4 s before, 0.2 s after. The launch pause was not captured. `testReadFileTellsGeoJSONFromOpenAir`, `BreakTestUITestsNFZ` |
| Until the saved zones are read | "Fly here" and Write ask "No-fly zones not checked yet"; offline areas cannot be saved, updated or deleted. | `test_zonesStillLoading_flyHereAsks` |
| Fly screen | "Airspace not checked: no zones loaded" while no-fly zones were never switched on (vehicle connected). | `test_flyMap_neverSwitchedOn_saysNotChecked` |
| Version | 1.0.0 | |
| Fly panels | They took the full height and width although Quick was a third empty. Each is now as tall as its content (at most 285 pt, Control 420) and at most 560 pt wide; Quick has three columns and is 400 pt wide. | screen tests, pictures on the iPad 10 simulator |
| Control panel (Rover, Sub) | Covered the vehicle and half the map. Switches side by side, bars in two columns, buttons in one row; with on-screen sticks the values stand between them (sticks 120 pt instead of 150). | `test_SR5_roverControlTab`, pictures |
| Plan card | It always filled the height. Now only as tall as its list (Survey and Circle: full height); wide enough for "Mission" on an upright iPad. | pictures of all map screens on iPad 10, mini and Pro 13" |
| Replay on an iPad mini | The bar pushed the flight display over the speed card and ARM over the map tools. The bar's height now counts for the compact layout. | pictures |
| Speed & Altitude card | Its last line was cut off on the Pro 13"; it may be 360 pt tall now. | pictures |
| Map credits on Fly | They move above the hazard and map point cards (ODbL text must stay readable). | pictures |
| Panel buttons, upright iPad | "Graph" was hidden at the end of a scrolling row; the buttons move closer together first. | pictures |
| Zone file import | The newest search, Clear or import wins. | review |
| "Fly to this waypoint now" | Its question names red zones at the waypoint or on the way. | `test_planBanner_missionInZone_andWriteAsks` |

Review: `testing/REVIEW_appstore_1_0.md`.

Test run of 2026-12-28/29 (app code of `2f31b3b`): unit 233/233, harness 129/129, SITL 21/21; screen tests 106/106 on each of the
iPad (10th generation), iPad mini (A17 Pro) and iPad Pro 13-inch (M5) simulators; Mac Catalyst 80 passed, 33 skipped (iPad only), 0 failed.
First try on the iPad 10: 16 failed because of the test setup (no `catalyst_drone.log` link, map too close for the traffic test); corrected and
repeated. The simulator hung once and that class was run again from the start.

Thread Sanitizer (`2f31b3b`): 13 of 13 link scenarios passed, 0 races.

Test run of 2026-12-29/30 with the smaller panels (app code of `af8ac7d`): unit 233/233. Screen tests: iPad (10th generation) 105 passed, 1 skipped;
iPad mini 46/46; iPad Pro 13-inch 46/46; Mac Catalyst (window sizes and `BreakTestUITests2`, `3`) 43 passed. Three of them failed at first because of the tests:
one scrolled the wrong list; two clicked *Write* or *Read* while the Plan card was still growing and hit the row above. Corrected and repeated.
The harness and SITL runs were not repeated: none of the files they compile changed after `2f31b3b`.

**First run on a real iPad** (2026-12-30, iPad 10th generation, iPadOS 27.2.1, build 202612300907 of `af8ac7d`, driven over USB with pymobiledevice3;
the vehicle was `testing/fake_drone` over TCP on Wi-Fi):

| Check | Result |
|---|---|
| All seven Fly panels, Plan, Setup, Params (landscape); Fly, Actions, Plan (upright) | layout as in the simulator |
| 400 parameters; a mission of 4 waypoints written, cleared and read back | the same waypoints came back |
| Arm (slider), Guided, takeoff to 5 m, Land | accepted; the simulated copter landed and disarmed |
| Memory, 30 minutes on Fly with live data | 184 MB at the start, 222 to 226 MB from minute 6 to the end; CPU 11 to 27 % |
| Screen lock | stayed on for the 30 minutes with *Keep screen awake* |
| Crash reports | none |

So the memory growth of the Mac app described above does not happen on this iPad (`HUDView` can stay a `Canvas`). Not tested on the real iPad: Split View and Stage Manager,
ExpressLRS, 4G, the camera, a real vehicle.

**Last fixes before the merge** (`c8a4fbf`, 2026-12-30):

| Found | Fix | Check |
|---|---|---|
| An open Fly panel wider than Quick covered part of the Apple Maps logo and its "Legal" link | Panels start 108 pt further right (`FlyMetrics.mapLogoWidth`) unless the window is narrow | `test_mapLogoStaysFreeOfPanels` |
| In a narrow window the 120 pt sticks could make the Control panel cover ARM and RTL (review) | The sticks go below the values and shrink to 90, 60 or 40 pt when there is no room | `test_controlPanelStaysOffTheDock` |
| A second, unreadable zone file cancelled the import of the first (review) | One import at a time; the button is off while a file is read | code review |

Both new tests passed at first although they measured only the panel's title; corrected to measure the panel's edges. The logo test then failed by 3 pt
and the width went from 100 to 108 pt.

Test run of 2026-12-30 (app code of `c8a4fbf`): iPad (10th generation), whole suite: 106 passed, 1 failed, 2 skipped (they need the Pi or take the README
pictures). The logo test also passed on the iPad mini and iPad Pro 13-inch; Mac Catalyst window, Control and logo tests 10/10. The unit, harness and SITL
runs were not repeated: none of the files they compile changed.
The failure was `test_B4_escTelemetryInStatus`: its swipes jumped past the ESC rows in the smaller Status panel. With slow drags the rows are found and it
passed on the same simulator.

## First real vehicle, own risk (branch `own_risk`, 2026-12-30)

Build 202612301555 on the iPad (10th generation) with the owner's real copter (MicoAir743v2, disarmed, on the bench): live attitude, battery and compass,
1257 parameters. The controller's own Bluetooth answers a Windows PC as classic Bluetooth (SPP) only; no low-energy signal from it was found, so an iPad app cannot
open it. For the test the PC forwarded it over Wi-Fi with a filter that lets only reading requests through; none of the app's messages was blocked, so the app had
sent no command by itself. Writing and flying were not tried.

Then the same copter over **ExpressLRS Wi-Fi straight from the iPad** (propellers off): connected at the first try, ports read from the backpack (iPad port 14551),
1257 parameters in under 30 seconds, then attitude 4 times and heartbeat once a second. One arm command was sent from the screen 13 s after connecting (by hand, not by
the test script); the copter refused it (magnetic field 2848, limit 875; no GPS fix; the fence needs a position) and the app showed the refusal.

Then the same copter on the USB port of a **Raspberry Pi 5 with a ribbon camera** (new `tools/pi_usb_bridge.py`, `tools/pi_bench.sh`), iPad on the home Wi-Fi: telemetry over TCP
(attitude 10 times a second) and the camera live behind the horizon at the same time, with the address the app suggested. The picture's delay was not measured.

| Item | Change | Check |
|---|---|---|
| Own risk and liability | First point of the notice before the first flight (shown once more to everybody), About & legal, store description, support page, README, EULA draft; the notice scrolls in small windows | `test_safetyNoticeSaysOwnRisk` (Mac 700x600 and 1366x1024, iPad mini) |
| Bluetooth list stays empty | The Connect sheet says that classic Bluetooth modules cannot be used on an iPad | text only |
| "STAT_RUNTIME changed to ..." came back on the real copter | No banner for the counters in `STAT_*` | to be compiled |

## Claude access: read-only MCP server (branch `mcp_readonly`, 2026-12-30)

| Item | Change | Proof |
|---|---|---|
| New feature | `App/ClaudeAccess/` (HTTP parser, peer / Host / Origin checks, access code, MCP 2026-07-28 and 2025 revisions, 9 read-only tools, NWListener server, switch) and Setup > Claude access. Off at every launch. `docs/CLAUDE_ACCESS.md`. | harness `probe:mcp_*`, `mcp_tools`, `mcp_readonly` (all tools called; nothing handed to the link, only heartbeats in the .tlog), also under Thread Sanitizer; UI `BreakTestUITestsClaudeAccess`. Simulated drone only; not tried on a real iPad. |

## Switching networks (2026-12-30)

Reported from a real iPad 10: "when you want to switch networks the app stucks". Connect was tapped before the iPad had
joined the ExpressLRS Wi-Fi.

| Item | Change | Proof |
|---|---|---|
| ExpressLRS page read once | The backpack's ports were read only at Connect; a failed read kept the typed port for good. Now the page is read again until the vehicle is heard (every 3 s; every 15 s once it was heard), and only the socket is replaced. | harness `probe:net_elrs_ports` |
| Silent UDP link | ExpressLRS and UDP connect had no silence watchdog, and nothing reacted to a change of network. Now 8 s of silence opens a new socket (at most every 10 s, status text unchanged); a path change does so after 3 s without data. A link that receives is left alone. The backup link too, after 10 s. | harness `probe:net_udp_return` |
| Parameters stopped at 58 of 1257 | Real copter: the link was silent for 30 s during the download, which then gave up for good. A failed download now goes on with the missing ones when the vehicle is heard (at most 3 tries in a row). | `testFailedDownloadGoesOnWithTheMissingOnes`, harness `probe:net_params_resume` |
| Others | UDP listen starts again after a failure; the Connect sheet no longer reads the log folder at every redraw; the camera connection is dropped 1 s after its goodbye. | code review only |

Real iPad with the real copter (2026-12-30, build 202612301900, from the recording): all 1257 parameters 41 s after the
first data; a dropout of 6 s, after which the link came back by itself. Not yet tried: pressing Connect before joining
the drone's Wi-Fi, and a parameter download that is interrupted.

## openAIP by country, public hazard server (branch `next_build`, 2026-12-30)

| Item | Change | Proof |
|---|---|---|
| OpenAIP "HTTP 403" | openAIP removed `pos`/`dist`/`bbox` (openaip/openaip issue 483). The app finds the country codes (Apple reverse geocoding, centre and 8 to 16 points around it), loads them page by page with `country` and keeps the zones near the area; plain texts for 401/403/404/429. | `testOnlyZonesThatCanTouchTheSearchAreaAreKept`, `testCountrySamplePointsCoverTheDiagonals`; real iPad, with centre and four points with the user's key, 2026-12-30: 10 zones within 30 km, search complete |
| Ground hazards "No server set" | Button "Use the public server (overpass-api.de)" while the address is empty. No server is preset. | real iPad, 2026-12-30: button, search and hazards on the Fly map |

Open from `REVIEW_network_zones.md`: check the search circle against country outlines; start the parameter download over
when the vehicle restarted during the silence; retry a UDP listener whose creation fails; a harness test that restarts a
socket on a fixed local port.

Last run before the merge (`b422aed`): 236 of 236 unit tests, 2 of 2 screen tests, 141 of 142 scenarios. `accel_cal_lossy` failed once and
passed 6 of 6 repeats: the bad link (25 % loss) dropped every copy of the start command, and the app said "no answer from the vehicle".

## Review of 1.0.0, legal points and website (branch `legal_and_review_fixes`, 2026-12-30)

| Item | Change | Proof |
|---|---|---|
| Hazards: button for `overpass-api.de` | Removed. The owner decided on 2026-12-27 that the user enters a server, and the rules of this one exclude commercial apps "in pretty much all cases" (OSM wiki). If it is typed in, the page says so. | type check; the card itself was not seen on a screen |
| Parameter download after a restart of the vehicle | It went on with the old numbering when the vehicle came back with another number of parameters, so old values stayed and new ones could be missing. It now starts over. (Finding 2 of `REVIEW_network_zones.md`; a restart with the same number of parameters is not noticed.) | `testResumeStartsOverWhenTheParameterCountChanged`, fails on the old code |
| UDP listen | A listener that cannot be created while the network changes is tried again every 2 s. (Finding 3) | code only |
| Fixed iPad port after a silence | No change needed; the missing test exists now. (Finding 4) | `probe:net_fixed_port` |
| Links in the app | *About & legal* and the first notice link to the privacy policy, terms, support and legal notice on flypossum.space (guideline 5.1.1). The notice covers the terms now, so it is shown once more (`safety.ack.v3`); the date of acceptance is kept and shown. | notice seen on the Mac in 700x600 and 1180x820; About page type-checked only |
| Requests to MET Norway, NOAA and hazard servers | Named version 0.5 and a private repository; now the real version, and the support page for MET Norway and NOAA. | type check |
| App ID for the store | `space.flypossum.possumpilot` for `Release-AppStore`; test builds keep theirs. | unsigned device build of `9318fe1` |
| Independent review of this branch | Map server key moved to the Keychain; *Delete code and switch off* for Claude access; place search named in the privacy texts; the notice also says that zones, hazards and weather are advice only and that radio data can be late; terms line above the button; privacy and terms pages completed. Accepted: a hazard server typed in by the user is only warned about. | type check; notice seen on the Mac |
| Website | `website/`, eight plain pages; `scripts/check_website.py`. | script; pages rendered in Chrome, wide and narrow |

Runs: unit 237/237, simulated drone 143/143, ArduPilot SITL 21/21, Thread Sanitizer 11 of 11 network and Claude access scenarios, 0 races. **Not run:** the
automated screen tests (macOS asks for permission for UI automation, nobody was at the Mac) and the iPad simulator.

Still open: finding 1 of `REVIEW_network_zones.md` (with openAIP, a country that touches the search circle only between two sample points is missed; the page says so).

## Legal re-review (branch `legal_rereview`, 2026-12-30)

All findings with sources and state: `docs/AUDIT_2026-12-30_LEGAL.md`. In the app:

| Item | Change | Proof |
|---|---|---|
| Question before online lookups | Weather, no-fly zones, hazards and place search ask once before the first request (`LookupConsent`); without a yes nothing is sent; switch in *Conditions & NFZ*. | question seen on the Mac; test `test_lookupsAskFirst_andSearchedPlaceIsPickedOnTheMap` is written but has not run |
| Place search | A result of Apple's search opens a small Apple map with a cross; the point the user picks is used, the result itself is not kept. "lat, lon" works as before. | map seen on the Mac with a real search |
| MET Norway | Position with two decimals instead of four. | type check |
| Notices | openAIP, changes to MET data, one trademark text for app, website and notices. | `scripts/check_website.py` |
| Demo flight | The name of the author's computer was in it; replaced, checksum corrected. | all 29 text messages checked |

Runs on the final code: unit 237/237, 14 of 14 affected scenarios (Claude access, replay, link), unsigned `Release-AppStore` device build, in which the computer name and the debug options were searched for and
not found. The complete run (143 scenarios, SITL 21) was on the code before these changes, which touch none of the files for links, commands or missions. **Not run:** the automated screen tests, because macOS
asks for permission for UI automation at the Mac; run them on the release commit.

## 2026-12-31: free and open source

Not bugs; a change of plan (`docs/OPEN_SOURCE.md`). Written on Windows, then compiled by GitHub on the same day.

| Part | Change | Checked |
|---|---|---|
| App | About & legal: GPLv3 notice, source link, full licence text from the bundled `LICENSE`, links to GitHub Pages, seller entry removed. Safety notice: licence line instead of "accept the terms", new key `safety.ack.v4` | read only |
| Build setup | `Release-AppStore` removed, `LICENSE` bundled in all three project files | read only |
| Website | free app, GitHub instead of e-mail, relative links | `scripts/check_website.py` |
| New | `tools/make_app_source.py` (tried with the real 1.0.0 file), `release.yml` and `website.yml` | both ran without errors on 2026-12-31 |

**Release `v1.0.0-build202612311842`** (commit `83d77a3`): unit tests 237/237, device build without errors. The published file was downloaded again and compared: checksum, version, build number and size fit
`apps.json`, `LICENSE` is inside, no private data found. The owner reports that the app was tried on the iPad.

**Simulated drone:** passed on 2026-12-30 (143/143, ArduPilot SITL 21/21) and not repeated, because the code for links, commands, parameters and missions is the same. Compared file by file: since that run only
the online lookups (weather, zones, hazards, with the question before them), the legal texts and links, the version of the safety notice and the recorded demo flight changed.

**Not run on this code:** the automated screen tests (last complete run 2026-12-28/29, 106/106; two single tests on 2026-12-30), and installing with SideStore.

## Tidying up after the first public version (2026-12-31)

| Part | Change | Checked |
|---|---|---|
| Files | Internal notes, reviews and audits of the time before the release left out; README, agent notes and licence page rewritten for strangers | `scripts/check_public.py`, link check |
| New | `scripts/check_public.py` and the workflow *Check*: every change is searched for e-mail addresses, home folders, computer names, keys and packed archives | run on this version and on one that contained such things |
| App | The note about `overpass-api.de` says "light use" instead of "paid app" | type check |
| Tests | Ground hazard tests use a place at sea; `TESTING.md` had broken characters | unit tests |

Runs: unit 237/237; simulated drone 143/143 on the app code of the release, and the scenarios for continuous integration again on this version; Mac build. **Not run:** the automated screen tests.

## CI and releases (2026-12-31)

| Part | Change | Checked |
|---|---|---|
| `ci.yml` | One workflow for every change: texts, website, unit tests, simulated drone, app file. Runs that only change texts do not start a Mac. It replaces two older workflows; the simulated drone ran only by hand before | on the pull request that brought it |
| `release.yml` | A tag such as `v1.0.1` tests, builds and publishes; checksum and proof of origin; text from `CHANGELOG.md` | its parts on a Mac; the whole only runs with the next version |
| `scripts/check_docs.py` | Dead links, missing pictures texts, paths and commands that do not exist, version in README and `CHANGELOG.md` | with broken copies |
