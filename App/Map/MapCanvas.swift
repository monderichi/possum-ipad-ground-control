// The map of Fly and Plan: interface to the screens and the coordinate checks. Clean-room implementation from docs/cleanroom/Screen-MapCanvas.md; see docs/CLEANROOM_LOG.md.

import MapKit
import MAVLinkKit
import SwiftUI

enum MapEditTarget: Equatable {
    case none, mission, fence, rally, survey, circle
}

/// Draws what it is given and reports gestures. It holds no mission data and sends nothing to the vehicle.
struct MapCanvas: UIViewRepresentable {
    // BUG-037: the parents do not observe the high-rate object, so the canvas does.
    @ObservedObject var vehicle: VehicleModel
    @ObservedObject var fast: FastTelemetry
    @ObservedObject var mission: MissionStore
    var tileSource: TileSource
    var editTarget: MapEditTarget = .none
    var follow: Bool = false
    var measureStart: GeoPoint?
    var measureEnd: GeoPoint?
    var previewCenter: GeoPoint?
    var previewRadius: Double = 0
    var onTap: ((GeoPoint) -> Void)?
    var onMove: ((MapEditTarget, Int, GeoPoint) -> Void)?
    var onSelect: ((MapEditTarget, Int) -> Void)?
    var onLongPress: ((GeoPoint) -> Void)?
    var regionChanged: ((MKMapRect, Int) -> Void)?
    var attributionInsets: UIEdgeInsets = .zero
    var onUserPan: (() -> Void)?
    var zoomCommand: (id: Int, delta: Double)?
    var centerTarget: (id: Int, point: GeoPoint)?
    var airspaceZones: [AirspaceZone] = []
    var airspaceVersion: Int = 0
    var showAirspace: Bool = false
    var hazards: [GroundHazard] = []
    var hazardVersion: Int = 0
    var showHazards: Bool = false
    var onInspect: ((GeoPoint, Double) -> Void)?

    func makeCoordinator() -> MapCanvasCoordinator { MapCanvasCoordinator(self) }

    func makeUIView(context: Context) -> CanvasMapView {
        let map = CanvasMapView(frame: .zero)
        context.coordinator.attach(map)
        return map
    }

    func updateUIView(_ map: CanvasMapView, context: Context) {
        context.coordinator.update(self)
    }

    static func dismantleUIView(_ map: CanvasMapView, coordinator: MapCanvasCoordinator) {
        map.onResize = nil
        map.delegate = nil
    }
}

/// Tells the coordinator when the map gets its size: a first position cannot be shown before that.
final class CanvasMapView: MKMapView {
    var onResize: (() -> Void)?
    private var knownSize = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != knownSize else { return }
        knownSize = bounds.size
        onResize?()
    }
}

/// BUG-004: MapKit throws an exception nobody can catch for an invalid coordinate. Everything from outside goes through here.
enum MapSafe {
    static func coordinate(latitude: Double, longitude: Double) -> CLLocationCoordinate2D? {
        guard latitude.isFinite, longitude.isFinite else { return nil }
        let c = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        return CLLocationCoordinate2DIsValid(c) ? c : nil
    }

    static func coordinate(_ p: GeoPoint) -> CLLocationCoordinate2D? {
        coordinate(latitude: p.latitude, longitude: p.longitude)
    }

    static func coordinate(_ c: AirspaceCoord) -> CLLocationCoordinate2D? {
        coordinate(latitude: c.lat, longitude: c.lon)
    }

    static func point(_ c: CLLocationCoordinate2D) -> GeoPoint? {
        coordinate(latitude: c.latitude, longitude: c.longitude).map { GeoPoint(latitude: $0.latitude, longitude: $0.longitude) }
    }

    /// A plan item at exactly 0/0 has no place yet.
    static func coordinate(_ item: MissionItem) -> CLLocationCoordinate2D? {
        guard item.x != 0 || item.y != 0 else { return nil }
        return coordinate(latitude: item.latitude, longitude: item.longitude)
    }

    static func radius(_ meters: Double) -> Double? {
        meters.isFinite && meters > 0 ? min(meters, 5_000_000) : nil
    }

    /// For the centre of the view: the map projection ends near 85 degrees.
    static func center(_ c: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: min(max(c.latitude, -85), 85), longitude: c.longitude)
    }

    /// nil unless both spans are usable; limited to what a region may have.
    static func span(latitude: Double, longitude: Double) -> MKCoordinateSpan? {
        guard latitude.isFinite, longitude.isFinite, latitude > 0, longitude > 0 else { return nil }
        return MKCoordinateSpan(latitudeDelta: min(max(latitude, 0.0002), 90),
                                longitudeDelta: min(max(longitude, 0.0002), 180))
    }

    static func bits(_ c: CLLocationCoordinate2D?) -> [UInt64] {
        guard let c else { return [] }
        return [c.latitude.bitPattern, c.longitude.bitPattern]
    }

    static func bits(_ p: GeoPoint?) -> [UInt64] {
        guard let p else { return [] }
        return [p.latitude.bitPattern, p.longitude.bitPattern]
    }
}
