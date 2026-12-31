// Overlay styles and the fixed layer order. Clean-room implementation from docs/cleanroom/Screen-MapCanvas.md; see docs/CLEANROOM_LOG.md.

import MapKit
import MAVLinkKit
import UIKit

/// Bottom to top. The order holds whatever was switched on last: opaque custom tiles must never cover zones or hazards.
enum MapLayer: Int {
    case tiles, hazards, zones, planAreas, planLines, trail, measure, orbit
}

struct MapStyle {
    var stroke: UIColor
    var width: CGFloat
    var fill: UIColor?
    var dash: [NSNumber]?

    static let missionLine = MapStyle(stroke: .systemTeal, width: 3)
    static let trail = MapStyle(stroke: .systemRed, width: 2)
    static let measure = MapStyle(stroke: .white, width: 2.5, dash: [8, 6])
    static let orbit = MapStyle(stroke: .systemPurple, width: 2.5, fill: UIColor.systemPurple.withAlphaComponent(0.1), dash: [8, 6])
    static let survey = MapStyle(stroke: .cyan, width: 2, fill: UIColor.cyan.withAlphaComponent(0.12))
    // Inclusion: outline with hardly any fill (fly inside). Exclusion: dashed and clearly filled (keep out).
    static let fenceInclusion = MapStyle(stroke: .systemGreen, width: 3, fill: UIColor.systemGreen.withAlphaComponent(0.05))
    static let fenceExclusion = MapStyle(stroke: .systemPink, width: 3, fill: UIColor.systemPink.withAlphaComponent(0.28), dash: [10, 5])

    static func zone(_ severity: AirspaceSeverity) -> MapStyle {
        switch severity {
        case .red: return MapStyle(stroke: .systemRed, width: 3, fill: UIColor.systemRed.withAlphaComponent(0.22))
        case .amber: return MapStyle(stroke: .systemOrange, width: 2.5, fill: UIColor.systemOrange.withAlphaComponent(0.16))
        case .yellow:
            return MapStyle(stroke: .systemYellow, width: 2, fill: UIColor.systemYellow.withAlphaComponent(0.1), dash: [6, 4])
        case .green: return MapStyle(stroke: .systemGreen, width: 1.5, fill: UIColor.systemGreen.withAlphaComponent(0.08))
        }
    }

    static func hazard(_ kind: GroundHazardKind) -> MapStyle {
        let yellow = UIColor(red: 1, green: 0.84, blue: 0, alpha: 1)
        switch kind {
        // Dashed, so a power line cannot be mistaken for the mission line.
        case .powerLine: return MapStyle(stroke: yellow, width: 3.5, fill: yellow.withAlphaComponent(0.3), dash: [10, 6])
        case .minorPowerLine: return MapStyle(stroke: yellow, width: 2.5, fill: yellow.withAlphaComponent(0.25), dash: [6, 5])
        case .railway, .mainRoad:
            return MapStyle(stroke: yellow.withAlphaComponent(0.5), width: 1.5, fill: yellow.withAlphaComponent(0.12))
        default: return MapStyle(stroke: yellow.withAlphaComponent(0.85), width: 2, fill: yellow.withAlphaComponent(0.22))
        }
    }
}

struct MapShape {
    let overlay: MKOverlay
    let style: MapStyle?

    init(_ overlay: MKOverlay, _ style: MapStyle? = nil) {
        self.overlay = overlay
        self.style = style
    }
}

/// Keeps every overlay at one MapKit level and inserts each at the place its layer belongs.
final class MapOverlayStack {
    private var layers: [ObjectIdentifier: MapLayer] = [:]
    private var styles: [ObjectIdentifier: MapStyle] = [:]
    private var shown: [MapLayer: [MKOverlay]] = [:]

    func set(_ shapes: [MapShape], on layer: MapLayer, of map: MKMapView) {
        let old = shown[layer] ?? []
        if !old.isEmpty {
            map.removeOverlays(old)
            for overlay in old {
                layers[ObjectIdentifier(overlay)] = nil
                styles[ObjectIdentifier(overlay)] = nil
            }
        }
        shown[layer] = shapes.map { $0.overlay }
        guard !shapes.isEmpty else { return }
        var index = map.overlays(in: .aboveLabels).filter {
            (layers[ObjectIdentifier($0)]?.rawValue ?? 0) <= layer.rawValue
        }.count
        for shape in shapes {
            layers[ObjectIdentifier(shape.overlay)] = layer
            styles[ObjectIdentifier(shape.overlay)] = shape.style
            map.insertOverlay(shape.overlay, at: index, level: .aboveLabels)
            index += 1
        }
    }

    func renderer(for overlay: MKOverlay) -> MKOverlayRenderer {
        if let tiles = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: tiles) }
        let renderer: MKOverlayPathRenderer
        if let lines = overlay as? MKMultiPolyline {
            renderer = MKMultiPolylineRenderer(multiPolyline: lines)
        } else if let areas = overlay as? MKMultiPolygon {
            renderer = MKMultiPolygonRenderer(multiPolygon: areas)
        } else if let line = overlay as? MKPolyline {
            renderer = MKPolylineRenderer(polyline: line)
        } else if let area = overlay as? MKPolygon {
            renderer = MKPolygonRenderer(polygon: area)
        } else if let circle = overlay as? MKCircle {
            renderer = MKCircleRenderer(circle: circle)
        } else {
            return MKOverlayRenderer(overlay: overlay)
        }
        if let style = styles[ObjectIdentifier(overlay)] {
            renderer.strokeColor = style.stroke
            renderer.lineWidth = style.width
            renderer.fillColor = style.fill
            renderer.lineDashPattern = style.dash
            renderer.lineJoin = .round
        }
        return renderer
    }
}
