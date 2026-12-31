// Tap, long press, marker drag and "the pilot moved the map". Clean-room implementation from docs/cleanroom/Screen-MapCanvas.md; see docs/CLEANROOM_LOG.md.

import MapKit
import MAVLinkKit
import UIKit

/// A marker that is being dragged, and the plan it was taken from.
struct MarkerDrag {
    let marker: CanvasMarker
    let target: MapEditTarget
    let index: Int
    let origin: CLLocationCoordinate2D
    let planVersion: Int
    /// Dropped; the move is reported on the next turn.
    var ending = false
}

extension MapCanvasCoordinator {
    func installGestures(on map: MKMapView) {
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleZoomTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleZoomTap(_:)))
        twoFingerTap.numberOfTouchesRequired = 2
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.6
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        // A double tap zooms and must not add two waypoints; a long press must not also count as a tap on release.
        tap.require(toFail: doubleTap)
        tap.require(toFail: longPress)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleHand(_:)))
        pan.allowedScrollTypesMask = .all
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handleHand(_:)))
        let rotate = UIRotationGestureRecognizer(target: self, action: #selector(handleHand(_:)))
        handRecognizers = [pan, pinch, rotate]
        for recognizer in [doubleTap, twoFingerTap, longPress, tap, pan, pinch, rotate] {
            // They only listen: MapKit keeps its own pan, zoom, rotate and marker drag.
            recognizer.cancelsTouchesInView = false
            recognizer.delaysTouchesEnded = false
            recognizer.delegate = self
            map.addGestureRecognizer(recognizer)
        }
    }

    var handIsOnMap: Bool {
        handRecognizers.contains { $0.state == .began || $0.state == .changed }
    }

    // MARK: UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let current = view, current !== map {
            // Compass and Legal link are MapKit's own controls, not places on the map.
            let name = String(describing: type(of: current))
            if current is UIControl || name.contains("Compass") || name.contains("Attribution") { return false }
            // Dragging a marker is not a pan of the map.
            if gestureRecognizer is UIPanGestureRecognizer, let marker = current as? MKAnnotationView, marker.isDraggable {
                return false
            }
            view = current.superview
        }
        return true
    }

    // MARK: actions

    private func userMovedMap() {
        DispatchQueue.main.async { [weak self] in self?.canvas.onUserPan?() }
    }

    @objc private func handleHand(_ recognizer: UIGestureRecognizer) {
        if recognizer.state == .began { userMovedMap() }
    }

    @objc private func handleZoomTap(_ recognizer: UITapGestureRecognizer) {
        if recognizer.state == .ended { userMovedMap() }
    }

    /// The place under a screen point, or nil beside the world.
    private func place(at point: CGPoint) -> GeoPoint? {
        guard let map else { return nil }
        return MapSafe.point(map.convert(point, toCoordinateFrom: map))
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let map, let p = place(at: recognizer.location(in: map)) else { return }
        canvas.onLongPress?(p)
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let map else { return }
        let point = recognizer.location(in: map)
        // A tap on a marker is never also a tap on the map: selecting must not add a waypoint under it.
        if let marker = marker(at: point) {
            if case .plan(let target, let index, _) = marker.kind { canvas.onSelect?(target, index) }
            return
        }
        guard let p = place(at: point) else { return }
        if canvas.editTarget != .none {
            canvas.onTap?(p)
        } else if let beside = place(at: CGPoint(x: point.x + 22, y: point.y)) {
            let meters = Geo.distance(p, beside)
            if meters.isFinite, meters > 0 { canvas.onInspect?(p, meters) }
        }
    }

    /// The marker under a point; plan markers win over others that lie on them.
    private func marker(at point: CGPoint) -> CanvasMarker? {
        guard let map else { return nil }
        var best: (marker: CanvasMarker, score: CGFloat)?
        for case let marker as CanvasMarker in map.annotations {
            guard let view = map.view(for: marker), !view.isHidden else { continue }
            let frame = view.convert(view.bounds, to: map)
            let area = frame.insetBy(dx: min(0, (frame.width - 32) / 2), dy: min(0, (frame.height - 32) / 2))
            guard area.contains(point) else { continue }
            var score = hypot(frame.midX - point.x, frame.midY - point.y)
            if case .plan = marker.kind {} else { score += 10_000 }
            if score < (best?.score ?? .greatestFiniteMagnitude) { best = (marker, score) }
        }
        return best?.marker
    }

    // MARK: selection and drag

    func canDrag(_ marker: CanvasMarker) -> Bool {
        if case .plan(let target, _, _) = marker.kind { return target == canvas.editTarget }
        return false
    }

    func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
        // Selection is reported by the tap; a marker does not stay selected, so it can be tapped again.
        DispatchQueue.main.async { [weak mapView, weak view] in
            guard let view, view.dragState == .none, let annotation = view.annotation else { return }
            mapView?.deselectAnnotation(annotation, animated: false)
        }
    }

    func mapView(_ mapView: MKMapView, annotationView view: MKAnnotationView,
                 didChange newState: MKAnnotationView.DragState, fromOldState oldState: MKAnnotationView.DragState) {
        switch newState {
        case .starting, .dragging:
            guard drag == nil, let marker = view.annotation as? CanvasMarker, case .plan(let target, let index, _) = marker.kind else { return }
            drag = MarkerDrag(marker: marker, target: target, index: index, origin: marker.coordinate,
                              planVersion: canvas.mission.version)
        case .ending: dropDrag()
        case .canceling: endDrag(dropped: false)
        case .none:
            if oldState == .ending { dropDrag() } else { endDrag(dropped: false) }
        default: break
        }
    }

    /// MapKit may still be writing the new coordinate while it reports the end, so it is read one turn later.
    private func dropDrag() {
        drag?.ending = true
        DispatchQueue.main.async { [weak self] in self?.endDrag(dropped: true) }
    }

    /// Safe to call twice. A drop counts only if the plan is still the one the marker was taken from.
    private func endDrag(dropped: Bool) {
        guard let drag else { return }
        self.drag = nil
        let drop = MapSafe.point(drag.marker.coordinate)
        if dropped, let drop, canvas.mission.version == drag.planVersion, canvas.editTarget == drag.target {
            canvas.onMove?(drag.target, drag.index, drop)
        } else {
            drag.marker.coordinate = drag.origin
        }
        // Draw again from the store: it may have changed during the drag, or refused the move.
        planKey = nil
        DispatchQueue.main.async { [weak self] in self?.updatePlan() }
    }
}
