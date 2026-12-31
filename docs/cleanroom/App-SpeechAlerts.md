# B-6/B2: App/Vehicle/SpeechAlerts.swift

Role: spoken alerts (AVSpeechSynthesizer) for mode changes, arm/disarm, link lost/restored, warning-or-worse STATUSTEXT, leak, and low battery. Observes `VehicleModel` through its Combine publishers.

## 1. Public interface

```
final class SpeechAlerts: ObservableObject {                   // App (LinkManager owns `speech`; RootView, SetupExtraPages); harness (reads/writes `enabled`)
    @Published var enabled: Bool                               // UserDefaults "speech.enabled", default true
    var muted: Bool                                            // false
    func suppressLinkAlerts(for seconds: TimeInterval)
    func observe(_ v: VehicleModel)
    func say(_ text: String, minInterval: TimeInterval = 2)
    init()                                                     // implicit
}
```
`StatusMessage`, `VehicleModel` published properties used: `customMode`, `armed`, `heartbeatAlive`, `messages`, `leakDetected`, `batteryRemaining`, `modeName` ([App-VehicleModel.md](App-VehicleModel.md)).

## 2. Behaviour

### 2.1 Switch and gates
- `enabled`: initial value from key `speech.enabled` (missing -> true); every change is stored; setting it false stops any ongoing speech immediately.
- `say(text, minInterval)` speaks nothing when `enabled` is false or `muted` is true. Otherwise: per exact text, remember the last time it was spoken and skip it if that was less than `minInterval` seconds ago (default 2 s); spoken string = the text with `_` replaced by a space;
  utterance rate = the system default speech rate x 1.05.
- `muted` (set by `LinkManager`): true while a `.tlog` replay runs, and around `disconnect()`/reset, so nothing is announced as if live (BUG-025). `LinkManager` resets it to false after the replay or on the next connect.
- `suppressLinkAlerts(for:)` (BUG-025: a deliberate Disconnect flips `heartbeatAlive` too and must not be announced as "Telemetry lost"): link alerts are skipped until now + `seconds`. `LinkManager` uses 2 s.

### 2.2 What is announced (`observe(vehicle)`; calling it again drops the old subscriptions first)
| trigger | spoken text | rules |
|---|---|---|
| `customMode` changes (first value ignored, duplicates ignored) | `"Mode <vehicle.modeName>"` | only if `heartbeatAlive`; delivered on the next main-queue turn so `modeName` already reflects the vehicle type |
| `armed` changes (first value ignored) | `"Armed"` / `"Disarmed"` | only if `heartbeatAlive` (review 1: `reset()` on Disconnect/Replay clears `armed`; only changes reported by the live vehicle are announced) |
| `heartbeatAlive` changes (first value ignored) | `"Link restored"` / `"Telemetry lost"` | skipped while link alerts are suppressed |
| new entries in `messages` with severity <= WARNING (MAV_SEVERITY 0...4) | the message text itself, `minInterval` **60 s** | see below |
| `leakDetected` becomes true | `"Leak detected"`, `minInterval` 20 s | |
| `batteryRemaining` changes to 0...20 | `"Battery <n> percent"` | at most once per 60 s regardless of changes (separate clock); -1 (unknown) and > 20 are silent |

STATUSTEXT rule (BUG-037 round 3): `VehicleModel` publishes STATUSTEXT in batches (at most 2 Hz). For each published array, the new messages are those ahead of the previously newest known message (the array is newest first; identity is the `StatusMessage.id`);
the newest id is remembered at `observe` time (so history that exists before observing is not spoken) and after every publish. Of the new messages keep those with severity <= WARNING, take at most the **3 newest**, and speak them oldest first
(so a flood cannot queue minutes of speech; the 60 s per-text interval stops ArduPilot's 30 s repeats of PreArm texts).
If the remembered id is no longer in the array (more than 300 new messages), all of the array counts as new, subject to the same limit of 3.

## 3. Tests that pin it

No test speaks aloud: harness `main` and the UI tests launch with `-speech.enabled false` (the harness also sets `enabled = false` after start-up, "never talk out loud on the test Mac"). Logic is covered by review only; indirectly by harness
`stale_after_disconnect`, `replay`, `battery_failsafe`, `statustext_flood`, `nc_statustext_burst`, `link_loss` (must not crash or loop when muted/disabled), Catalyst UI `test_SG2_plannerSettingsPersist`.
Clean-side obligation: the observable rules (gates, intervals, 3-message cap, ordering) must hold even though no automatic test asserts them; keep the synthesizer behind a small seam if a test is added.
