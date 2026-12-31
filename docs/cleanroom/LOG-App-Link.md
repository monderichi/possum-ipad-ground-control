# Clean-room log: App/Link (Transport, NetworkTransports, ReplayTransport, LinkManager)

Date: 2026-12-03. Role: clean side. Model: Claude Sonnet 5.5 (`claude-sonnet-5-5`).

## Inputs read
Workspace only: `docs/cleanroom/README.md`, `App-Transport.md`, `App-NetworkTransports.md`, `App-ReplayTransport.md`, `App-LinkManager.md`,
the §1 interfaces of `App-VehicleModel.md`, `App-CalibrationStore.md`, `App-MissionStore.md`, `App-SpeechAlerts.md`, `App-TelemetryHistory.md`,
`App-MessageInspector.md`, `App-ManualControl.md`, `App-PlannerSettings.md`; consumers `App/Link/ELRSBackpack.swift`, `App/Link/BLETransport.swift`
(declarations), `App/Vehicle/{CommandCenter,ParameterStore,LogStore}.swift` (signatures only), `App/Storage/DocumentsStore.swift` (`tlogs`),
MAVLinkKit sources in the workspace (`MAVLinkFraming.swift`, `TLog.swift`, `ArduPilotConstants.swift`, `MAVLinkPayload.swift`, generated message structs),
harness/UI call sites (grep). Public sources relied on from knowledge (no pages fetched): Apple Network/Foundation/Dispatch/Combine docs, mavlink.io, ExpressLRS Backpack docs.
Nothing under the original repository path or git history was opened.

## Implemented
`App/Link/Transport.swift`, `NetworkTransports.swift`, `ReplayTransport.swift`, `LinkManager.swift`, all §1 declarations and §2 behaviour, exact strings included.

## Ambiguities resolved
- LinkKind raw values: spec gives them as `UDP listen`, `UDP connect`, `TCP`, `ExpressLRS WiFi`, `4G / Internet`, `Bluetooth LE` (UI test uses `-link.kind TCP`).
- `.cancelled` of UDPListen vs "no state after close": close clears `listener` first and the handler ignores callbacks from a listener that is no longer current, so nothing is reported after close.
- NWClientTransport invalid host/port: reported from the transport queue (async), not synchronously on the caller's thread; port 0 counts as invalid. `localPort` 0 is treated as unset.
- NWClientTransport.close also bumps the generation so any pending retry is dropped.
- ELRS `.connecting("Reading backpack settings from <host>…")` is used literally even though `description` then reads "Connecting Reading … …" (spec text is exact).
- "Reset both reference times" in the stall watchdog: `VehicleModel.lastHeartbeat` is read-only, so only `linkStartedAt` is reset to now; the reference is max(last heartbeat, linkStartedAt), which has the same effect.
- ReplayTransport: `.open` is reported and the timer started from the transport queue after the controller's `didLoad` ran on main (main hop, then back to the queue; skipped if closed meanwhile). At end of file without loops the clock is set to the duration. Entry offsets are clamped to be monotonic and finite so the binary search is valid on garbage logs.
- Controller helpers (`reset`, `update`, `didLoad`, weak `transport`) are `fileprivate`; `update` also re-guards against non-finite values (BUG-026).
- Replay seek before load / on empty list is ignored.
- `send` during a disconnect race: the transport reference is read under a lock; a queued send to a just-closed transport is dropped by that transport.
- Link-quality rule when two or more samples exist but rx + lost == 0: 0.
