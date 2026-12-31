# B-6/B2: App/Vehicle/MessageInspector.swift

Role: the data source of the MAVLink inspector screen: for every (system id, component id, message id) seen on the link it keeps a
count, a rate over the last 5 seconds, and the last packet.

## 1. Public interface

```
struct InspectorEntry: Identifiable {                          // App (InspectorView)
    let sysID: UInt8
    let compID: UInt8
    let msgID: UInt32
    let name: String
    var count: Int                  // 0 at creation
    var rate: Double                // 0 at creation, messages per second
    var lastPacket: MAVLinkPacket?  // nil at creation
    var lastDate: Date              // Date.distantPast at creation
    var id: String { get }          // "<sysID>/<compID>/<msgID>"  (decimal)
    var source: String { get }      // "<sysID>/<compID>"
    // memberwise initialiser (sysID:compID:msgID:name:count:rate:lastPacket:lastDate:) with the defaults above
}

final class MessageInspector: ObservableObject {               // App (LinkManager owns one as `inspector`; InspectorView)
    @Published private(set) var entries: [InspectorEntry]      // [] initially
    static let window: TimeInterval                            // 5
    init()
    func record(_ p: MAVLinkPacket)
    func clear()
}
```
`MAVLinkPacket` (MAVLinkKit) provides `systemID`, `componentID`, `messageID`, `name`.

## 2. Behaviour

- `record` (main thread, must be cheap: dictionary update only, no decoding): the entry for key (sysID, compID, msgID) is created on first
  sight with the packet's `name`; each call increments `count`, stores the packet as `lastPacket` and `Date()` as `lastDate`, and marks
  the inspector dirty.
- Publishing: a timer on the main run loop (common modes, so it keeps firing while the user scrolls) fires every **0.25 s** from `init`
  and is invalidated in `deinit`. Each firing computes rates, then publishes `entries` (see below). `entries` is published at most 4 times a second.
- **Rate** (requirement: a window average, not an exponential average, because bursty streams such as 1 Hz heartbeats or ATTITUDE batched
  over a narrow ExpressLRS link read far too low with the latter): for every key keep samples (time, cumulative count) taken at each timer
  firing; drop samples older than `window` (5 s) relative to now; when at least two samples remain with distinct times,
  `rate = (newest count - oldest count) / max(newest time - oldest time, 1 s)`. Any rate below 0.01 is stored as 0.
  A key with no new packets therefore decays to 0 within 5 s, and a steady 1 Hz stream reads about 1.0.
- Publish rule: publish when new packets were recorded since the last publish, or when any entry still has a non-zero rate. Requirement
  (reason: a stream that stops must show 0, not its last non-zero rate): the publish in which an entry's rate becomes 0 must also happen,
  even if nothing else is active.
- Order of `entries`: ascending by sysID, then compID, then msgID.
- `clear()`: forgets all entries, counts, samples and the dirty flag, and publishes an empty `entries` immediately.
- No upper bound on distinct keys is imposed (real links carry a few hundred); memory per key is bounded by the 5 s sample window.
- `InspectorEntry.id` must be unique per key (SwiftUI list identity).

## 3. Tests that pin it

No unit test. Catalyst UI `test_SC13_inspector`; harness exercises `record` through `LinkManager` in every scenario
(`connect`, `high_rate`, `statustext_flood`, `long_session`) and `probe:fuzz_pipeline` (must not trap on arbitrary packets).
