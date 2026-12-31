# B-6/B2: App/Vehicle/FastTelemetry.swift

Role: a small `ObservableObject` that holds the high-rate telemetry fields so that a 10 Hz batch of ATTITUDE / VFR_HUD /
GLOBAL_POSITION_INT / RC / SERVO / VIBRATION / ESC data only invalidates the views that show them, not every view that observes
the vehicle (BUG-037 round 3). It has no behaviour of its own: `VehicleModel` is the only writer ([App-VehicleModel.md](App-VehicleModel.md)).

## 1. Public interface

All declarations are *App* (UI views, `AgentReportExporter`, `TelemetryHistory` through `VehicleModel` forwarders) and *harness*
(through the `VehicleModel` forwarders). Internal access (the app is one module). Every stored property is `@Published` and settable
from within the module (the writer is another type), with these initial values.

```
final class FastTelemetry: ObservableObject {
    @Published var roll: Double            // 0   degrees
    @Published var pitch: Double           // 0   degrees
    @Published var yaw: Double             // 0   degrees, 0..<360
    @Published var airspeed: Double        // 0   m/s
    @Published var groundspeed: Double     // 0   m/s
    @Published var heading: Double         // 0   degrees (VFR_HUD heading, as received)
    @Published var throttle: Int           // 0   percent
    @Published var altitudeMSL: Double     // 0   m
    @Published var climbRate: Double       // 0   m/s
    @Published var latitude: Double?       // nil degrees
    @Published var longitude: Double?      // nil degrees
    @Published var relativeAltitude: Double// 0   m (above home; negative below)
    @Published var trail: [GeoPoint]       // []  newest last
    @Published var rcChannels: [UInt16]    // 18 zeros, index 0 = channel 1
    @Published var rcChannelCount: Int     // 0
    @Published var servoOutputs: [UInt16]  // 16 zeros, index 0 = output 1
    @Published var vibration: [Double]     // [0, 0, 0]  X, Y, Z in m/s/s
    @Published var clipping: [UInt32]      // [0, 0, 0]  accel 0, 1, 2 clip counters
    @Published var escs: [VehicleModel.ESCInfo]   // 8 default ESCInfo values, index 0 = motor 1
    @Published var escCount: Int           // 0
    var position: GeoPoint? { get }        // non-nil only when both latitude and longitude are non-nil
    init()                                 // implicit
}
```

`GeoPoint` is the MAVLinkKit type (`latitude`, `longitude`, both `Double`). `VehicleModel.ESCInfo` is specified in the VehicleModel spec.

## 2. Behaviour

- No logic other than `position`. No clamping, no validation here; validity checks are `VehicleModel`'s job.
- `@Published` publishes on every assignment even when the value is equal, so the writer assigns array/struct values only when they changed.
  FastTelemetry must not add de-duplication (a view that needs it relies on the writer's check).
- `VehicleModel.reset()` writes the fields listed in its spec; FastTelemetry never resets itself.
- Threading: main thread only (the link manager delivers packets on the main thread).

## 3. Tests that pin it

Indirect only: harness scenarios `connect`, `nan_values`/`inf_values`/`huge_values`, `bad_latlon`, `gps_loss`, `esc_telemetry`,
`stale_after_disconnect`, `high_rate`; Catalyst UI `test_perf_highRateAndFlood`, `test_B4_escTelemetryInStatus`.
