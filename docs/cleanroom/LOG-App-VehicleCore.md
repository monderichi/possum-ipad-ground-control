# Clean-side log: App/Vehicle core (VehicleModel, FastTelemetry, MissionStore)

Date: 2026-12-03. Role: clean-side engineer, Claude Sonnet 5.5 (`claude-sonnet-5-5`). No Swift compiler available (Windows); files were re-read by hand only.

## Inputs read
- `docs/cleanroom/README.md`, `App-VehicleModel.md`, `App-FastTelemetry.md`, `App-MissionStore.md`; the LinkManager spec (call sites only).
- Workspace files for API and call sites: `Packages/MAVLinkKit/Sources/MAVLinkKit/{MissionProtocol,ArduPilotConstants,MAVLinkFraming,MAVLinkPayload,FiniteConversion}.swift`, `Generated/MAVLinkMessages.swift` (field names of the structs used), `App/Storage/DocumentsStore.swift`, `App/Resources/MissionCommands.json` (head only), `App/UI/PlanView.swift` and harness (grep for member usage).
- Public sources: MAVLink common.xml semantics as encoded in the generated structs; mavlink.io mission protocol. No Mission Planner or third-party GCS source, no git history, nothing outside the workspace.

## Implemented
`App/Vehicle/FastTelemetry.swift`, `App/Vehicle/VehicleModel.swift` (incl. `StatusMessage`), `App/Vehicle/MissionStore.swift` (incl. `MissionCommandInfo`, `MissionCommandCatalog`). All section 1 declarations, behaviour items and exact strings of the three specs; changed-only assignment for every `@Published` field.

## Ambiguities and decisions
1. Lock rule 2.1.3 literally ignores any heartbeat while a live lock exists, which would also ignore the locked source's own heartbeats. Decision: heartbeats from the locked (sys, comp) always update the lock state; the rule applies only to other sources.
2. Return value of `handle` for the locked source: true only if it was not alive before (dropout recovery); false while alive.
3. STATUSTEXT chunks: concatenated per `id`; a defensive cap of 32 simultaneous partial messages (cleared when exceeded) so unfinished ids cannot grow without bound.
4. `positionStale` when a position is known but no position clock exists: treated as stale.
5. `attach` also clears the guided "fly here" tracking (not in spec; harmless).
6. `addCircle`: added guards (non-finite radius returns 0; `n x turns` overflow or exceeding `WaypointFile.maxItems` gives banner "Too many items; the limit is 10000." and returns 0) because the spec's return value would otherwise be wrong when `setItems` refuses, and the multiplication could trap.
7. `save`: `/` in the file name is replaced by `-`; marked `@discardableResult`.
8. `update`: index is checked before altitude.
9. Altitude banners print the range as integers via `Int(...)` and `z` with Swift's default `Float` description.
10. `moveItems` implemented manually (no SwiftUI import) with `move(fromOffsets:toOffset:)` semantics; for the mission, `to <= 0` is treated as "targets position 0".
11. Catalogue loading searches `Bundle.main` then `Bundle.allBundles` for `MissionCommands.json`; empty on failure.

## 2026-12-12 regression check: "vehicle heartbeat within 8 s" failures

Role: clean-side engineer. No code was changed.

Read: `docs/cleanroom/App-VehicleModel.md` section 2.1.3 and this log, the current `cleanroom_app_layer` App files (byte-identical to VM branch `cr`, compared by hash after CRLF normalisation), `testing/scenarios/run.py`, harness test logs (`~/cr_scen.log`, `testing/logs/*`). The previous implementation was not read.

Finding: the failures could not be reproduced on the current rewritten code. `~/cr_scen.log` shows the failing checks as `state=Connecting TCP 127.0.0.1:5799: Connection refused (nothing listening on that port)` or `Listening on UDP`, meaning the fake drone was not yet listening or was not running when the harness connected. That is a harness/process-ordering symptom (overlapping or stale scenario runs), not a vehicle-lock fault. The lock deviation noted in decision 1 above (heartbeats from the locked source always update the lock) is not involved, since other_gcs, which exercises lock selection, passes.

Harness rebuilt from scratch on the VM. Results: accel_cal, dup_reorder, fly_here, manual_control_rover, mission_no_space, mission_oob, mission_roundtrip, nan_values, nc_bug_param_armed_midqueue, nc_statustext_burst, other_gcs: 3 of 3 PASS each, run one at a time. Sanity set connect, params, arm_disarm, link_loss, mission_roundtrip: all PASS.
