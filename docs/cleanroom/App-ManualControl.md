# B-6/B2: App/Control/ManualControl.swift

Role: turns a game controller or the on-screen sticks into MAVLink MANUAL_CONTROL (message 69) at 10 Hz for ArduSub and ArduRover. Opt-in per session, never persisted, switches itself off whenever
the link, the vehicle or the app state makes continued control unsafe.

Public sources: `common.xml` MANUAL_CONTROL (x, y, z, r, buttons, target; x/y/z/r are int16, "valid range -1000 to 1000", z is thrust where 0 = neutral for most vehicles);
ArduPilot ArduSub docs (MANUAL_CONTROL: x forward/back, y lateral, z throttle/heave with 500 = neutral on 0...1000, r yaw; buttons are joystick-function buttons);
ArduPilot ArduRover `GCS_MAVLINK_Rover::handle_manual_control_axes`: `y` = steering and `z` = throttle (both -1000...1000, 0 = centre/stop), `x` and `r` are not used by Rover.
Apple GameController framework (`GCController`, `GCExtendedGamepad`).

## 1. Public interface

```
final class ManualControl: ObservableObject {                 // App (LinkManager owns `manual`; ControlView); harness (Scenarios.swift)
    struct Frame: Equatable {                                 // harness compares whole frames
        var x: Int, y: Int, z: Int, r: Int                    // all default 0
        var buttons: UInt16                                   // default 0
        // memberwise init(x:y:z:r:buttons:) with those defaults
    }
    enum Kind { case sub, rover, unsupported }

    weak var vehicle: VehicleModel?                           // wiring, set by LinkManager
    var send: ((MAV.ManualControl) -> Void)?                  // wiring
    var linkActive: () -> Bool                                // wiring, default { false }

    @Published private(set) var enabled: Bool                 // false, never persisted
    @Published var gain: Double                               // persisted, default 1.0, clamped 0.1...1.0
    @Published var leftStick: CGPoint                         // .zero, x right / y up, -1...1 (the pads write them)
    @Published var rightStick: CGPoint                        // .zero
    @Published private(set) var gamepadName: String?          // nil when no extended gamepad is connected
    @Published var useGamepad: Bool                           // persisted, default true
    @Published private(set) var frame: Frame                  // the frame that is (or would be) sent, for the live bars
    var usingGamepad: Bool { get }                            // useGamepad && gamepadName != nil
    var kind: Kind { get }
    var isSupported: Bool { get }                             // kind != .unsupported

    static let deadzone: Double                               // 0.05
    static let expo: Double                                   // 0.2
    static let rate: TimeInterval                             // 0.1
    static func kind(vehicleType: UInt8) -> Kind
    static func shape(_ v: Double) -> Double

    init()
    func setEnabled(_ on: Bool)
}
```
`MAV.ManualControl` (MAVLinkKit): fields `x, y, z, r: Int16`, `buttons: UInt16`, `target: UInt8`; the initialiser used is `MAV.ManualControl(x:y:z:r:buttons:target:)`.

## 2. Behaviour

### 2.1 Persistence
UserDefaults keys: `manual.gain` (Double; missing -> 1.0; read value clamped to 0.1...1.0), `manual.useGamepad` (Bool; **missing -> true**; the key also honours a `-manual.useGamepad NO` launch argument,
which the simulator CI and tests rely on). Writing either property stores it. `enabled` is never stored.

### 2.2 Vehicle support
`kind(vehicleType:)`: firmware family of the MAV_TYPE (`MAVType.firmware`): sub -> `.sub`, rover -> `.rover`, everything else (copter, plane, tracker, unknown type) -> `.unsupported`.
Instance `kind` uses the wired vehicle's `vehicleType`; no vehicle -> `.unsupported`. Boats are ArduRover and count as `.rover`.

### 2.3 Enabling and disabling
- `setEnabled(true)`: only when not already enabled, the vehicle is supported, `vehicle.heartbeatAlive` is true and `linkActive()` is true; otherwise it does nothing (no error text).
- `setEnabled(false)` when enabled: `enabled = false` and **one neutral frame is sent immediately** (so the vehicle stops), then no more frames. Does nothing when already off.
- Automatic off (checked every loop iteration while enabled): vehicle no longer supported (type changed), heartbeat not alive, or link not active -> behaves as `setEnabled(false)` (neutral frame, then stop). It stays off when the link returns; a new explicit opt-in is required.
- App backgrounding (`UIApplication.willResignActiveNotification`) -> `setEnabled(false)`.
- Nothing is ever sent while disabled, and no frame is sent when `vehicle?.systemID` is nil.

### 2.4 Loop
A 0.1 s repeating timer (common run-loop modes, installed in `init`, invalidated in `deinit`) computes the current frame, publishes `frame` when it differs from the previous one (for the UI bars; computed even when disabled), and,
when enabled, sends it as MANUAL_CONTROL with `target` = the vehicle's system id. Game-controller connect/disconnect notifications refresh `gamepadName`. Notification observers are removed in `deinit`.

### 2.5 Inputs
Four stick axes in -1...1 with up = +1: left x, left y, right x, right y.
- Game controller (used when `useGamepad` is true **and** an extended gamepad is connected; the first controller with an extended profile is used, `gamepadName` = its vendor name or "Game controller"): left/right thumbsticks, axes as reported.
  Button bitmask (bit number = position in this list): 0 A, 1 B, 2 X, 3 Y, 4 left shoulder, 5 right shoulder, 6 menu, 7 options (0 if the pad has none), 8 d-pad up, 9 down, 10 left, 11 right, 12 left trigger,
  13 right trigger, 14 left thumbstick button, 15 right thumbstick button (0 if absent). Bit set while pressed.
- Otherwise: `leftStick` and `rightStick` (on-screen pads); buttons 0.

### 2.6 Shaping (`shape`)
Input v: **BUG-038** a non-finite value returns 0 (reason: NaN used to become full deflection through min/max clamping, which sent a runaway command). Otherwise with a = |v|: below the dead-zone (0.05) -> 0;
else n = (min(a, 1) - 0.05) / 0.95 and the result is `(1 - 0.2) * n + 0.2 * n^3`, with the sign of v (so +-1 -> +-1.0). Per axis, the shaped value is multiplied by `gain`, clamped to -1...1, multiplied by 1000 and rounded
to the nearest integer (half away from zero) giving an Int in -1000...1000.

### 2.7 Axis mapping to MANUAL_CONTROL (`compute`)
- `.sub`: x = scaled(right y) forward/back; y = scaled(right x) lateral; r = scaled(left x) yaw; z = 500 + scaled(left y) / 2 (integer division; 0...1000, 500 neutral, 1000 up); buttons as read.
- `.rover`: y = scaled(right x) steering; z = scaled(left y) throttle (-1000...1000, 0 stop); x = 0, r = 0; buttons as read.
- `.unsupported`: the all-zero frame.
- Neutral frame (sent on disable): all axes 0, except `.sub` with z = 500; buttons 0.
- On the wire each of x, y, z, r is clamped to -1000...1000 and converted to Int16.

### 2.8 Safety requirements (summary)
Opt-in per session; automatic off on link loss, heartbeat loss, type change, backgrounding, Disconnect (LinkManager calls `setEnabled(false)` first, while the transport still exists); a neutral frame on every off transition; non-finite stick input never
produces deflection; a copter or plane can never be driven (no frames, `enabled` stays false).

## 3. Tests that pin it

- Harness scenario keys: `manual_control_rover`, `manual_control_sub`, `manual_control_copter` (refused on a copter; enables on a rover; frame follows the sticks with steering y > 300 and throttle z > 900 for right x 0.5 / left y 1;
  NaN stick not full deflection; backgrounding disables; silent link disables within 9 s and stays off after the link returns), SITL `sitl_rover_manual`, `sitl_sub_manual` (released sticks produce frame (0,0,z=500 for sub / 0 for rover,0)).
- Catalyst UI: `test_SR5_roverControlTab`.
