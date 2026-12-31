// What the map shows besides the vehicle: base map, plan, trail, tools, zones, hazards, traffic. Clean-room implementation from docs/cleanroom/Screen-MapCanvas.md; see docs/CLEANROOM_LOG.md.

import MapKit
import MAVLinkKit
import UIKit

struct PlanKey: Equatable {
    let version: Int
    let target: MapEditTarget
}

struct LineKey: Equatable {
    let version: Int
    let home: [UInt64]
}

extension MapCanvasCoordinator {
    // MARK: base map

    func updateBaseMap() {
        guard let map else { return }
        let source = canvas.tileSource
        let server = CustomTileServer.shared
        let custom = source == .custom
        let template = custom ? source.template ?? "" : ""
        // LIC-07: the layer is rebuilt when the source, the server or the permission to cache changes.
        let key: [String] = [source.rawValue, template, custom ? server.apiKey : "", custom ? "\(server.maxZoom)" : "",
                             custom && source.allowsCaching ? "cache" : ""]
        guard key != baseKey else { return }
        baseKey = key
        switch source {
        case .appleHybrid: map.mapType = .hybrid
        case .appleImagery: map.mapType = .satellite
        case .appleStandard, .custom: map.mapType = .standard
        }
        map.pointOfInterestFilter = .excludingAll
        let tiles: [MapShape] = template.isEmpty ? [] : [MapShape(CachedTileOverlay(source: source))]
        overlays.set(tiles, on: .tiles, of: map)
    }

    // MARK: home

    /// The vehicle's own home has priority over item 0 of the plan.
    private var homeCoordinate: CLLocationCoordinate2D? {
        if let home = canvas.vehicle.home.flatMap({ MapSafe.coordinate($0) }) { return home }
        guard let first = canvas.mission.mission.first, first.hasLocation else { return nil }
        return MapSafe.coordinate(first)
    }

    func updateHome() {
        guard let map else { return }
        let home = homeCoordinate
        let key = MapSafe.bits(home)
        guard key != homeKey else { return }
        homeKey = key
        if let home {
            if let marker = homeMarker {
                marker.coordinate = home
            } else {
                let marker = CanvasMarker(.home, at: home)
                homeMarker = marker
                map.addAnnotation(marker)
            }
        } else if let marker = homeMarker {
            map.removeAnnotation(marker)
            homeMarker = nil
        }
    }

    // MARK: plan

    func updatePlan() {
        guard let map else { return }
        // A drag that ended without a word must not stop the plan from being drawn.
        if let drag, !drag.ending, (map.view(for: drag.marker)?.dragState ?? MKAnnotationView.DragState.none) == MKAnnotationView.DragState.none {
            self.drag = nil
        }
        let store = canvas.mission
        // Markers are not replaced under a finger; the drag's end draws them again.
        let markerKey = PlanKey(version: store.version, target: canvas.editTarget)
        if drag == nil, markerKey != planKey {
            planKey = markerKey
            map.removeAnnotations(planMarkers)
            planMarkers = makePlanMarkers()
            map.addAnnotations(planMarkers)
        }
        let key = LineKey(version: store.version, home: homeKey ?? [])
        if key != lineKey {
            lineKey = key
            overlays.set(planAreas(), on: .planAreas, of: map)
            overlays.set(missionLine(), on: .planLines, of: map)
        }
    }

    private func makePlanMarkers() -> [CanvasMarker] {
        let store = canvas.mission
        var out: [CanvasMarker] = []
        func add(_ target: MapEditTarget, _ index: Int, _ look: MarkerLook, _ c: CLLocationCoordinate2D?) {
            guard let c else { return }
            out.append(CanvasMarker(.plan(target, index, look), at: c))
        }
        // Item 0 is home and has its own marker.
        for (i, item) in store.mission.enumerated().dropFirst() where item.hasLocation {
            add(.mission, i, .waypoint(i), MapSafe.coordinate(item))
        }
        for (i, item) in store.fence.enumerated() {
            let excluded = item.command == MissionCmd.fencePolygonExclusion || item.command == MissionCmd.fenceCircleExclusion
            add(.fence, i, excluded ? .fenceOut(i + 1) : .fenceIn(i + 1), MapSafe.coordinate(item))
        }
        for (i, item) in store.rally.enumerated() {
            add(.rally, i, .rally(i + 1), MapSafe.coordinate(item))
        }
        for (i, point) in store.surveyPolygon.enumerated() {
            add(.survey, i, .survey(i + 1), MapSafe.coordinate(point))
        }
        return out
    }

    private func planAreas() -> [MapShape] {
        var out: [MapShape] = []
        let fence = canvas.mission.fence
        for group in MissionStore.fencePolygons(fence).groups {
            var corners = group.compactMap { MapSafe.coordinate(fence[$0]) }
            guard corners.count >= 3 else { continue }
            let excluded = fence[group.lowerBound].command == MissionCmd.fencePolygonExclusion
            out.append(MapShape(MKPolygon(coordinates: &corners, count: corners.count),
                                excluded ? .fenceExclusion : .fenceInclusion))
        }
        for item in fence where item.command == MissionCmd.fenceCircleInclusion || item.command == MissionCmd.fenceCircleExclusion {
            guard let center = MapSafe.coordinate(item), let radius = MapSafe.radius(Double(item.param1)) else { continue }
            let excluded = item.command == MissionCmd.fenceCircleExclusion
            out.append(MapShape(MKCircle(center: center, radius: radius), excluded ? .fenceExclusion : .fenceInclusion))
        }
        var survey = canvas.mission.surveyPolygon.compactMap { MapSafe.coordinate($0) }
        if survey.count >= 3 {
            out.append(MapShape(MKPolygon(coordinates: &survey, count: survey.count), .survey))
        }
        return out
    }

    /// Joins home and the places that are flown to (commands below 95).
    private func missionLine() -> [MapShape] {
        let items = canvas.mission.mission
        guard items.count > 1 else { return [] }
        var path: [CLLocationCoordinate2D] = []
        if let home = homeCoordinate { path.append(home) }
        for item in items.dropFirst() where item.command < 95 && item.hasLocation {
            if let c = MapSafe.coordinate(item) { path.append(c) }
        }
        guard path.count >= 2 else { return [] }
        return [MapShape(MKPolyline(coordinates: &path, count: path.count), .missionLine)]
    }

    // MARK: trail

    func updateTrail() {
        guard let map else { return }
        let trail = canvas.fast.trail
        // A full trail keeps its count while it moves on, so the last point is part of the key.
        let key: [UInt64] = [UInt64(trail.count)] + MapSafe.bits(trail.last)
        guard key != trailKey else { return }
        trailKey = key
        var path = trail.compactMap { MapSafe.coordinate($0) }
        let shapes: [MapShape] = path.count < 2 ? [] : [MapShape(MKPolyline(coordinates: &path, count: path.count), .trail)]
        overlays.set(shapes, on: .trail, of: map)
    }

    // MARK: distance tool and orbit preview

    func updateTools() {
        guard let map else { return }
        let measure = [MapSafe.bits(canvas.measureStart), MapSafe.bits(canvas.measureEnd)]
        if measure != measureKey {
            measureKey = measure
            let start = canvas.measureStart.flatMap { MapSafe.coordinate($0) }
            let end = canvas.measureEnd.flatMap { MapSafe.coordinate($0) }
            var markers: [CanvasMarker] = []
            if let start { markers.append(CanvasMarker(.tool(.measure("A")), at: start)) }
            if let end { markers.append(CanvasMarker(.tool(.measure("B")), at: end)) }
            var shapes: [MapShape] = []
            if let start, let end {
                var line = [start, end]
                shapes.append(MapShape(MKPolyline(coordinates: &line, count: 2), .measure))
            }
            replaceTools(markers, shapes, on: .measure, of: map)
        }
        let preview = [MapSafe.bits(canvas.previewCenter), [canvas.previewRadius.bitPattern]]
        if preview != previewKey {
            previewKey = preview
            var markers: [CanvasMarker] = []
            var shapes: [MapShape] = []
            if let center = canvas.previewCenter.flatMap({ MapSafe.coordinate($0) }) {
                markers.append(CanvasMarker(.tool(.orbit), at: center))
                if let radius = MapSafe.radius(canvas.previewRadius) {
                    shapes.append(MapShape(MKCircle(center: center, radius: radius), .orbit))
                }
            }
            replaceTools(markers, shapes, on: .orbit, of: map)
        }
    }

    private func replaceTools(_ markers: [CanvasMarker], _ shapes: [MapShape], on layer: MapLayer, of map: MKMapView) {
        map.removeAnnotations(toolMarkers[layer] ?? [])
        toolMarkers[layer] = markers
        map.addAnnotations(markers)
        overlays.set(shapes, on: layer, of: map)
    }

    // MARK: no-fly zones

    func updateZones() {
        guard let map else { return }
        // Never compare the arrays: version and switch say when they changed.
        let key = [canvas.showAirspace ? 1 : 0, canvas.showAirspace ? canvas.airspaceVersion : 0]
        guard key != zoneKey else { return }
        zoneKey = key
        overlays.set(canvas.showAirspace ? zoneShapes(canvas.airspaceZones) : [], on: .zones, of: map)
    }

    private func zoneShapes(_ zones: [AirspaceZone]) -> [MapShape] {
        var polygons: [AirspaceSeverity: [MKPolygon]] = [:]
        var circles: [AirspaceSeverity: [MKCircle]] = [:]
        for zone in zones {
            for shape in zone.shapes {
                switch shape {
                case .polygon(let corners):
                    var valid = corners.compactMap { MapSafe.coordinate($0) }
                    if valid.count >= 3 {
                        polygons[zone.severity, default: []].append(MKPolygon(coordinates: &valid, count: valid.count))
                    }
                case .circle(let center, let meters):
                    if let c = MapSafe.coordinate(center), let radius = MapSafe.radius(meters) {
                        circles[zone.severity, default: []].append(MKCircle(center: c, radius: radius))
                    }
                }
            }
        }
        // Weakest first, so red ends up on top.
        var out: [MapShape] = []
        for severity in [AirspaceSeverity.green, .yellow, .amber, .red] {
            let style = MapStyle.zone(severity)
            if let list = polygons[severity] { out.append(MapShape(MKMultiPolygon(list), style)) }
            for circle in circles[severity] ?? [] { out.append(MapShape(circle, style)) }
        }
        return out
    }

    // MARK: ground hazards

    func updateHazards() {
        guard let map else { return }
        let key = [canvas.showHazards ? 1 : 0, canvas.showHazards ? canvas.hazardVersion : 0]
        guard key != hazardKey else { return }
        hazardKey = key
        overlays.set(canvas.showHazards ? hazardShapes(canvas.hazards) : [], on: .hazards, of: map)
    }

    /// One overlay for all lines and one for all areas of a kind: a town has hundreds of hazards.
    private func hazardShapes(_ hazards: [GroundHazard]) -> [MapShape] {
        var lines: [GroundHazardKind: [MKPolyline]] = [:]
        var areas: [GroundHazardKind: [MKPolygon]] = [:]
        for hazard in hazards {
            for shape in hazard.shapes {
                switch shape {
                case .point(let point):
                    if var ring = ring(around: point, meters: 20) {
                        areas[hazard.kind, default: []].append(MKPolygon(coordinates: &ring, count: ring.count))
                    }
                case .line(let points):
                    var valid = points.compactMap { MapSafe.coordinate($0) }
                    if valid.count >= 2 {
                        lines[hazard.kind, default: []].append(MKPolyline(coordinates: &valid, count: valid.count))
                    }
                case .area(let points):
                    var valid = points.compactMap { MapSafe.coordinate($0) }
                    if valid.count >= 3 {
                        areas[hazard.kind, default: []].append(MKPolygon(coordinates: &valid, count: valid.count))
                    }
                }
            }
        }
        // Reverse order of importance, so power lines are drawn last.
        var out: [MapShape] = []
        for kind in GroundHazardKind.allCases.reversed() {
            let style = MapStyle.hazard(kind)
            if let list = areas[kind] { out.append(MapShape(MKMultiPolygon(list), style)) }
            if let list = lines[kind] { out.append(MapShape(MKMultiPolyline(list), style)) }
        }
        return out
    }

    private func ring(around point: AirspaceCoord, meters: Double) -> [CLLocationCoordinate2D]? {
        guard MapSafe.coordinate(point) != nil else { return nil }
        let origin = GeoPoint(latitude: point.lat, longitude: point.lon)
        let corners = (0..<12).compactMap { i -> CLLocationCoordinate2D? in
            let angle = Double(i) / 12 * 2 * Double.pi
            return MapSafe.coordinate(Geo.fromLocal(x: meters * sin(angle), y: meters * cos(angle), origin: origin))
        }
        return corners.count >= 3 ? corners : nil
    }

    // MARK: air traffic (BUG-039: the model limits the table)

    func updateTraffic() {
        guard let map else { return }
        let table = canvas.vehicle.traffic
        if table.isEmpty, trafficMarkers.isEmpty { return }
        let own = canvas.fast.position.flatMap { MapSafe.coordinate($0) == nil ? nil : $0 }
        let moved: Bool
        if let own, let before = trafficOwn {
            moved = Geo.distance(before, own) > 5
        } else {
            moved = (own == nil) != (trafficOwn == nil)
        }
        let turned = trafficHeading != heading.bitPattern
        guard moved || turned || table != trafficTable else { return }
        trafficTable = table
        trafficOwn = own
        trafficHeading = heading.bitPattern

        var gone: [CanvasMarker] = []
        for (id, marker) in trafficMarkers where table[id].flatMap({ MapSafe.coordinate($0.position) }) == nil {
            gone.append(marker)
            trafficMarkers[id] = nil
        }
        map.removeAnnotations(gone)

        var added: [CanvasMarker] = []
        for (id, aircraft) in table {
            guard let c = MapSafe.coordinate(aircraft.position) else { continue }
            let text = trafficText(aircraft, own: own)
            let course = aircraft.heading.isFinite ? aircraft.heading : 0
            let radians = (course - heading).truncatingRemainder(dividingBy: 360) * .pi / 180
            if let marker = trafficMarkers[id] {
                if MapSafe.bits(marker.coordinate) != MapSafe.bits(c) { marker.coordinate = c }
                if marker.text != text || marker.radians != radians {
                    marker.text = text
                    marker.radians = radians
                    (map.view(for: marker) as? TrafficMarkerView)?.show(marker)
                }
            } else {
                let marker = CanvasMarker(.traffic, at: c)
                marker.text = text
                marker.radians = radians
                trafficMarkers[id] = marker
                added.append(marker)
            }
        }
        map.addAnnotations(added)
    }

    private func trafficText(_ aircraft: VehicleModel.Traffic, own: GeoPoint?) -> String {
        var parts = [aircraft.callsign]
        if aircraft.altitude.isFinite { parts.append(String(format: "%.0f m", aircraft.altitude)) }
        if let own {
            let d = Geo.distance(own, aircraft.position)
            if d.isFinite { parts.append(d < 1000 ? String(format: "%.0f m away", d) : String(format: "%.1f km away", d / 1000)) }
        }
        return parts.joined(separator: " \u{00B7} ")
    }
}
