# New-code tests (GUI round 1, 4G link, BUG-037 round 3, fixes P-01…P-13 / SIM-1…8)

Independent test pass, 2026-12-01, branch `prod_fixes` (working tree with the uncommitted P-xx / SIM-x fixes). Scope: `git diff
a5caccb..HEAD -- App Packages` plus `git diff`. Only test code and test tooling were added or changed; no app code under `App/` or
MAVLinkKit `Sources` was touched. Every vehicle binds to 127.0.0.1; no hardware, GitHub or Actions were used.

Naming: a test that reproduces an open app bug carries the bug ID (`testBUG_NTxx_*`, `nc_bug_*`, `probe:nc_bug_*`,
`test_Z_NTxx_*`). It FAILs or CRASHes until the bug is fixed and is kept out of `run.py all`.

## How to run

```bash
testing/unit/run_unit_tests.sh                                    # MAVLinkKit (+17 new tests in NewCodeEdgeTests)
B=$(testing/harness/build_harness.sh | tail -1)
HARNESS_BIN=$B RUN_SLOT_BASE=20 python3 testing/scenarios/run.py -j 3 newcode        # all new harness tests incl. bug repros
HARNESS_BIN=$B RUN_SLOT_BASE=20 python3 testing/scenarios/run.py -j 3 newcode-pass   # only the ones that must pass
testing/scenarios/<name>.sh                                       # one test, e.g. nc_4g_stall.sh, probe_nc_cli_parse.sh
testing/sim/catalyst.sh build && testing/sim/catalyst.sh uitest BreakTestUITestsGUIRound1   # UI tests (Mac Catalyst)
```

`run.py all` now also runs the passing new tests (they have no `known_bug`); `newcode` adds the bug repros.
`RUN_SLOT_BASE=20` keeps the ports clear of a UI run (5799 / 17001) and of the simulator session (5810).

## Test tooling changes

- `testing/fake_drone/fake_drone.py`
  - `param_nan` now also corrupts the new setup-page parameters: FRAME_CLASS, AUTOTUNE_AXES, AUTOTUNE_AGGR, ACRO_Y_RATE = NaN;
    FRAME_TYPE, SERVO_BLH_RVMASK, ACRO_RP_RATE = +inf; ANGLE_MAX = −inf (plus TEST_P001 as before).
  - New fault `param_huge` (the same parameters with 1e20, −1, 3e38, −5, …) and `no_position` (GLOBAL_POSITION_INT stops).
  - Default parameters gained what the new pages read: ACRO_RP_RATE, ACRO_Y_RATE, ACRO_RP_EXPO, ACRO_Y_EXPO, ANGLE_MAX,
    AUTOTUNE_AXES/AGGR, SERVO_BLH_RVMASK, and identity parameters for the Restore filter (COMPASS_DEV_ID, COMPASS_PRIO1_ID,
    INS_ACC_ID, INS_GYR_ID, BARO1_DEVID, STAT_RUNTIME, STAT_BOOTCNT, FORMAT_VERSION). The total stays 400 (filler shrinks).
  - Mode 15 (AUTOTUNE) is accepted. New control commands: `arm 1|0` (RC arming), `mode N` (RC mode switch), `stall` (the current
    TCP connection gets no more data but stays open, like a dead LTE path; a new connection is served).
  - SET_POSITION_TARGET_GLOBAL_INT is logged (frame, type_mask, lat, lon, alt).
- `testing/harness/Sources/NewCodeScenarios.swift` (new), registered in `Scenarios.all`.
- `testing/scenarios/run.py`: the new entries, `known_bug` marker, groups `newcode` / `newcode-pass`; one-command wrappers
  `testing/scenarios/nc_*.sh`, `probe_nc_*.sh`, `newcode.sh`.
- `testing/harness/Sources/Scenarios.swift` `fence_breach`: updated for P-11 (see "Existing tests affected").
- `Packages/MAVLinkKit/Tests/MAVLinkKitTests/NewCodeEdgeTests.swift` (new).
- `testing/sim/UITests/GUIRound1UITests.swift` (new; class `BreakTestUITestsGUIRound1` so that `catalyst.sh uitest <Class>` selects
  it; picked up by the `UITests` source glob, no project change needed).
- `probe:nc_decimal_input` (SIM-10 `DecimalInputParse` / `DecimalInput.format` mirror) and `test_SIM10_*` / `test_Z_NT09_*` (real field).

## What each test covers

### MAVLinkKit unit tests (`NewCodeEdgeTests`, 17)

| Test | Covers |
|---|---|
| testRateCurveMonotonicAndBoundedOverTheWholeRange | P-05: x ∈ [−1, 1] step 0.01, expo ∈ [−1, 0.9499]: finite, \|y\| ≤ 1, non-decreasing |
| testRateCurveOddSymmetryEndpointsAndSign | f(±1) = ±1, f(0) = 0, odd symmetry, positive expo softens / negative sharpens |
| testRateCurveOutOfRangeAndNonFiniteInputs | stick > 1 / ±inf clamped; NaN / ±inf expo → linear; expo −1e30 limited to −1 |
| testRateCurveLinearAtThe095Cutoff | ArduPilot parity at expo ≥ 0.95 (documented jump at the slider's last step) |
| testRateScalesWithMaxRate | rate() scaling; the page's 41 curve points stay in 0…maxRate for every expo |
| testInitialTuneEveryPickerCombinationFiniteAndClamped | P-06: all 2310 Academy picker combos (3–30 in by 0.5, 1–14 S, 3 chemistries): finite, all keys, ACCEL_P/R ≤ 180000, Y ≤ 72000, multiples of 100, gyro/expo/ACRO_YAW_P in range |
| testInitialTuneMonotonicInPropSizeAndCells | gyro filter / Y_MAX fall with prop size; battery thresholds ordered and rising with cells |
| testInitialTuneDegenerateInputsStayFinite | prop 0 / negative / 1e6, cells 0 / negative / 1000 |
| testFiniteIntBoundaries / testFiniteUInt32Boundaries | P-09: ±0, ±0.5 rounding, Int32 bounds, 2^32, NaN/sNaN/±inf, every single-bit RVMASK |
| testFormatParseRoundTripIsExactForManyValues | 3000 random finite Float bit patterns + extremes survive format → parse exactly, META line ignored |
| testMetaRoundTripForEveryRealVehicleIdentity | P-07 META for 5 firmwares × sysids × frame classes; '=' inside values; no META → no line |
| testParseMetaMalformedAndForeignFiles | empty / `;;;` / no value / duplicates / CRLF / CR / first line wins / inside #NOTE / case / MP + QGC files / 20000-line file |
| testRestorableFilterTable | P-07: identity, counters, *_DEV_ID, *_DEVID, INS_*_ID refused; ordinary params incl. calibration offsets kept |
| testParamEntryIdentityIsTheName | P-13 |
| testBUG_NT02_compassPriorityDeviceIdsAreNotRestorable | NT-02 (fixed; regression test) |
| testBUG_NT06_fourthAndFifthImuIdsAreNotRestorable | NT-06 (fixed; regression test) |

### Harness scenarios and probes (`run.py newcode`, 22 entries)

| Entry | Covers |
|---|---|
| nc_param_armed_guard | P-11: RC arming (drone `arm 1`) while a dialog would be open → `set` / `setMany` refused, nothing on the wire, no auto-backup written, banner says armed; `setMany([:])` / NaN-only refused; `allowArmed: true` still writes; guard releases after disarm |
| **nc_bug_param_armed_midqueue** | NT-01 (fails) |
| nc_restore_filter | P-07: snapshot META (fw/sysid/frame_class, before the first line, 0 differences on reload); a snapshot of another airframe (sysid 7, device ids, counters, FORMAT_VERSION) restores only the real setting and only that one PARAM_SET goes out; all 53 metadata read-only params excluded; malformed META / values file |
| nc_bug_restore_devid_params | NT-02 regression test (failed until 14949ee, now passes and runs in `all`) |
| nc_param_nan_setup / nc_param_huge_setup | P-09 with the extended `param_nan` / new `param_huge`: snapshotMeta drops a non-finite FRAME_CLASS, save/parse, setMany over NaN current values, agent report (NaN params, STATUSTEXT oldest first, delta %), mirrors of the MotorDirection / AutoTune / CLI expressions |
| nc_statustext_burst | BUG-037 r3: quiet message shown in 0.11 s; 450-message burst: newest within 0.50 s, list = 300, strictly newest-first, no holes, messageSequence == received; next quiet message immediate |
| nc_4g_stall | P-04: 4G TCP, drone `stall` → one restart 8.8 s after the stall, telemetry back at 9.0 s, exactly one new TCP connection; no reconnect after Disconnect |
| nc_4g_stall_silent | P-04: drone silent 25 s → restarts at 8.8 s and 19.8 s (≥ 10 s apart), telemetry back at 25.1 s |
| nc_4g_udp_stall | P-04 over 4G "UDP (NAT keepalive)": silent 15 s → one restart, back at 16 s |
| nc_tcp_stall | CA-01: plain TCP is restarted like 4G when the heartbeats stop (replaces `nc_tcp_no_stall_restart`, which expected the opposite) |
| nc_tcp_quiet_port | CA-01: a TCP port that is open but never talked is not restarted (a vehicle that still boots) |
| nc_tcp_late_command, _early, nc_4g_late_command | CA-01: ARM and "Fly here" tapped after the path died, path back 25 s later: nothing arrives late, a new command works |
| nc_mission_guided_mix | CA-03 / CA-09: "Fly here" is refused during an upload; a broken-off upload says that the vehicle may hold a mix |
| nc_backup_other, nc_backup_other_no_id | CA-04: another copter with the same system ID on the backup link is never used, with and without a board ID |
| nc_backup_no_id | CA-04: the right vehicle without a board ID still gets its backup |
| nc_setpoint_messages | Sub depth message as built by LeftSetpointOverlay.applyDepth: frame 6, type_mask 4088, alt = depth (−5, 0, −100) decoded by the Python codec; DO_CHANGE_SPEED p1 = 1 |
| probe:nc_mission_alt | P-12: NaN / ±inf / 1e40 / −1000.5 / 10000.01 / ±FLT_MAX refused with a banner, −1000…10000 accepted, bad indexes ignored, rally path |
| **probe:nc_bug_mission_alt_other_paths** | NT-04 (fails) |
| probe:nc_host_heuristic | P-02 (mirror of ConnectView.looksLikeVPNOrPrivateHost): 21 VPN/private hosts, 24 public/odd hosts (CGNAT edges, RFC1918 edges, ULA, link-local, `.ts.net` look-alikes, host:port, unicode digits); quirks noted |
| probe:nc_initial_tune_ranges | P-06 against the 4.7.3 metadata for all 2310 picker combos (see NT-05) |
| **probe:nc_bug_rates_label_nan / _inf / _huge** | NT-03 (CRASH) |
| probe:nc_setup_finite_exprs | the finiteInt / finiteUInt32 view expressions for 23 special values |
| probe:nc_decimal_input | SIM-10 mirror of DecimalInputParse / DecimalInput.format: 12 accepted forms ("1,64", "3.", ",5", "+7", "1e3" …), 19 rejected (two marks, nan/inf, 1e999, Arabic / full-width digits, "1 000" …), format of −0 / 1e-7 / NaN / 1e6, round trip |
| probe:nc_cli_parse | Field CLI (mirror of SetupCLIPage.run/set): 6 valid forms, 25 weird inputs (empty, spaces, nan, inf, 1e40, range, unknown, full-width digits, tabs, NBSP, emoji, umlauts, 2000× "set"), Novice and armed refusals |

"Mirror" probes copy an expression from a SwiftUI view, which the harness can't compile; the UI tests below cover the real views.

### Catalyst UI tests (`BreakTestUITestsGUIRound1`, 20)

| Test | Covers |
|---|---|
| test_P01_capSpeedTypedInActionsThenCardApply | Novice + cap: 15 m/s typed in Actions, then card Apply speed → DO_CHANGE_SPEED p2 ≤ 5 (drone log); ActionsView's own button too |
| test_P01_capAltitudeTypedInActionsThenCardApply | 100 m typed, card Apply altitude in GUIDED → guided target z ≤ 30 |
| test_P01_storedValuesAboveCapClampedAtSendTime | stored 15 m/s / 100 m that the card can't write back → still sent as ≤ 5 / ≤ 30 |
| test_P01_proModeSendsTypedValue | control: Pro sends 12 m/s as typed |
| test_P01_capTakeoffTyped100 | takeoff typed 100 m under the cap → confirmation and NAV_TAKEOFF say 30 m |
| test_P10_stalePositionDisablesApplyAltitude | `no_position` → Apply altitude disabled + note; re-enabled when fresh |
| test_G7_subDepthMessageOnTheWire | Sub in GUIDED, chip −5, Apply depth → msg 86 frame 6 / mask 4088 / alt −5 / real lat-lon; stale → disabled |
| test_P11_ratesWriteRefusedWhenArmedWhileDialogOpen | Rates preset → Write dialog open → drone `arm 1` → Write → no PARAM_SET, explanation shown |
| test_P09_paramNaN / paramHuge_newPagesDoNotCrash | Frame type, Motor test, Motor direction, Backups, Field CLI, Tuning, Academy AutoTune + Build with NaN/inf/huge params |
| **test_ZZ_NT03_ratesPageWith{NaN,Huge}ParamsCrashes** | NT-03 in the real app (run last: the crash dialog covers the window) |
| test_G11_cliWeirdInput | 15 weird CLI lines → refusals shown, no PARAM_SET; `set  acro_rp_rate  =  300 ` writes exactly once |
| test_P08_cliRefusedInNoviceAndWhenArmed | P-08 Novice refusal; armed refusal; nothing on the wire |
| test_P02_connect4GHostWarning | 4G host field: warning shown for 8.8.8.8 / example.com / 100.128.0.1, not for 100.x CGNAT / .ts.net / 192.168 / fd7a ULA; security footer |
| test_G8_autotuneBanner | mode 15 → banner; "AutoTune: Success" → "Tuning finished"; Discard → LOITER on the wire |
| **test_Z_NT07_autotuneBannerShowsStaleResult** | NT-07 |
| test_SIM10_decimalInputSpeedField | SIM-10 through ActionsView's speed field (Pro): "1,64", "1.64", " 2.5 ", "+7", "3,", "12,5" sent as typed; "nan", "inf", "abc", "", "-" keep the previous value |
| **test_Z_NT08_cliDoubleSpaceBecomesPeriod** | NT-08 |
| **test_Z_NT09_decimalInputTwoMarksKeepsPrefix** | NT-09 |

## Results (2026-12-02, working tree = checkpoint 14949ee)

- **Unit:** `RESULT: 98 tests, 0 failed`. The 17 new tests all pass, including testBUG_NT02 / testBUG_NT06, which failed until the
  NT-02 / NT-06 fix in 14949ee and are now regression tests.
- **Harness, new** (`run.py -j 3 newcode`, RUN_SLOT_BASE=20): 22 entries: 17 PASS, 2 FAIL (nc_bug_param_armed_midqueue NT-01,
  probe:nc_bug_mission_alt_other_paths NT-04), 3 CRASH (probe:nc_bug_rates_label_nan / _inf / _huge, NT-03).
  nc_bug_restore_devid_params now PASSes (NT-02 fixed) and is part of `all`.
- **Harness, full regression** (`run.py -j 3 all`): 102/102 PASS (all existing scenarios + probes, the 16 then-passing new ones, and
  the updated `fence_breach`).
- **UI** (`catalyst.sh uitest BreakTestUITestsGUIRound1`): 20 tests: **15 PASS** (G7, G8, G11, P01 ×5, P02, P08, P09 ×2, P10, P11, SIM10)
  and 5 FAIL by design (test_Z_NT07, test_Z_NT08, test_Z_NT09, test_ZZ_NT03 ×2: the app crashes on Setup › Rates & expo, crash log frame
  `RatesPage.curve.getter SetupRatesPage.swift:166`). Source: the full-class run of 2026-12-02 01:30 plus single re-runs of
  test_P01_capTakeoffTyped100 and test_P11_… after their test-side fixes. A last full re-run at 06:14 could not start: "Timed out while
  enabling automation mode" (macOS UI-automation approval / locked screen). Re-run it when someone is at the Mac.

Measured: STATUSTEXT quiet latency 0.11 s, burst tail 0.50 s; 4G stall restart 8.8 s after the stall, recovery 9.0 s, restarts 11 s
apart while silent; P-01 card sends 5.0 m/s and 30 m after 15 m/s / 100 m were typed in Actions; typed takeoff 100 m sent as 30 m;
Sub depth −5 sent as frame 6 / type_mask 4088 / alt −5.0 at the vehicle's lat/lon.

Note: the NT-03 mirror probes copy today's view expression and keep crashing even after the view is fixed: delete them (or point them at
the fixed helper) together with the fix; `test_ZZ_NT03_*` checks the real page.

### Existing tests affected

- `fence_breach` (harness) wrote FENCE_* with `setMany` while armed at 40 m. Since P-11 that is refused, so the breach never
  happened. The app is right (the Fence page's button is write-locked while armed since GUI round 1), so the scenario now checks
  that the armed write is refused and drives the breach with `allowArmed: true`. Side note: the BUG-022 "Apply anyway"
  confirmation on the Fence page can no longer be reached (the button is disabled while armed); that dead path could be removed.

## Bugs found

| ID | Sev. | File:line | Repro | Expected | Actual |
|---|---|---|---|---|---|
| NT-01 | minor (safety) | `App/Vehicle/ParameterStore.swift:137-145` (`pump()`), P-11 check only in `set`/`setMany` (`:77`, `:93`) | `testing/scenarios/nc_bug_param_armed_midqueue.sh` | A bulk write (Restore, Load file, Academy Apply) queued while disarmed stops when the vehicle arms, and the pilot is told what was not written | The queue keeps draining after arming: 120 PARAM_SETs went out while armed (queue 205 → 85 in 3 s; on a narrow link with 3 in flight a restore lasts much longer). Fix: in `pump()`, if `isArmed()` and the queued write was not `allowArmed`, drop the rest of the queue and set a banner. |
| NT-02 | minor, **FIXED in 14949ee** | `Packages/MAVLinkKit/Sources/MAVLinkKit/ParameterProtocol.swift:305-311` (`ParamFile.isRestorable`) | `testing/scenarios/nc_bug_restore_devid_params.sh`; unit `testBUG_NT02_…` | COMPASS_PRIO1_ID / PRIO2 / PRIO3 (ArduPilot: "compass device id with 1st order priority": board-specific device ids, like COMPASS_DEV_ID) are not restored | They pass the filter and are not read-only in the 4.7.3 metadata, so a snapshot of another board writes foreign compass device ids (wrong compass priority / "compass not found" pre-arm). Fix: also exclude `COMPASS_PRIO*_ID` (consider any `*_ID` that holds a bus device id). |
| NT-03 | **major (crash)** | `App/UI/SetupRatesPage.swift:166` (`Text("\(Int(top)) deg/s")`, `top = max(rpRate, yRate, 1)` from `loadFromVehicle` `:39-48`) | `testing/scenarios/probe_nc_bug_rates_label_inf.sh` (also `_nan`, `_huge`); UI `test_Z_NT03_*` | Setup › Rates & expo with a non-finite or huge ACRO_RP_RATE / ACRO_Y_RATE shows "—" | `Int(top)` traps ("Double value cannot be converted to Int because it is either infinite or NaN" / "greater than Int.max"): the app crashes on opening the page. Same class as P-09; P-09's helper wasn't applied here. Fix: guard `loadFromVehicle` with `isFinite` + clamp to the slider ranges, and format the label with `ActionLimits.text` / `finiteInt`. |
| NT-04 | minor | `App/Vehicle/MissionStore.swift:304-308` (`insert`), `:414-420` (`load`), `addCircle(altitude:)` | `testing/scenarios/probe_nc_bug_mission_alt_other_paths.sh` | P-12's comment says out-of-range altitudes are "refused for every edit path" | Only `update()` checks. `insert` keeps 50000 m; loading a .waypoints with −5000 m keeps it, and both are uploaded. Fix: validate in `setItems` (or in `WaypointFile.parse` + `insert`), or correct the comment. |
| NT-05 | info | `Packages/MAVLinkKit/Sources/MAVLinkKit/InitialTune.swift:38-45, 64-68` | `testing/scenarios/probe_nc_initial_tune_ranges.sh` (NOTE lines) | P-06 named ATC_ACCEL_* (clamped now) and ATC_RAT_YAW_FLTE | Also outside the 4.7.3 metadata range for some picker values: ATC_RAT_RLL/PIT_FLTD/FLTT and ATC_RAT_YAW_FLTT for 3.0–3.5 in props (57.5 / 50.5 Hz > 50); MOT_BAT_VOLT_MAX for 1 S (4.2 < 6) and ≥ 13 S (> 53); MOT_BAT_VOLT_MIN for 1 S and ≥ 13 S (> 42). The UI marks them amber (P-06); they are still written. Consider clamping the filter values to 50 Hz like ACCEL. |
| NT-06 | low, **FIXED in 14949ee** | `ParameterProtocol.swift:309` (`hasPrefix("INS_")`) | unit `testBUG_NT06_…` | INS4_ACC_ID, INS4_GYR_ID, INS5_ACC_ID, INS5_GYR_ID are never restored | `ParamFile.isRestorable` lets them through; `ParameterStore.isRestorable` still drops them via the metadata read-only flag, but only once metadata has loaded and only for firmware with bundled metadata. Fix: match `^INS\d*_` … `_ID$`. |
| NT-07 | minor | `App/UI/AutoTuneBanner.swift:23` (`since = Date().addingTimeInterval(-30)`) | UI `test_Z_NT07_autotuneBannerShowsStaleResult` | Re-entering AutoTune starts a new session at "Tuning…" | The banner reads STATUSTEXT from 30 s before it appeared, so a "AutoTune: Success" of the previous session shows "Tuning finished" for the new one. Fix: start `since` at the mode change (or now). |
| NT-08 | low | `App/UI/SetupCLIPage.swift:75-81` (CLI `TextField`) | UI `test_Z_NT08_cliDoubleSpaceBecomesPeriod` | `set  ACRO_RP_RATE  360` (two spaces) works like single spaces | The system "double space inserts a period" shortcut is active in the field (autocorrection off doesn't disable it), so the line arrives as `set. ACRO_RP_RATE. 360` → "Unknown command 'set.'". Nothing is written, but the error is confusing. Fix: `.keyboardType(.asciiCapable)` + `UITextField.smartInsertDeleteType/.smartQuotesType = .no` via the field, or strip a trailing "." from each token in `run`. |
| NT-09 | minor | `App/UI/DecimalInput.swift:27-33` with SwiftUI `TextField(value:format:)` (14 fields, e.g. `ActionsView.swift:139`) | UI `test_Z_NT09_decimalInputTwoMarksKeepsPrefix` | Input with two decimal marks ("1,234.5", "1.2.3") is refused and the previous value stays (as the SIM-10 comment says) | The field updates its value while typing, so the last valid prefix wins: "1,234.5" (meant as 1234.5) is sent as 1.234, "1.2.3" as 1.2, "12.5.1" as 12.5, with no warning (the field then shows the prefix). The parser itself refuses the full string (probe:nc_decimal_input). Fix: validate on submit (keep a text buffer and parse on commit / focus loss) or block typing a second mark. |

### Not bugs, noted

- ConnectView host heuristic quirks (warning not shown): `+10.0.0.1`, `010.0.0.1`, `10.0.0.1.` count as private (Int("+10")
  parses); `fea0::1` (inside fe80::/10) and `::ffff:10.0.0.1` get the warning. All conservative or harmless.
- Field CLI accepts hex floats (`set ACRO_RP_RATE 0x12C` writes 300) and fractional values for integer parameters (`set FRAME_CLASS
  1.5`; the vehicle truncates and the banner reports "vehicle kept 1"); a parameter without a metadata range accepts 1e38.
- `finiteInt(Float(Int32.max))` returns 2147483648 (Float rounds up); harmless on 64-bit.
- `ParamFile.parseMeta` returns the first `#META:` line only, even if it is entirely malformed.
- `InitialTune.parameters(propInches: .nan, …)` returns NaN values (`max(.nan, 0.5)` is NaN); not reachable from the picker, and
  `setMany` drops non-finite values.
- SIM-10 parser accepts hex floats ("0x10" → 16, via Swift `Double()`) and finite huge values ("1e99"; the Actions buttons are then
  disabled by `ActionLimits`, but the field shows a 100-digit number). `DecimalInput.format` rounds to 6 decimals by default.
- Test infrastructure: on Catalyst the setpoint card's own `.accessibilityIdentifier("setpoint.card")` can replace the children's ids
  (`setpoint.apply*`) when the card fits without its ScrollView; the UI tests fall back to the button labels. The ActionsView takeoff
  alert title is not in the Catalyst accessibility tree (its buttons are), so the takeoff check uses the drone log.
- Not covered: MapCanvas dirty-key caches and FastTelemetry redraw scoping (UIKit/SwiftUI rendering; only indirectly via the
  existing perf test).
