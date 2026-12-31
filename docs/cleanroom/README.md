# Clean-room reimplementation of MAVLinkKit (LIC-01, Option B)

> **Reading note (2026-12-31).** This record was written while the app was meant to be sold. Remarks about selling and about a lawyer date from then; the app is free now
> and under the GNU GPL, version 3. Audits, reviews and plans that it names, and the packed copy of the workspace, are in the authors' private archive.

This folder holds the **functional specifications** for the MAVLinkKit components that today mirror
Mission Planner (GPLv3) code (`docs/LICENSING_AUDIT.md` §1.2, bucket B1, plus the B-2 message table). A
different engineer (the *clean side*) reimplements each component from its spec and public sources only.
The tests are the oracle. Background and decision: `docs/LICENSING_AUDIT.md` §3 Option B, `testing/OVERNIGHT_PLAN.md`
step 4.

Caveat (state it wherever the result is described): an AI clean room is legally untested. Models may have seen
Mission Planner in training. A lawyer must sign off the clean-room record before the app is sold.

## 1. Roles

| Side | Who | May read | Must not read |
|---|---|---|---|
| **Spec side** ("dirty") | The sessions that wrote these specs. They have seen the current Swift bodies and Mission Planner-derived material. | Anything. | n/a. Their output (the specs) must contain **no code bodies**: prose, tables, protocol constants, exact public declarations and error strings only. |
| **Clean side** | Fresh agents/engineers with no prior exposure to this repo's history, Mission Planner source, or the current MAVLinkKit Swift bodies. | This folder; the stub tree described below; the unit tests, harness and SITL scenarios (they are black-box tests and stay as they are); public sources: mavlink.io, MAVLink XML (github.com/ArduPilot/mavlink or github.com/mavlink/mavlink), ArduPilot wiki/docs, Swift/Foundation docs; pymavlink **only as a running oracle** (execute it; do not copy its code). | Mission Planner source or binaries (any version); `git log`/history of this repo; the original MAVLinkKit source files; `tools/mavlink_defs.json`, `tools/dump_mavlink_defs.ps1`, `tools/make_fixtures.ps1`, `tools/gen_swift.py`, `tools/mavlink_ref.py` (a line-for-line Python twin of the dirty Swift), `Tests/MAVLinkKitTests/Fixtures/mp_packets.json`; `testing/REVIEW_*.md` and `TESTING_RESULTS.md` (they quote the dirty bodies). `testing/FIX_LOG.md` is cited by the specs only for the *reason* behind a requirement; the clean side gets the quoted reasons inside the specs, not the file. |
| **Reviewer** | The user (human) | Everything. | n/a |

## 2. Clean-side working copy

1. The spec side prepares a scratch copy of the repository **without `.git`** (for example `rsync -a --exclude .git`).
2. In that copy, every target file is replaced by a **declaration-only stub**: the exact public/internal
   declarations listed in the spec's §1, with each body replaced by `fatalError("clean-room")` (stored properties
   keep their declarations; computed properties and functions get the stub body). The dirty tools and fixtures
   listed in §1 "Must not read" are deleted from the copy.
   Test files stay functionally unchanged, but the spec side removes comments that quote old bodies or name Mission
   Planner as the source (e.g. the `REA Parity Source` lines in `DataFlashTests.swift` / `InitialTuneTests.swift`, the
   "today it traps in `MissionItem.init: …`" comment in `BreakTestRegressionTests.swift`).
3. The clean side implements each stub from the spec + public sources, then runs the suites (§4). It must not open
   the original repository path.
4. Accepted implementations are copied back over the originals on a branch (`licensing_fixes`). Each rewritten file
   starts with: `// Clean-room reimplementation from <public specs named in docs/cleanroom/<Component>.md>; see docs/CLEANROOM_LOG.md`.
   The old `// REA Parity Source:` headers disappear with the old bodies. Git history is never rewritten.

## 3. Component order

Stop at a green state at each boundary (all suites pass) before starting the next.

| Step | Component(s) | Spec file(s) | Notes |
|---|---|---|---|
| **B-2** | Generated message code + generator + fixtures | [Messages.md](Messages.md) | New generator from upstream MAVLink XML at a pinned commit; new fixtures cross-checked with pymavlink. Everything else depends on the message structs, so it goes first. |
| **B-1** | CRC, payload reader/writer, framing/parser/sender, tlog | [X25CRC.md](X25CRC.md), [MAVLinkPayload.md](MAVLinkPayload.md), [MAVLinkFraming.md](MAVLinkFraming.md), [TLog.md](TLog.md) | Wire format from mavlink.io. |
| **B-5** | Constants and initial-tune calculator | [ArduPilotConstants.md](ArduPilotConstants.md), [InitialTune.md](InitialTune.md) | Enum values from MIT XML; formulas from the ArduPilot wiki. |
| **B-4** | DataFlash `.bin` parser | [DataFlash.md](DataFlash.md) | Self-describing FMT records; ArduPilot log docs. |
| **B-3** | Parameter, command, mission and log microservices; `.param` and WPL 110 files; geo + survey grid | [ParameterProtocol.md](ParameterProtocol.md), [CommandProtocol.md](CommandProtocol.md), [MissionProtocol.md](MissionProtocol.md), [LogProtocol.md](LogProtocol.md) | mavlink.io microservices; project decisions (BUG-002, BUG-016, BUG-019, BUG-033 …) are written as requirements with their reasons. |

Out of scope here: `RateCurve.swift`, `FiniteConversion.swift` (own work), and the app layer (B-6/B-7, later specs).

## 4. Acceptance criteria

A component is accepted when **all** of the following hold:

1. **Public API identical.** The app (`App/`), the harness (`testing/harness/`) and the unit tests compile
   untouched against the new file(s). Every declaration in the spec's §1 exists with the same name, type,
   labels, default values, access level and conformances. Nothing public is added unless the spec says so.
2. **All suites green**, from a clean build:
   - MAVLinkKit unit tests: `swift test` in `Packages/MAVLinkKit` (needs Xcode), or `testing/unit/run_unit_tests.sh`
     (Command Line Tools only).
   - Harness: `python3 testing/scenarios/run.py all` (fake drone) and `python3 testing/scenarios/run.py probes`.
   - SITL: `python3 testing/scenarios/run.py sitl` (needs `testing/sitl/build_sitl.sh` once).
   - Thread sanitizer: harness built with `HARNESS_SANITIZE=thread`.
   - Catalyst UI: `testing/sim/catalyst.sh build && testing/sim/catalyst.sh uitest`.
   The pass/fail set must equal the baseline recorded before the swap. Known-bug tests (marked `known_bug` in
   `run.py`, and `testBUG_NT02_*` / `testBUG_NT06_*` in the unit suite) fail today. They may only change state if the
   spec explicitly says so.
3. **Only planned test changes.** The only test that changes is `FixtureTests` (B-2): its Mission Planner fixture file
   is replaced and its counts are updated, as [Messages.md](Messages.md) §5 specifies. No other test is edited to make a
   rewrite pass.
4. **Header + log.** File headers as in §2.4 and an entry per component in `docs/CLEANROOM_LOG.md` (date, model/person,
   inputs read, test results).

## 5. Spec format

Each `<Component>.md` has:
1. **Public interface**: the exact declarations (signatures only), each marked *App* (used by `App/` and/or the harness,
   which compile against the public API), *tests* (used by `Packages/MAVLinkKit/Tests`, which import with
   `@testable`), or *internal-only*.
2. **Behaviour**: inputs → outputs, states, timeouts, retry counts, defaults, edge cases, exact strings, ordering.
3. **Tests that pin it**: unit tests, harness scenario keys (`testing/scenarios/run.py`), SITL scenario keys.

"Rounds half away from zero" means Swift's default `rounded()` rule. "Sorted" means ascending unless stated.
Times are `TimeInterval` seconds supplied by the caller (`now`); the state machines never read a clock.

## 6. Who saw what (clean-room record)

Start of the record. Continue it in `docs/CLEANROOM_LOG.md`.

| Date | Actor | Side | Read / exposed to | Produced |
|---|---|---|---|---|
| before 2026-12-02 | All earlier sessions in this repo (every commit is `Co-Authored-By: Claude Opus 5.5`), plus the user | dirty | Mission Planner C# source and `MAVLink.dll` (per `CLAUDE_PROMPTS.md`, the `REA Parity Source` headers and `tools/dump_mavlink_defs.ps1`), all MAVLinkKit bodies | the current MAVLinkKit code |
| 2026-12-02 | Claude Opus 5.5 (`claude-opus-5-5`), spec-writer sub-agent of the overnight session | **spec (dirty)** | `docs/LICENSING_AUDIT.md`; `testing/OVERNIGHT_PLAN.md`; every current MAVLinkKit source in scope (full bodies) incl. the head of `Generated/MAVLinkMessages.swift`; all `Packages/MAVLinkKit/Tests` files; `tools/gen_swift.py`, `tools/dump_mavlink_defs.ps1`, `tools/make_fixtures.ps1`, the head of `tools/mavlink_defs.json` and `tools/make_dataflash_fixture.py`, `tools/mavlink_ref.py` (header only); grep results of App/harness usage; parts of `testing/FIX_LOG.md`, `testing/NEW_CODE_TESTS.md`, `testing/scenarios/run.py`, `testing/harness/Sources/{Scenarios,Probes}.swift`, `App/UI/InspectorView.swift`; ArduPilot's `modules/mavlink` checkout (XML, pymavlink `_pack`, `COPYING`) used to compare the current table with upstream. Did **not** open any Mission Planner source file or binary in this session. | `docs/cleanroom/*.md` (these specs) |
