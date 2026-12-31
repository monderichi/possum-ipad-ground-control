# B-6: App/Link/ReplayTransport.swift (ReplayController, ReplayTransport)

File: `App/Link/ReplayTransport.swift`. Imports Foundation and MAVLinkKit (`TLogReader`, `TLogReader.Record` with `.date` and `.packet.raw`:
see [TLog.md](TLog.md)). Public sources: mavlink.io "MAVLink Log Format" (.tlog: 8-byte big-endian microsecond timestamp before each
packet), Apple Dispatch docs (DispatchSourceTimer), Foundation security-scoped resources.

The replay is a `MAVTransport` so recorded packets pass through exactly the same parser, vehicle model, HUD and map as a live link.
**Nothing is ever sent**: it must be impossible for a replay or the demo to transmit to any network or Bluetooth device.

## 1. Public interface

```
final class ReplayController: ObservableObject {                 // App (RootView ReplayBar via @EnvironmentObject), harness
    @Published private(set) var fileName: String      // ""
    @Published private(set) var loaded: Bool          // false
    @Published private(set) var playing: Bool         // false
    @Published var speed: Double                      // 1; setting it forwards to the transport (min applied there)
    @Published private(set) var position: Double      // 0...1
    @Published private(set) var elapsed: TimeInterval // 0
    @Published private(set) var duration: TimeInterval// 0
    @Published private(set) var packetCount: Int      // 0
    func playPause()
    func seek(to fraction: Double)
    // internal to the file: weak transport back-reference, reset(), update(playing:elapsed:duration:), didLoad(name:packets:duration:)
}

final class ReplayTransport: MAVTransport {                      // App (LinkManager.startReplay)
    var onReceive: ((Data) -> Void)?
    var onStateChange: ((LinkState) -> Void)?
    var onSeekBack: (() -> Void)?       // invoked on the MAIN queue after a backwards seek or a loop restart
    var loops: Bool                     // default false (demo mode sets true before open())
    let url: URL
    let controller: ReplayController
    init(url: URL, controller: ReplayController)   // also registers itself as the controller's (weak) transport
    func open(); func close(); func send(_ data: Data)   // send is a no-op
    func setSpeed(_ s: Double)
    func setPlaying(_ on: Bool)
    func seek(_ fraction: Double)
}
```
`ReplayController` is owned by `LinkManager` as `let replay`. Harness and the UI read the `@Published` values and call `playPause()` / `seek(to:)`.
Published properties are written on the **main queue only**.

## 2. Behaviour

### 2.1 open()
1. Report `.connecting("Loading <file name>")` (last path component).
2. On the transport's own serial queue (label `link.replay`): open the URL with security-scoped access (start before, stop after
   reading; needed for files picked from Files), clear the controller on the main queue (BUG-026: a failed open must not keep the previous
   file's name and length), read all records with `TLogReader`.
3. A reader/IO error reports `.failed("Couldn't read log: <error.localizedDescription>")` and stops (no timer).
4. Zero records reports `.failed("No MAVLink packets in <file name>")` and stops.
5. Otherwise, on the main queue, the controller gets the file name, packet count and duration (`loaded = true`), then report
   `.open("Replaying <file name>")`, start the 20 ms timer and start playing immediately.
- Duration = timestamp of the last record minus the first; 0 if there are fewer than two distinct stamps. `elapsed` is measured from the first record.

### 2.2 Timing (replay clock)
- A repeating timer on the transport queue fires every **20 ms**. Each tick adds `(real time since the previous tick) x speed` to the log clock
  (only while playing; the previous-tick time is refreshed on every tick and on every play/pause change so a pause does not cause a jump).
- On each tick, all records whose time offset (from the first record) is <= the log clock are delivered, **concatenated into one `Data`**,
  with `onReceive` called once per tick, at most **2000 records per tick** (excess is delivered on later ticks).
- `speed` is clamped to >= 0.1 when applied by the transport; the controller's `speed` property is what the UI binds to.
- End of file: if `loops`, restart from record 0 with the clock at 0, call `onSeekBack` on main, publish at once. Otherwise set playing false and
  publish at once (the transport stays open; the user can seek back and play again).
- `seek(fraction)`: fraction is clamped to 0...1; target = fraction x duration; the next record is the first one at or after the target
  (binary search); the clock is set to the target. If the target is earlier than the previous clock, call `onSeekBack` (main queue) so the owner
  clears the flight trail. Publishes at once.
- `setPlaying`: sets the flag, refreshes the tick time, publishes at once. `ReplayController.playPause()` toggles from the published value.
- `close()`: cancels the timer, stops playing, drops the records. Idempotent. After close nothing is delivered.

### 2.3 Publishing to the controller
`playing`, `elapsed` (log clock), `duration` are pushed to the main queue at most every 0.25 s while running, and immediately ("forced") on
open, play/pause, seek, end of file and loop. `position` = elapsed/duration clamped to <= 1, 0 when duration is 0 (BUG-026: a zero or garbage
duration must never produce a value the UI cannot convert to an integer: `elapsed` and `duration` are always finite and the ReplayBar's time
formatter must not trap).

### 2.4 Reasons / requirements
- BUG-026: failed or empty files leave the controller cleared (`loaded == false`, empty name, zero packet count and duration), and the link
  state is `.failed(...)` (LinkManager then ends replay mode, see App-LinkManager.md §2.2).
- AR-02 (App Store review has no vehicle): the demo is this transport with `loops = true`, started with a bundled recording; `send` is a no-op.
- Callbacks (`onReceive`, `onStateChange`) arrive on the transport queue; `onSeekBack` and controller writes on main.

## 3. Tests that pin it
- Harness scenario `replay` (`Scenarios.swift` F5): replay of the tlog recorded by the preceding live session drives the HUD; `playPause`, `seek(to: 0.1)`;
  a garbage file ends in a failed state with `loaded == false`, zero counts; an empty file likewise; `elapsed` and `duration` convertible to `Int`
  (probe `intConvertible`).
- UI: Replay and Demo buttons in Connect (`guarded("Replay")`, `guarded("Demo")`); no automated UI test of the transport itself.
