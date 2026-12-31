// The map's state, camera, vehicle marker and delegate. Clean-room implementation from docs/cleanroom/Screen-MapCanvas.md; see docs/CLEANROOM_LOG.md.

import Combine
import MapKit
import MAVLinkKit
import SwiftUI

/// Every layer remembers what it was drawn from, so that an update that changes nothing does no MapKit work.
final class MapCanvasCoordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
    var canvas: MapCanvas
    weak var map: CanvasMapView?
    let overlays = MapOverlayStack()

    // vehicle and camera
    var vehicleMarker: CanvasMarker?
    private var vehicleKey: [UInt64]?
    private var lastYaw = 0.0
    private var didShowFirstPosition = false
    private var lastCenterID: Int?
    private var lastZoomID: Int?
    private var centredHeading: UInt64?
    private var insets: UIEdgeInsets?

    // layers (see MapLayers.swift)
    var baseKey: [String]?
    var homeMarker: CanvasMarker?
    var homeKey: [UInt64]?
    var planMarkers: [CanvasMarker] = []
    var planKey: PlanKey?
    var lineKey: LineKey?
    var trailKey: [UInt64]?
    var measureKey: [[UInt64]]?
    var previewKey: [[UInt64]]?
    var toolMarkers: [MapLayer: [CanvasMarker]] = [:]
    var zoneKey: [Int]?
    var hazardKey: [Int]?
    var trafficMarkers: [UInt32: CanvasMarker] = [:]
    var trafficTable: [UInt32: VehicleModel.Traffic] = [:]
    var trafficOwn: GeoPoint?
    var trafficHeading: UInt64 = 0

    // gestures (see MapGestures.swift)
    var handRecognizers: [UIGestureRecognizer] = []
    var drag: MarkerDrag?

    private var tileServerChanges: AnyCancellable?

    init(_ canvas: MapCanvas) {
        self.canvas = canvas
        super.init()
    }

    func attach(_ map: CanvasMapView) {
        self.map = map
        map.delegate = self
        map.isPitchEnabled = false
        map.showsCompass = true
        map.showsScale = true
        installGestures(on: map)
        map.onResize = { [weak self] in
            DispatchQueue.main.async {
                self?.updateCamera()
                self?.reportRegion()
            }
        }
        // LIC-07: an edited server or a withdrawn permission takes effect at once, also if no screen redraws.
        tileServerChanges = CustomTileServer.shared.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateBaseMap() }
        }
    }

    func update(_ canvas: MapCanvas) {
        self.canvas = canvas
        updateMargins()
        updateBaseMap()
        updateVehicle()
        updateCamera()
        updateHome()
        updatePlan()
        updateTrail()
        updateTools()
        updateZones()
        updateHazards()
        updateTraffic()
    }

    // MARK: margins (SIM-3: Apple's logo and Legal link stay visible)

    private func updateMargins() {
        guard let map else { return }
        let wanted = canvas.attributionInsets == .zero ? UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
            : canvas.attributionInsets
        guard wanted != insets else { return }
        insets = wanted
        map.layoutMargins = wanted
        recentre()
    }

    // MARK: vehicle

    var heading: Double {
        let h = map?.camera.heading ?? 0
        return h.isFinite ? h : 0
    }

    private var vehicleShape: VehicleShape {
        switch canvas.vehicle.vehicleType {
        case MAVType.groundRover.rawValue: return .rover
        case MAVType.surfaceBoat.rawValue: return .boat
        default: return .arrow
        }
    }

    private func updateVehicle() {
        guard let map else { return }
        let fix = canvas.fast.position.flatMap { MapSafe.coordinate($0) }
        let yaw = canvas.fast.yaw
        let key: [UInt64] = MapSafe.bits(fix) + [yaw.bitPattern, UInt64(canvas.vehicle.vehicleType),
                                                 canvas.vehicle.positionStale ? 1 : 0, canvas.follow ? 1 : 0]
        guard key != vehicleKey else { return }
        vehicleKey = key
        // BUG-003: a rotation is only ever built from the last finite angle.
        if yaw.isFinite { lastYaw = yaw }

        if let fix {
            if let marker = vehicleMarker {
                if MapSafe.bits(marker.coordinate) != MapSafe.bits(fix) { marker.coordinate = fix }
                if let view = map.view(for: marker) as? VehicleMarkerView { style(view) }
            } else {
                let marker = CanvasMarker(.vehicle, at: fix)
                vehicleMarker = marker
                map.addAnnotation(marker)
            }
        } else if let marker = vehicleMarker {
            map.removeAnnotation(marker)
            vehicleMarker = nil
        }
        recentre()
    }

    /// Also used for a view that MapKit creates anew, so that it is right at once.
    private func style(_ view: VehicleMarkerView) {
        let degrees = (lastYaw - heading).truncatingRemainder(dividingBy: 360)
        // BUG-015: a stale position is clearly faded.
        view.show(shape: vehicleShape, radians: degrees * .pi / 180, faded: canvas.vehicle.positionStale)
    }

    private func rotateMarkers() {
        if let marker = vehicleMarker, let view = map?.view(for: marker) as? VehicleMarkerView { style(view) }
        updateTraffic()
    }

    // MARK: camera

    private var hasSize: Bool {
        guard let map else { return false }
        return map.bounds.width > 0 && map.bounds.height > 0
    }

    private var followsVehicle: Bool { canvas.follow && vehicleMarker != nil }

    /// First position, then the parent's one-off commands.
    private func updateCamera() {
        guard let map, hasSize else { return }
        if !didShowFirstPosition, let marker = vehicleMarker {
            didShowFirstPosition = true
            showAround(MapSafe.center(marker.coordinate), on: map)
        }
        var target: CLLocationCoordinate2D?
        if let command = canvas.centerTarget, command.id != lastCenterID {
            lastCenterID = command.id
            target = MapSafe.coordinate(command.point).map { MapSafe.center($0) }
        }
        var factor: Double?
        if let command = canvas.zoomCommand, command.id != lastZoomID {
            lastZoomID = command.id
            if command.delta > 0 { factor = 0.5 }
            if command.delta < 0 { factor = 2 }
        }
        if let factor {
            let now = map.region.span
            guard let span = MapSafe.span(latitude: now.latitudeDelta * factor, longitude: now.longitudeDelta * factor),
                  let center = target ?? currentCenter(on: map) else { return }
            // While following, an animation would be cancelled by the next heading update, so the step is applied at once.
            map.setRegion(MKCoordinateRegion(center: center, span: span), animated: !followsVehicle)
        } else if let target {
            map.setCenter(target, animated: true)
        }
    }

    private func currentCenter(on map: MKMapView) -> CLLocationCoordinate2D? {
        if followsVehicle, let marker = vehicleMarker { return MapSafe.center(marker.coordinate) }
        let c = map.centerCoordinate
        return MapSafe.coordinate(latitude: c.latitude, longitude: c.longitude).map { MapSafe.center($0) }
    }

    private func showAround(_ center: CLLocationCoordinate2D, on map: MKMapView) {
        let wanted = MKCoordinateRegion(center: center, latitudinalMeters: 400, longitudinalMeters: 400).span
        guard let span = MapSafe.span(latitude: wanted.latitudeDelta, longitude: wanted.longitudeDelta) else { return }
        map.setRegion(MKCoordinateRegion(center: center, span: span), animated: false)
    }

    func recentre() {
        // Not under the pilot's fingers: that would pull the map out of their hands before Follow is off.
        guard canvas.follow, hasSize, !handIsOnMap, let map, let marker = vehicleMarker else { return }
        centredHeading = heading.bitPattern
        map.setCenter(MapSafe.center(marker.coordinate), animated: false)
    }

    /// SIM-9: nothing is reported while the map has no size.
    private func reportRegion() {
        guard let map, hasSize, canvas.regionChanged != nil else { return }
        let span = map.region.span.longitudeDelta
        guard span.isFinite, span > 0 else { return }
        let level = log2(360 * Double(map.bounds.width) / (256 * span))
        guard level.isFinite else { return }
        let zoom = Int(min(max(level, 0), 30))
        let rect = map.visibleMapRect
        // The next turn of the main loop: MapKit calls back while SwiftUI is still updating.
        DispatchQueue.main.async { [weak self] in self?.canvas.regionChanged?(rect, zoom) }
    }

    // MARK: MKMapViewDelegate

    func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
        rotateMarkers()
    }

    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
        rotateMarkers()
        if canvas.follow, centredHeading != heading.bitPattern { recentre() }
        reportRegion()
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        overlays.renderer(for: overlay)
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard let marker = annotation as? CanvasMarker else { return nil }
        switch marker.kind {
        case .vehicle:
            let view: VehicleMarkerView = dequeue(mapView, "vehicle", marker)
            style(view)
            return view
        case .traffic:
            let view: TrafficMarkerView = dequeue(mapView, "traffic", marker)
            view.show(marker)
            return view
        default:
            let view: LabelMarkerView = dequeue(mapView, "label", marker)
            view.show(marker, draggable: canDrag(marker))
            return view
        }
    }

    private func dequeue<View: CanvasMarkerView>(_ map: MKMapView, _ id: String, _ marker: CanvasMarker) -> View {
        if let view = map.dequeueReusableAnnotationView(withIdentifier: id) as? View {
            view.annotation = marker
            return view
        }
        return View(annotation: marker, reuseIdentifier: id)
    }
}
