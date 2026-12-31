# Clean-room log

> **Reading note (2026-12-31).** This record was written while the app was meant to be sold. Remarks about selling and about a lawyer date from then; the app is free now
> and under the GNU GPL, version 3. Audits, reviews and plans that it names, and the packed copy of the workspace, are in the authors' private archive.

Continues the record started in `docs/cleanroom/README.md` §6. Caveat: an AI clean room is legally untested; models
may have seen Mission Planner in training. A lawyer must sign off this record before the app is sold.

## 2026-12-02 01:30–01:45 EET: B-2 (messages) then B-1 (CRC, payload, framing, tlog)

- **Actor / side:** Claude Opus 5.5 (`claude-opus-5-5`), clean-side sub-agent, fresh context. Workspace limited to the
  scratch copy `…/scratchpad/cleanroom/ws` (no `.git`). Did not open, list or grep anything under the original
  repository path, did not run git, did not open any Mission Planner source or binary, did not read the original
  MAVLinkKit bodies, `tools/mavlink_ref.py`, `tools/gen_swift.py`, `tools/mavlink_defs.json` or `mp_packets.json`
  (none of them exist in the workspace).
- **Read (in full):** `docs/cleanroom/README.md`, `Messages.md`, `X25CRC.md`, `MAVLinkPayload.md`,
  `MAVLinkFraming.md`, `TLog.md`; `Packages/MAVLinkKit/Tests/MAVLinkKitTests/CoreTests.swift`, `FixtureTests.swift`;
  `testing/unit/run_unit_tests.sh`; `Packages/MAVLinkKit/Package.swift`; `upstream/MAVLINK_COMMIT.txt`; the upstream
  XML (`upstream/message_definitions/v1.0/*.xml`, parsed by my generator; `all.xml`/`minimal.xml` heads and
  `<include>` lines viewed).
- **Read (partially):** `docs/cleanroom/CommandProtocol.md` (one grep hit, line 4, about where `pack(any:)` lives);
  the other test files only through a grep for type names and `pack(any:)` call sites (to decide which tests compile
  with B-1/B-2 alone); `testing/unit/shim/Sources/XCTest/XCTest.swift` (grep for `failures`/`current`);
  `oracle/pymavlink`: directory listings and a grep of `generator/mavgen.py` for the `mavgen(opts, args)` and
  `Opts(...)` signatures. No pymavlink function bodies were read; pymavlink was only executed.
- **Web:** none fetched. The wire format (CRC-16/MCRF4XX, field reordering, CRC_EXTRA, v1/v2 layout, trailing-zero
  truncation, signing length, tlog record format) comes from the specs above, which cite mavlink.io, plus general
  knowledge of the public MAVLink documentation.
- **Tools:** `/usr/bin/python3` (generator), the project venv's `python` (3.9.6) used only as an interpreter binary to
  run pymavlink from `oracle/` (its venv folder was not read), Swift 6.4.2 (Command Line Tools), `shasum`.

### Produced
| File | What |
|---|---|
| `tools/gen_messages.py` | Own generator, stdlib only: XML (all.xml + includes, each once) → wire order, offsets, min/len, CRC_EXTRA → Swift. Fails on duplicate ids, duplicate Swift type or property names, unknown types, payload > 255. `--dump-json` for the cross-check. Deterministic. |
| `Packages/MAVLinkKit/Sources/MAVLinkKit/Generated/MAVLinkMessages.swift` | Generated: 350 messages (194 with id < 256), max payload 255, 19,690 lines. |
| `tools/make_fixtures.py` | Own fixture builder; runs pymavlink (`mavgen` → `testing/.oracle/oracle_all.py`, scratch) as the encoder oracle, and cross-checks our table against pymavlink's `mavparse`. |
| `Packages/MAVLinkKit/Tests/MAVLinkKitTests/Fixtures/mavlink_packets.json` | 700 fixtures (350 × variants 0/1), 700 v2 + 388 v1 frames, seed 20261202. |
| `Packages/MAVLinkKit/Tests/MAVLinkKitTests/FixtureTests.swift` | Planned change only (Messages.md §5): header comment, `camel` doc comment, resource `mavlink_packets`, count 700, test renamed `testEveryMessageDecodesAndReencodesIdenticallyToReferenceEncoder`, failure text, `checked == 1088`. Logic untouched. |
| `Packages/MAVLinkKit/Sources/MAVLinkKit/X25CRC.swift`, `MAVLinkPayload.swift`, `MAVLinkFraming.swift`, `TLog.swift` | B-1 implementations from their specs. `MAVLinkSender.pack(any:)` is in `MAVLinkFraming.swift` (allowed by MAVLinkFraming.md); **B-3 must not define it again in `CommandProtocol.swift`.** |
| `testing/unit/run_cleanroom_b1b2.sh`, `testing/unit/cleanroom/B5StandIns.swift` | Narrowed copy of `run_unit_tests.sh`: compiles only `CoreTests.swift` + `FixtureTests.swift`; runner-only stand-ins for the B-5 names CoreTests references (`MAVType`, `MAVAutopilot`, `MAVSeverity`, `ArduPilotModes`; values from the MIT XML); skips `CoreTests.testModeNames` (B-5 behaviour). Not shipped. |

### Results
- Table cross-check (Messages.md §6.1) vs pymavlink `mavparse` of the same XML: **350/350 identical** (id, name,
  CRC_EXTRA, min length, length, field order, offsets, array lengths, base types). Spot values: HEARTBEAT 50,
  ATTITUDE 39, PARAM_VALUE 220, STATUSTEXT len 54; SYS_STATUS 31/43, FLIGHT_INFORMATION 28/32,
  GIMBAL_DEVICE_INFORMATION 144/149; PARAM_ERROR and ORBIT_EXECUTION_STATUS present (matches §2.1's additive list as
  far as can be checked without the old table, which the clean side may not see; §6.3 diff left to the spec side).
- Fixture self-check: every fixture frame re-parsed by pymavlink with the right id and header.
- `testing/unit/run_cleanroom_b1b2.sh`: **11 tests, 0 failed** (CoreTests 8 of 9, `testModeNames` skipped;
  FixtureTests 3/3 incl. 1088 byte-identical re-encodings and the noisy/37-byte-chunked stream).
- Extra scratch checks (`testing/.oracle/scratchcheck`, not a test change): pair-swapped stream → lost 0; every frame
  twice → lost 0, received 200; oversized `len` + noise then frames → all found; `pack(any:) == pack`; `decode` for
  every id × payload length 0…255 never traps; exactly 350 ids in 0…0xFFFFFF; v1 keeps extension bytes (SYS_STATUS
  len 43) and falls back to v2 for ids ≥ 256; `fileName` = `2026-11-21 14-05-09.tlog`; pre-1970 timestamp 0;
  writer appends to an existing file and closes on deinit; `MAVString` cut/lossy rules.
- Generator and fixture builder are deterministic (two runs, identical SHA-1).
- Not run here (out of reach of this workspace): other unit test files (need B-3/B-4/B-5), harness, SITL, TSan,
  Catalyst.

### Ambiguities resolved / deviations
1. `encodeV2` with an empty payload (no such message exists): sends one zero byte, consistent with "at least 1 byte".
2. `TLog.timestamp` for dates beyond `UInt64` range: clamps to `UInt64.max` (spec only defines ≤ 0 → 0).
3. `TLogWriter.packetsWritten` is a stored `public private(set) var` incremented on the writer queue, as declared;
   reads from other threads are not synchronised (same as the declared shape implies).
4. Fixture order: by id, then variant; this makes the last stream frame long enough (16 bytes) that the test's fake
   `FD 07 00` prefix resolves before the stream ends.
5. Generator header: the clean-room line lists the concrete sources (allowed adjustment); keyword escaping is
   implemented but unused at this commit.
6. `CoreTests.testKnownTableEntriesMatchMissionPlanner` was **not** renamed (Messages.md §7 suggests it, but this
   session's instructions permit only the FixtureTests change); left for the reviewer.

## 2026-12-02 01:37 EET, B-5 (ArduPilotConstants, InitialTune) + B-4 (DataFlash), clean side

- **Actor / role:** Claude Opus 5.5 (`claude-opus-5-5`), clean-side sub-agent. Workspace: the scratch copy `ws_b45` only
  (no `.git`). Did not open the original repository path, the sibling `ws` folder, Mission Planner source/binaries,
  ArduPilot Methodic Configurator, or any decompiled code. No git, no GitHub, no hardware.
- **Read:** `docs/cleanroom/README.md`, `ArduPilotConstants.md`, `InitialTune.md`, `DataFlash.md`;
  `Packages/MAVLinkKit/Tests/MAVLinkKitTests/{InitialTuneTests,DataFlashTests,ProdFixesTests,NewCodeEdgeTests}.swift`
  and the `ArduPilotModes`/`MAVType` lines of `CoreTests.swift`; `testing/unit/run_unit_tests.sh` and its XCTest shim;
  `Package.swift`; the headers of `FiniteConversion.swift` / `RateCurve.swift` (own work, to see what compiles).
  MAVLink XML in `upstream/message_definitions/v1.0` (`minimal.xml`, `common.xml`, `ardupilotmega.xml`, ArduPilot/mavlink
  commit `288b907c384a892c8519bfe271682424b1e1a3a0`), queried with a small Python script for MAV_TYPE, MAV_AUTOPILOT,
  MAV_MODE_FLAG, MAV_STATE, MAV_SEVERITY, MAV_RESULT, MAV_DATA_STREAM, the six MAV_CMD values, and COPTER/PLANE/ROVER/
  SUB/TRACKER_MODE. No web pages were fetched in this session: the InitialTune formulas/coefficients and the DataFlash
  record layout were taken from the specs (which name the ArduPilot wiki / dev-doc pages cited in the file headers).
- **Tools:** Swift 6.4.2 (Command Line Tools), python3.
- **Written:** `Packages/MAVLinkKit/Sources/MAVLinkKit/ArduPilotConstants.swift`, `InitialTune.swift`, `DataFlash.swift`.
  Test support (not shipped): `testing/cleanroom_b45/run_b45_unit_tests.sh` (copy of the unit runner, compiles only the
  B-5/B-4 tests; the B-5/B-4-only cases of CoreTests/ProdFixesTests/NewCodeEdgeTests are extracted verbatim into a
  generated file, the test files are not edited), `testing/cleanroom_b45/make_sample_bin.py` (own stand-in for the
  `Fixtures/sample.bin` fixture, which was not in the workspace; written from DataFlash.md §3 and the test expectations),
  `testing/cleanroom_b45/CleanSideB45Checks.swift` (extra spec checks, fuzz, 22 MB performance run). No `_TempStubs.swift`
  was needed (the three files depend on Foundation only).
- **Results:** 26/26 pass (InitialTuneTests 8, DataFlashTests 9, CoreTests.testModeNames, ProdFixesTests.testAccelMaxClampedForSmallProps,
  NewCodeEdgeTests' 3 InitialTune cases, 4 clean-side checks). Fuzz: 3300 mutated/random inputs, no trap. 22 MB / 670k
  records parsed in about 1.0 s (debug build, Mac).
- **Deviations / interpretations:**
  - `MAVResult.cancelled = 6` is not in the pinned ArduPilot XML (it ends at IN_PROGRESS = 5, then 7/8); taken from the
    spec / upstream mavlink/mavlink as instructed. `MAVType` 22-24 use the upstream names as the spec fixes.
  - Display strings follow the spec where they differ from the XML names (e.g. tracker 16 "Initialising", sub
    "Depth Hold"); PLANE 16 / ROVER 16 (INITIALIZING) and COPTER 29 (RATE_ACRO) are deliberately absent per the spec.
  - `DataFlashLog.Format.columns` holds one label per format field (the i-th comma label or `col<i>`), so string/array
    fields are included; extra labels beyond the field count are dropped. An empty Columns text counts as no labels
    (every field gets `col<i>`). Not pinned by tests.
  - MODE values outside about ±9e15 are skipped like non-finite ones (Int conversion must not trap).
  - The DataFlash tests were run against the clean-side fixture, not the original `sample.bin`; they must be re-run
    against the original fixture when the files are copied back.

## 2026-12-02 ~05:45–06:15 EET: B-3 (parameter, command, mission, log microservices), clean side

- **Actor / role:** Claude Opus 5.5 (`claude-opus-5-5`), clean-side sub-agent (B-3), fresh context. Workspace limited to
  `…/scratchpad/cleanroom/ws` (no `.git`). Did not open, list or grep anything under the original repository path or the
  sibling `ws_b45`, did not run git, did not open any Mission Planner / QGroundControl source, binary or decompiled code,
  did not read the original MAVLinkKit bodies. The project venv's python was used only as an interpreter (to run the
  B-4 engineer's `make_sample_bin.py`).
- **Read (in full):** `docs/cleanroom/README.md`, `ParameterProtocol.md`, `CommandProtocol.md`, `MissionProtocol.md`,
  `LogProtocol.md`, this log; `Packages/MAVLinkKit/Tests/MAVLinkKitTests/{ParameterTests,MissionTests,LogTests,
  BreakTestRegressionTests,ProdFixesTests,NewCodeEdgeTests}.swift`; `testing/unit/run_unit_tests.sh`; `Package.swift`.
- **Read (partially):** `docs/cleanroom/MAVLinkFraming.md` (the `pack(any:)` section); public declarations of
  `MAVLinkPayload.swift` / `MAVLinkFraming.swift` (grep of `public`, `MAVString`, the `pack(any:)` extension);
  the struct field lists / init heads of the needed messages in `Generated/MAVLinkMessages.swift`; `MAVCmd` / `MAVResult`
  lines of `ArduPilotConstants.swift`; the head of `testing/cleanroom_b45/make_sample_bin.py`; the `Bundle.module` line
  of `DataFlashTests.swift` (fixture path `Fixtures/sample.bin`).
- **Web:** none fetched. Protocol behaviour comes from the specs, which cite mavlink.io (Parameter, Command, Mission,
  Onboard Log Download services; File Formats / QGC WPL 110), common.xml and the ArduPilot docs.
- **Tools:** Swift 6.4.2 (Command Line Tools), the venv python as interpreter only.
- **Written:** `Packages/MAVLinkKit/Sources/MAVLinkKit/ParameterProtocol.swift` (ParamEntry, MAVParamType,
  ParameterSession, ParamFile incl. META/parseMeta/isRestorable), `CommandProtocol.swift` (CommandSession; `pack(any:)`
  NOT redefined, it stays in MAVLinkFraming.swift), `MissionProtocol.swift` (MissionType, MAVFrame, MissionCmd,
  MissionItem, MAVMissionResult, MissionSession incl. verification read-back, WaypointFile, GeoPoint, Geo, SurveyGrid),
  `LogProtocol.swift` (LogEntryInfo, LogListSession, LogDownloadSession with file sink).
  Generated `Packages/MAVLinkKit/Tests/MAVLinkKitTests/Fixtures/sample.bin` with `testing/cleanroom_b45/make_sample_bin.py`
  (byte-identical to `testing/cleanroom_b45/sample.bin`).
- **Results:** full suite `testing/unit/run_unit_tests.sh`: **98 tests, 0 failed** (incl. the seeded 200-run lossy mission
  upload, 900-param 30 % loss download, lossy log downloads, and `testBUG_NT02_*` / `testBUG_NT06_*` which now pass per the
  updated spec). Extra scratch checks (temporary `testing/unit/extra/B3ScratchChecks.swift`, 5 tests, all pass, deleted
  afterwards): ParamFile spec examples (`ÄÖ`, `1e40`, 25-char name, bare `\r`), formatValue (`-0.0`→`0`, `1e+09`, `1e-05`),
  META ordering, gap batch cycling (2 missing, batch 20 → 6 alternating requests), WaypointFile errors
  (`notWaypointFile`, `badLine(2)` for lat 95 / `3.0` frame / NaN, `tooManyItems(10001)`), survey NaN angle → empty and
  22 km square at 0.6 m → > 70 000 points, MAVMissionResult texts, e7 clamping.
- **Ambiguities resolved / deviations:**
  1. ParameterSession "previous batch sent and nothing new since": tracked per download (a flag reset by `startDownload`),
     while `lastBatch` itself is not reset, as the spec says.
  2. Pending-set retries and in-flight command ticks iterate ids in sorted order (spec leaves the order unspecified).
  3. `parseMeta`: empty key/value is judged before trimming, as specified; a piece like ` =x` would store key `""`.
  4. `WaypointFile.parse`: integer columns accept digits only (no sign), the "strict decimal" reading of the spec.
  5. `MissionSession.sameItem(a, b)`: `b` is the planned item; "planned command has no location" uses
     `MissionCmd.hasLocation(b.command)`. Fence items other than circles/polygons compare position only.
  6. LogDownloadSession: bytes stored = min(count, size − ofs, data.count); after a short chunk shrinks the size, `received`
     is not recomputed (flags beyond the end cannot have been set by real data).
  7. Non-finite `formatValue` input uses `Float.description` (`nan`, `inf`), per §4.1.
- **Not run here:** harness, SITL, TSan, Catalyst (out of reach of this workspace).


## Integration (spec side, 2026-12-02 06:40, Claude Opus 5.5 lead session — has seen the MP-derived originals)
- Copied the clean-side sources from the clean workspace into `Packages/MAVLinkKit/Sources/MAVLinkKit/` (X25CRC, MAVLinkPayload,
  MAVLinkFraming, TLog, ArduPilotConstants, InitialTune, DataFlash, ParameterProtocol, CommandProtocol, MissionProtocol,
  LogProtocol, Generated/MAVLinkMessages.swift) plus `tools/gen_messages.py`, `tools/make_fixtures.py`,
  `Fixtures/mavlink_packets.json` and the planned `FixtureTests.swift` change. No edits to the clean sources.
- Removed the dirty inputs: `tools/dump_mavlink_defs.ps1`, `tools/make_fixtures.ps1`, `tools/gen_swift.py`,
  `Fixtures/mp_packets.json`. Kept for now (dev/test tooling, never shipped): `tools/mavlink_defs.json` + `tools/mavlink_ref.py`
  (used by the fake drone); marked for replacement.
- Renamed `CoreTests.testKnownTableEntriesMatchMissionPlanner` → `testKnownTableEntriesMatchMAVLinkXML` (Messages.md §7).
- §6.3 message-table difference vs the previous (MP-derived) table: previous 349 messages, new 350;
  added ['ORBIT_EXECUTION_STATUS', 'PARAM_ERROR']; removed ['zVIDEO_STREAM_INFORMATION'] (unused). Field additions are extension fields only (CRC_EXTRA unchanged).
- Verification on the integrated tree: unit 98/98; harness `run.py -j 4 all` 104/105 (`accel_cal_lossy_retap` timing-flaky
  under parallel load, 3/3 PASS alone); app compiles unchanged for the iPad simulator. SITL + TSan: see below.

## FA-07 note (2026-12-02, lead session)
- `RateCurve.swift` (P-05) and `FiniteConversion.swift` (P-09) are own code written tonight, not rewrites; RateCurve implements a
  one-line published formula. Their headers no longer point at GPL source files.
- Still in the repository (not in the app bundle): `tools/mavlink_ref.py` + `tools/mavlink_defs.json` (fake-drone tooling) and
  the obsolete generators `tools/gen_param_meta.py`, `tools/gen_mission_cmds.ps1`; to be replaced/removed before publishing the
  repository (docs/APP_STORE_READINESS.md 2.10).

## B-6: app link/vehicle layer, 14 files (2026-12-03, branch `cleanroom_app_layer`)

- **Spec side** (Claude Sonnet sub-agents of the lead session, have seen the originals): wrote `docs/cleanroom/App-*.md` for
  LinkManager, NetworkTransports, Transport, ReplayTransport, VehicleModel, FastTelemetry, CalibrationStore, MissionStore,
  ParamMetadata, PlannerSettings, SpeechAlerts, TelemetryHistory, MessageInspector and ManualControl (§1 interface, §2 behaviour,
  §3 tests). Bug-fix requirements are stated as requirements with their BUG id, with no old code bodies.
- **Clean workspace** (lead session): a copy of the tracked files **without `.git`**. The 14 target files were **deleted**
  rather than stubbed (the clean side writes each file from the spec's §1 alone). Also removed: CLAUDE.md, PROGRESS.md,
  CLAUDE_PROMPTS.md, COLLABORATOR_PROMPT.md, TESTING_RESULTS.md, testing/REVIEW_*.md, FIX_LOG.md, FINAL_AUDIT.md, the plan and
  PR-description files, docs/LICENSING_AUDIT.md, docs/APP_REVIEW_AUDIT.md, this log, tools/mavlink_ref.py and
  tools/mavlink_defs.json. Test-source comments that cited old line numbers ("LinkManager.swift:309"), `REA Parity Source`
  lines and the name of the reference GCS were stripped (comments only).
- **Clean side** (three fresh Claude Sonnet sub-agents, workspace only, public sources only). Their own records are in
  `docs/cleanroom/LOG-App-Link.md`, `LOG-App-VehicleCore.md` and `LOG-App-VehicleSupport.md` (inputs read, ambiguities and how
  they were resolved).
- **Integration and review** (lead session): copied the 14 files back unchanged. Independent review in
  `testing/REVIEW_CLEANROOM_APP_1.md`: public API identical, cross-file calls consistent, safety behaviour matches, no copied
  blocks. One required change, applied by the lead (spec side): `close()` in `UDPListenTransport`, `NWClientTransport` and
  `ReplayTransport` captures `self` strongly, so Disconnect always cancels the socket (3 lines, comment "Review CR-APP-1 R1").
- **Not verified yet:** nothing was compiled (Windows). Needs, on the Mac, the README §4 acceptance runs: unit, harness
  `run.py all` + `probes`, SITL, TSan, Catalyst UI, plus a manual check that Disconnect → Connect on ELRS port 14550 receives
  heartbeats again.
- Caveat as for B-1…B-5: an AI clean room is legally untested; lawyer sign-off is still required (APP_STORE_READINESS 0.3).

## Changes to rewritten files after their clean-room run (recorded 2026-12-27, audit RA-09)

These files were changed later by ordinary sessions of this project, which had the whole repository (including screens modelled on
Mission Planner) in reach. The changes are listed so that a reviewer can judge them; `git show <commit> -- <file>` has the lines.

| Commit | Pull request | Rewritten files changed |
|---|---|---|
| `566ca2e` | #13 no-fly-zone warnings | `VehicleModel.swift` |
| `6943539` | #15 ArduCopter 4.7 names | `InitialTune.swift`, `ParameterProtocol.swift` |
| `5870357` | #17 camera feed | `VehicleModel.swift` |
| `ee3a41f` | #18 ExpressLRS backup, bad links | `LinkManager.swift`, `NetworkTransports.swift`, `CommandProtocol.swift`, `MissionProtocol.swift` |
| branch `audit_fixes_2026-12-27` | fixes of the code audit | `LinkManager.swift`, `NetworkTransports.swift`, `MissionProtocol.swift`, `MissionStore.swift`, `MAVLinkFraming.swift`, `InitialTune.swift` (header only) |

Known weaknesses of this record, for the lawyer (`docs/AUDIT_2026-12-27_RELEASE.md`, section 1): the same model family worked on both sides; the
clean side cites public sources mostly from knowledge, not from pages it opened; for B-6 the workspace still held the screens and the
targets were deleted instead of stubbed; no copy or hash of the clean workspaces was kept; the reviews were done by AI agents.

## 2026-12-27: B-7 (screens, map, tile store, tuning calculator)

Process: [cleanroom/SCREENS-PROCESS.md](cleanroom/SCREENS-PROCESS.md). Scope: all 25 files that the release audit named (RA-01), counting only the
*Build & PIDs* tab of `NoviceAcademyView.swift`; plus `InitialTune.swift` (RA-08) and the drone model names (RA-24, now generic classes).

- **Spec side:** six Claude Opus 5.6 agents, one per group, read the old files and wrote `cleanroom/Screen-*.md` and stubs. No code, no private names and no
  quoted Mission Planner texts in the specs. The lead (Claude Opus 5.6, had seen the old files) decided the open points in
  [SCREENS-DECISIONS.md](cleanroom/SCREENS-DECISIONS.md).
- **Clean side:** six Claude Sonnet 5.6 agents, one per group, each in its own copy of a workspace without git history, old files, `gui.md`, prototype,
  audits, test reports or comments naming Mission Planner (left: the note "Not derived from ..." in the generated message file, the trademark
  sentence in *About*, the repository name in a User-Agent, three unit-test names). All targets of all groups were stubs. 218 files, SHA-256 in
  [B7-workspace.sha256](cleanroom/B7-workspace.sha256). What each read, web pages included, is in `cleanroom/LOG-Screens-<Group>.md`.
- **Deviations from the process:** the workspace was made before two unit-test files were trimmed, so the copies of five groups still held one broken
  test file (`NewCodeEdgeTests.swift`, without its tuning tests); the hash list is of the corrected workspace. The specs state the name of the old model
  in one sentence each; it was replaced in the workspace.
- **Tuning calculator:** the values for 5, 10, 20 and 30 inch have a public ArduPilot source, named in the file; sizes between them are interpolated by the app and
  it says so. Values without a source are no longer suggested.
- **Comparison of old and new** (`tools/cleanroom_compare.py`, comments left out; files that were split are joined again):

| File | Old lines | New lines | Identical long lines (>= 40 characters) | Longest identical block |
|---|---:|---:|---:|---:|
| `App/UI/HUDView.swift` | 155 | 263 | 0 of 135 (0%) | 17 |
| `App/UI/HUDCard.swift` | 163 | 116 | 8 of 47 (17%) | 5 |
| `App/UI/LeftSetpointOverlay.swift` | 284 | 291 | 10 of 148 (6%) | 4 |
| `App/UI/TelemetryViews.swift` | 119 | 234 | 0 of 111 (0%) | 2 |
| `App/UI/GraphView.swift` | 63 | 147 | 1 of 48 (2%) | 2 |
| `App/UI/RootView.swift` | 462 | 623 | 27 of 201 (13%) | 6 |
| `App/Map/MapCanvas.swift` | 621 | 859 | 22 of 381 (5%) | 10 |
| `App/UI/ActionsView.swift` | 168 | 288 | 7 of 129 (5%) | 6 |
| `App/UI/FlightDataTabs.swift` | 150 | 364 | 4 of 180 (2%) | 2 |
| `App/UI/GimbalView.swift` | 44 | 56 | 2 of 31 (6%) | 2 |
| `App/UI/JoystickView.swift` | 30 | 47 | 1 of 15 (6%) | 4 |
| `App/UI/InspectorView.swift` | 81 | 96 | 0 of 44 (0%) | 2 |
| `App/UI/LogReviewView.swift` | 231 | 240 | 5 of 101 (4%) | 4 |
| `App/Control/ControlView.swift` | 69 | 106 | 1 of 49 (2%) | 3 |
| `App/UI/SetupView.swift` | 847 | 1186 | 34 of 509 (6%) | 5 |
| `App/UI/SetupExtraPages.swift` | 170 | 136 | 7 of 54 (12%) | 3 |
| `App/UI/RoverSetupPage.swift` | 55 | 52 | 1 of 27 (3%) | 1 |
| `App/UI/SubSetupPage.swift` | 37 | 46 | 2 of 18 (11%) | 3 |
| `App/UI/SetupMotorDirPage.swift` | 117 | 135 | 3 of 69 (4%) | 2 |
| `App/UI/PlanView.swift` | 692 | 998 | 39 of 395 (9%) | 6 |
| `App/Map/TileCache.swift` | 204 | 282 | 15 of 136 (11%) | 7 |
| `App/UI/ParametersView.swift` | 304 | 395 | 19 of 137 (13%) | 3 |
| `App/UI/ParamEditViews.swift` | 194 | 258 | 9 of 116 (7%) | 9 |
| `App/UI/SetupBackupsPage.swift` | 117 | 167 | 3 of 77 (3%) | 2 |
| `Packages/MAVLinkKit/Sources/MAVLinkKit/InitialTune.swift` | 69 | 71 | 5 of 49 (10%) | 5 |

  The longest identical blocks are declarations that other files use (initialisers of `HUDView` and `MapCanvas`, the stored names of `TileSource`),
  which the specs fix. This compares with our own old files, not with Mission Planner's source, which was not downloaded.
- **Not proven by this:** both sides are models of one maker and may have seen Mission Planner in training. A lawyer has to sign off (readiness 0.3).
- **Kept copy of the clean side's workspace:** `B7-workspace.tar.xz` (private archive) (specs, stubs and everything the clean side could see; its files
  have the hashes of the list above). The clean side's results are the target files as committed in `0cc2936`.
- **Build & PIDs tab** (not in the table because it was part of a larger file): `AcademyBuildTab.swift` shares 11 longer lines with the old
  `NoviceAcademyView.swift`, all of them layout or parameter names.
- **Same sentences:** the independent review (`testing/REVIEW_licence_cleanup.md`) found five user-visible sentences identical to the old ones that were in no spec
  (examples, not a complete search). The clean side had no access to the old files; the wording is generic. The five were reworded.
- **After the clean run** the lead changed `PlanCard`, `PlanItemEditor`, `PlanView`, `FlightDataTabs`, `TileCache`, `AcademyBuildTab` and `InitialTune` for the review and
  the tests; `git log` has the lines.

### Older files without a source header (LICENSING_AUDIT bucket F), reviewed 2026-12-27

`LICENSING_AUDIT.md` asked for a review of the files that only mention Mission Planner in a comment. The lead read `LogStore`, `ParameterStore`, `DocumentsStore`,
`CommandCenter`, `OfflineMaps`, `ConnectView`, `BLETransport` and `SetupCLIPage`. Apart from the comment in `SetupCLIPage` quoted below they cite no Mission Planner class. They are glue for iPadOS (SwiftUI publishing, files,
queues, Core Bluetooth) around the clean-room protocol package, grown out of this project's own bug reports. Nothing in them looks translated. They were **not**
rewritten, and their authors (the early sessions) had Mission Planner's source in reach, so the lawyer should know about them.

Their comments were changed on the same day (commit `51db98f`). What the old ones said:

| File | Old comment |
|---|---|
| `LogStore` | "Mission Planner: Flight Data > DataFlash Logs > Download DataFlash Log Via Mavlink ... so they open in desktop Mission Planner" |
| `OfflineMaps` | "Mission Planner's GMap Prefetch downloads a selected rectangle ... here you save a circle" |
| `ConnectView` | "the iPad equivalent of Mission Planner's top-right COM port / baud / Connect box" |
| `DocumentsStore` | "Folder names follow desktop Mission Planner's Documents\\Mission Planner layout" |
| `BLETransport` | "no Mission Planner equivalent" |
| `ParameterStore` | "saves/loads Mission Planner .param files" |
| `SetupCLIPage` | "Mission Planner's MAVLink console / ConfigRawParams are the protocol twins" |

Thirteen files made from `gui.md` had the header "REA Parity Source: gui.md ..."; it now says "Design source: gui.md ...". Who wrote `gui.md` is still open (LIC-16).

## Tidying up on 2026-12-30

No record was removed. `CLAUDE_PROMPTS.md`, the prompts the first version was made with, moved unchanged to `docs/cleanroom/history/`. The two old
generators that read Mission Planner's files (`tools/gen_param_meta.py`, `tools/gen_mission_cmds.ps1`) were deleted, as planned above; their last version is in
commit `b66b3e8`, together with `APP_STORE.md` and three finished work notes. The repository was renamed from `missionplanner-ipad` to `possumplanner`. General documents
now say "the desktop ground station"; this log, the audits and the specs keep the name Mission Planner.

## Free and open source since 2026-12-31

The app is no longer going to be sold and gets the GNU GPL, version 3 (`docs/OPEN_SOURCE.md`). The rewrite stays, and this record stays with it: it says where the code comes from. The
open question whether the rewrite is legally enough matters less now, because the GPLv3 also allows code derived from Mission Planner as long as it is named.
