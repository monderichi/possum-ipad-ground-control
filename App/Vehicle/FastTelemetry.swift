// Clean-room reimplementation from docs/cleanroom/App-FastTelemetry.md and public sources (Apple Foundation and Combine docs, MAVLink common.xml); see docs/CLEANROOM_LOG.md

import Foundation
import Combine
import MAVLinkKit

/// High-rate telemetry fields. Kept apart from `VehicleModel` so that a 10 Hz batch of attitude, position, RC, servo,
/// vibration and ESC data only invalidates the views that show them. `VehicleModel` is the only writer.
final class FastTelemetry: ObservableObject {
    @Published var roll: Double = 0
    @Published var pitch: Double = 0
    @Published var yaw: Double = 0
    @Published var airspeed: Double = 0
    @Published var groundspeed: Double = 0
    @Published var heading: Double = 0
    @Published var throttle: Int = 0
    @Published var altitudeMSL: Double = 0
    @Published var climbRate: Double = 0
    @Published var latitude: Double? = nil
    @Published var longitude: Double? = nil
    @Published var relativeAltitude: Double = 0
    @Published var trail: [GeoPoint] = []
    @Published var rcChannels: [UInt16] = [UInt16](repeating: 0, count: 18)
    @Published var rcChannelCount: Int = 0
    @Published var servoOutputs: [UInt16] = [UInt16](repeating: 0, count: 16)
    @Published var vibration: [Double] = [0, 0, 0]
    @Published var clipping: [UInt32] = [0, 0, 0]
    @Published var escs: [VehicleModel.ESCInfo] = [VehicleModel.ESCInfo](repeating: VehicleModel.ESCInfo(), count: 8)
    @Published var escCount: Int = 0

    /// Non-nil only when both latitude and longitude are known.
    var position: GeoPoint? {
        guard let lat = latitude, let lon = longitude else { return nil }
        return GeoPoint(latitude: lat, longitude: lon)
    }
}
