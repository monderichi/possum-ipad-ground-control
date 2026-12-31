# B-6: App/Link/LinkManager.swift (LinkManager)

File: `App/Link/LinkManager.swift`. The app-wide link owner: connects a transport, parses the byte stream, records the tlog, routes packets to the
vehicle model and the protocol stores, sends the GCS heartbeat and stream requests, and watches link health.
Public sources: mavlink.io (HEARTBEAT and GCS identity, `REQUEST_DATA_STREAM` + `MAV_DATA_STREAM`, `SET_MESSAGE_INTERVAL`, MAVLink microservices,
.tlog format), Apple Dispatch / Combine (`ObservableObject`, `@Published`) docs, ExpressLRS Backpack docs. Collaborator specs: [App-Transport.md](App-Transport.md),
[App-NetworkTransports.md](App-NetworkTransports.md), [App-ReplayTransport.md](App-ReplayTransport.md), MAVLinkKit specs ([MAVLinkFraming.md](MAVLinkFraming.md), [TLog.md](TLog.md)).
Types this class owns but that are specified elsewhere: `VehicleModel`, `ParameterStore`, `CommandCenter`, `MissionStore`, `CalibrationStore`, `SpeechAlerts`,
`LogStore`, `TelemetryHistory`, `MessageInspector`, `ManualControl`, `ELRSBackpack`/`ELRSBackpackInfo` (`App/Link/ELRSBackpack.swift`, not rewritten),
`PlannerSettings.shared`, `DocumentsStore.shared.tlogs`.

## 1. Public interface

```
final class LinkManager: ObservableObject {                      // internal; used by App (@StateObject in PossumPilotApp, @EnvironmentObject everywhere), harness
    // observable state (all @Published; written on the MAIN queue only)
    @Published private(set) var state: LinkState                 // initial .disconnected
    @Published private(set) var stats: MAVLinkParser.Stats       // initial empty Stats(); refreshed 1 Hz
    @Published private(set) var tlogURL: URL?
    @Published private(set) var bytesReceived: Int
    @Published var recordTLog: Bool                              // initial true; settable by UI toggle and harness
    @Published private(set) var isReplaying: Bool
    @Published private(set) var isDemo: Bool
    @Published private(set) var backpackInfo: ELRSBackpackInfo?
    @Published private(set) var linkQualityPct: Double?

    // owned collaborators (let), all created in init
    let vehicle: VehicleModel
    let params: ParameterStore
    let commands: CommandCenter
    let mission: MissionStore
    let calibration: CalibrationStore
    let replay: ReplayController
    let speech: SpeechAlerts
    let logs: LogStore
    let history: TelemetryHistory
    let inspector: MessageInspector
    let manual: ManualControl

    static let defaultStreamRates: [MAVDataStream: UInt16]
    static let narrowLinkStreamRates: [MAVDataStream: UInt16]
    var streamRates: [MAVDataStream: UInt16]                     // read by App/harness; default = defaultStreamRates
    static let missionMessageIDs: Set<UInt32>                    // harness (Fuzz.swift routes with it)
    static let uiBatchInterval: TimeInterval                     // 0.1
    static var demoFlightURL: URL? { get }

    init()
    func connect(kind: LinkKind, host: String, port: UInt16, localPort: UInt16 = 14550, bleDevice: UUID?, useUDP: Bool = false)
    func disconnect()
    func startReplay(url: URL, loops: Bool = false)
    func startDemo()
    func send<M: MAVLinkMessage>(_ message: M)
    func send(any message: MAVLinkMessage)
    func requestDataStreams()
}
```
Used by: `connect` by ConnectView, RootView (`MPAutoConnect` launch option, `#if` simulator/debug builds only) and the harness (`main.swift`, `NewCodeScenarios.linkStall`, which passes
`useUDP:`); `startReplay`/`startDemo` by ConnectView and harness; `missionMessageIDs` by the harness; `backpackInfo`, `bytesReceived`, `stats`, `tlogURL`,
`linkQualityPct` by Diagnostics/Telemetry/RootView; `send(...)` by the stores (through closures wired in `init`) and by UI code. Private members are free
(see §2 for the contracts they must meet). The default stream-rate tables are given in §2.4.

## 2. Behaviour

### 2.1 Queues and threading
- **main queue**: every `@Published` write, `vehicle`/store calls, timers, `connect`/`disconnect`/`startReplay`, `apply(batch)`.
- **ioQueue** (serial, label `link.io`): parsing, tlog writes, outgoing packing side effects (`send` hops here to write the tlog and call `transport.send`), UI batching.
- Transports call back on their own queues (see Transport spec); the callbacks are installed **once per transport, before `open()`**.
- **BUG-032** (Thread Sanitizer race): callbacks are never reassigned or cleared; instead two generation counters drop late callbacks from an old
  transport. `connectGeneration` (main) is bumped on every connect, replay start and disconnect; `ioGeneration` (ioQueue) is set to the
  current generation when a transport is wired and to -1 on disconnect. A state callback is applied only if its captured generation equals
  `connectGeneration`; a receive callback is processed only if its captured generation equals `ioGeneration`.
- `send` before any transport exists does nothing (no tlog entry either).

### 2.2 Lifecycle
**`connect(kind, host, port, localPort, bleDevice, useUDP)`**
1. `disconnect()` first, bump `connectGeneration`, clear `backpackInfo`.
2. Kinds other than `.elrs` open immediately (§2.3 transports).
3. `.elrs`: set `state = .connecting("Reading backpack settings from <host>…")`, then fetch the backpack settings (`ELRSBackpack.fetch`, a 3 s request timeout, off-main).
   The completion is handled on main and ignored if the generation changed (user pressed Disconnect or reconnected meanwhile).
   - Store the result in `backpackInfo` (nil if unreachable or undecodable).
   - BUG-023: if `enabled == false` -> `state = .failed("MAVLink is disabled on the backpack: set Backpack Telemetry = WiFi in the ELRS Lua")` and do **not** open. Reason: otherwise the link
     waits silently on a backpack that never sends.
   - BUG-023: remote port = backpack `ports.listen`, iPad local port = backpack `ports.send`; a value of 0, or no info at all, falls back to the typed `port` / `localPort`. Reason: ports are configurable
     on the backpack (for example send 14551) and an unset port must not be used. `useUDP` is ignored for ELRS (always UDP).
**Opening a transport** (private, shared by all kinds):
- `.udpListen`: `UDPListenTransport(port)`. `.udpConnect`: `NWClientTransport(host, port, udp, localPort: localPort)` (binds the iPad port, default 14550). `.tcp`: TCP client. `.elrs`: UDP client with
  `localPort` and `wifiOnly`. `.cellular4G`: TCP (or UDP when `useUDP`), no local port, not Wi-Fi-only (VPN/cellular routes must work), `keepalive` on (P-04). `.ble`: `BLETransport(deviceID:)`; with no device
  `state = .failed("Pick a Bluetooth device first")` and nothing opens.
- `narrowLink` is true for `.elrs`, `.ble`, `.cellular4G`; `streamRates` becomes the narrow table, else the default table.
- Reset per connection: parser reset and `pendingBytes = 0` (synchronously on ioQueue), `vehicle.reset()`, empty `stats`, `bytesReceived = 0`.
- If `recordTLog`: create a `TLogWriter` in `DocumentsStore.shared.tlogs` and publish `tlogURL`; failure leaves `tlogURL = nil` and the link still works. Both directions are logged (§2.6).
- Wire callbacks (§2.1), `speech.muted = false`, open the transport, start timers with the GCS heartbeat on.
- P-04 bookkeeping: remember `linkStartedAt`, clear the last stall restart, and watch for stalls only when the kind is `.cellular4G`.
**`disconnect()`** (must be safe to call when nothing is connected, and from any control path):
- `isDemo = false`; `manual.setEnabled(false)` first (one neutral frame while the transport still exists); bump `connectGeneration`; cancel both timers;
  `params/commands/mission/logs.detach()`; `isReplaying = false`; forget attached ids and any pending "re-download after reboot"; close the transport and drop it;
  on ioQueue: `ioGeneration = -1`, drop the pending UI batch and its "flush scheduled" flag (a fresh link must not wait on the old link's flush), close the tlog;
  `state = .disconnected`; `speech.suppressLinkAlerts(for: 2)` (BUG-025: a deliberate Disconnect is not "Telemetry lost"); `vehicle.reset()` (BUG-012: nothing may look live after Disconnect:
  ARMED, mode, attitude, battery); clear the link-quality window and `linkQualityPct = nil`.
**`startReplay(url, loops)`**: mute speech before anything else (BUG-025), `disconnect()`, bump generation, `isReplaying = true`, `narrowLink = false`, reset parser/model/stats/bytes, `tlogURL = nil`,
create a `ReplayTransport` (loops, `onSeekBack` clears the vehicle trail), wire, keep speech muted (a replay must not announce Armed or Telemetry lost as if live), open it, start timers **without** GCS heartbeat.
Nothing is attached to the stores while replaying (`vehicleAppeared` returns early) and the stores' `blockedReason` closures return the text
`Demo / replay: commands are not sent to any vehicle.` while `isReplaying` (FA-02: the user sees why a command is refused instead of timing out).
**State forwarding** (`onStateChange`): hop to main, drop if stale generation, set `state`. If the new state is `.failed` and a replay is active (BUG-026: a file that cannot be loaded ends replay mode),
call `disconnect()`, un-mute speech, and re-assign the failed state so the message stays visible.
**`startDemo()`**: no-op when the bundled `demo-flight.tlog` resource is missing; else `startReplay(url:, loops: true)` then `isDemo = true`. `demoFlightURL` = main-bundle resource `demo-flight` / `tlog`. (AR-02)

### 2.3 ELRS link design (ExpressLRS Backpack docs)
`.elrs` = UDP bound to the iPad port (backpack send port, default 14550) and connected to `host:backpack listen port` (default 10.0.0.1:14555); see NetworkTransports §3.1 and §3.6. The 1 Hz GCS heartbeat
(§2.5) is mandatory on this link: it is the first packet that lets the backpack learn the iPad's IP; before it the backpack broadcasts, which the app cannot receive. If the link stays silent
the first things to check are the real ports at `http://<backpack>/mavlink` (shown in the UI through `backpackInfo.summary`).

### 2.4 Stream rates (MAV_DATA_STREAM -> Hz)
REQUEST_DATA_STREAM overrides the autopilot's `SRn_*` rates for that port, so the table is chosen by link class.
- `defaultStreamRates`: rawSensors 2, extendedStatus 2, rcChannels 2, position 3, extra1 10, extra2 10, extra3 2.
- `narrowLinkStreamRates` (ELRS about a few kB/s shared with RC; BLE; 4G): rawSensors 0, extendedStatus 1, rcChannels 1, position 2, extra1 4, extra2 2, extra3 1. A rate of 0 sends the request with start/stop = 0 (stop).
- `requestDataStreams()`: records the time of the request; does nothing more if the vehicle's system id is unknown; otherwise sends one `REQUEST_DATA_STREAM` per table entry, in ascending `MAVDataStream.rawValue`
  order, targeted at the vehicle's system and component ids, `req_message_rate` = Hz, `start_stop` = 1 if Hz > 0 else 0.
  `streamRates` is a public var; the app may edit it between connects (it is replaced on every `connect`).

### 2.5 Timers
- **1 Hz main-queue timer** (starts immediately): (a) if enabled, send the GCS HEARTBEAT: sysid 255, compid 190 (also the sender identity for every packet), type GCS, autopilot INVALID, base_mode 0,
  custom_mode 0, system_status ACTIVE, MAVLink version 3 (some UDP bridges only forward once they have heard from us); (b) `vehicle.tick()`; (c) `PlannerSettings.shared.setConnected(vehicle.heartbeatAlive)` (keeps
  the screen awake while connected); (d) attitude watchdog; (e) stall watchdog; (f) snapshot parser stats and the received-byte counter from ioQueue and publish `stats`, `bytesReceived`, then update link quality.
- **4 Hz control timer** (first fire at 0.25 s): `params.tick()`, `commands.tick()`, `mission.tick()`, `logs.tick()`, `calibration.tick()` (BUG-021: calibration retries/timeouts need a clock).
- **Attitude watchdog**: only when not replaying, `vehicle.attitudeStale`, `commands.isAttached`, and at least 8 s since the last stream request. It re-issues `requestDataStreams()` and sets message intervals through
  `commands.setMessageInterval(<message id>, hz:)`: ATTITUDE 10 Hz (narrow 4), VFR_HUD 4 (narrow 2), GLOBAL_POSITION_INT 3 (narrow 2), SYS_STATUS 1. Reason: some autopilots ignore the legacy request
  (and the attitude stream silently stops after a reboot), and ELRS must not be swamped.
- **Stall watchdog (P-04)**: only for the 4G kind, not replaying, state `.open`, and the transport is an `NWClientTransport`. If more than 8 s passed since the later of "last heartbeat" and "link start", and more than 10 s
  since the last restart, call the transport's `restart()` and reset both reference times. Reason: after an LTE dropout a TCP connection can stay "ready" for minutes. Other kinds are never restarted by this.
- **Link quality (BUG-016)**: once per second record cumulative (packets received, packets lost); keep the last 6 samples; `linkQualityPct` = 100 x rx / (rx + lost) over the window (lost never negative), 0 if nothing
  arrived but at least two samples exist, nil with a single sample. Published only when changed.

### 2.6 Receive pipeline
On `ioQueue` (accepted only when the callback's generation equals `ioGeneration`): add the byte count to `pendingBytes`; parse; write **every parsed packet** to the tlog if open; append to the UI batch.
Outgoing messages are also written to the tlog (as raw bytes, with the same GCS identity) before being handed to the transport, both in `send` and `send(any:)`.
- **BUG-037 UI batching**: parsed packets reach the main queue in batches no more than once per `uiBatchInterval` (0.1 s, i.e. 10 Hz; an earlier 20 Hz was reduced because every batch re-renders the whole HUD/map/status tree).
  The first packet after an empty batch schedules one flush; the flush swaps the batch out and hops to main. Reason: one main-queue hop and one SwiftUI invalidation per datagram cost about 48 % CPU at 50 Hz x 8 streams.
- Batch hardening (reviews): the scheduled flush captures the generation; if the generation changed (disconnect, reconnect) it does nothing and does not touch the new link's batch or flag; on main the batch is dropped again if
  `connectGeneration` moved (a batch queued just before Disconnect must not repopulate the reset model: BUG-012/BUG-037).
- **Routing on main (`apply`)**, for each packet in order: record in `inspector`; RADIO_STATUS also goes to `vehicle.handleRadio`; every packet goes to `vehicle.handle` (returns true when a new vehicle was locked);
  STATUSTEXT text additionally goes to `calibration.noteStatusText` (BUG-021); then, only for packets whose `systemID` equals the attached system: PARAM_VALUE -> `params.handle`; COMMAND_ACK -> `commands.handle`;
  COMMAND_LONG from the vehicle -> `calibration.handle` (accelerometer calibration position requests); the six mission messages in `missionMessageIDs` -> `mission.handle`;
  LOG_ENTRY / LOG_DATA -> `logs.handle`. After the loop, if a new vehicle appeared, run `vehicleAppeared()`.
- `missionMessageIDs` = ids of MISSION_COUNT, MISSION_ITEM_INT, MISSION_ITEM, MISSION_REQUEST_INT, MISSION_REQUEST, MISSION_ACK.
- **`vehicleAppeared()`** (main; no-op while replaying or when the vehicle has no system id): the first time a (system id, component id) pair is seen, or when the pair changes (a lock moved to another component),
  attach `params`, `commands`, `mission` (with the vehicle type and `narrowLink`) and `logs`, then ask the vehicle for HOME_POSITION via `commands.requestMessage(242)`. Otherwise, if a reboot was accepted
  (`commands.onRebootAccepted` set the flag and told `params.markRebooted()`), clear the flag and `params.download()`. Always finish with `requestDataStreams()`.
  Sessions survive short dropouts (they are only detached by `disconnect`).

### 2.7 Wiring done in `init`
- `params.send`, `commands.send`, `mission.send`, `logs.send` -> `send(any:)`; `manual.send` -> `send` (typed); `commands.vehicle = vehicle` (BUG-017: state check when an ACK never arrives); `calibration.commands = commands`,
  `calibration.vehicle = vehicle`; `mission.homeProvider` = vehicle home, else its position; `params.isArmed` = `vehicle.armed` (P-11: no parameter writes while armed); `speech.observe(vehicle)`; `history.start(vehicle:)`;
  `manual.vehicle = vehicle`; `manual.linkActive` = state is active and not replaying.
- `commands.blockedReason`, `params.blockedReason`, `mission.blockedReason`, `calibration.blockedReason` all return the replay text from §2.2 while `isReplaying`, else nil.

## 3. Tests that pin it
- Harness scenario keys (`testing/scenarios/run.py`, driven through the real LinkManager): `connect`, `connect_udp_connect`, `connect_spam` (rapid connect/disconnect, BUG-032/BUG-012), `link_loss`, `link_loss_udp`, `tcp_drop` (BUG-001),
  `stale_after_disconnect` (BUG-012), `blackout`, `lossy_link`, `lossy_link_corrupt`, `high_rate` (BUG-037 CPU/UI batch), `replay` (BUG-026/BUG-013 path), `reboot` (re-download after reboot), `compid_switch`, `second_vehicle`, `other_gcs`
  (vehicle lock/attach), `params`, `params_1500`, `mission_roundtrip`, `log_download`, `accel_cal*` (COMMAND_LONG routing, BUG-021), `nc_4g_stall`, `nc_4g_stall_silent`, `nc_4g_udp_stall`, `nc_tcp_no_stall_restart` (P-04), `disconnect_mid_transfer`.
- Harness probes: `probe:elrs_backpack_json` (BUG-023 port-0 fallback), `probe:fuzz_pipeline` (routes with `missionMessageIDs`, mirrors `apply`).
- Thread-sanitizer harness build (BUG-032) over `connect_spam` and `link_loss`.
- UI tests (`testing/sim/UITests`): `test_A1_B1_launchAndConnect`, `test_B5_noHeartbeatBannerOnSilence`, `test_BUG001_tcpDropHidesBanner`, `test_BUG013_disconnectWhileArmedAsksFirst`, `test_lifecycle_backgroundForegroundKeepsLink`, `test_A2_B6_diagnostics` (backpack summary and counters).
