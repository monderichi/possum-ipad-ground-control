// The map's markers and their views. Clean-room implementation from docs/cleanroom/Screen-MapCanvas.md; see docs/CLEANROOM_LOG.md.

import MapKit
import UIKit

/// The letter and shape of a marker that is not the vehicle, home or traffic.
enum MarkerLook {
    case waypoint(Int), fenceIn(Int), fenceOut(Int), rally(Int), survey(Int), measure(String), orbit
}

enum VehicleShape {
    case arrow, rover, boat
}

final class CanvasMarker: NSObject, MKAnnotation {
    enum Kind {
        case vehicle, home, traffic
        /// Kind of list, index in that list.
        case plan(MapEditTarget, Int, MarkerLook)
        case tool(MarkerLook)
    }

    @objc dynamic var coordinate: CLLocationCoordinate2D
    let kind: Kind
    /// Traffic only.
    var text = ""
    var radians = 0.0

    init(_ kind: Kind, at coordinate: CLLocationCoordinate2D) {
        self.kind = kind
        self.coordinate = coordinate
        super.init()
    }
}

/// Never hidden or grouped because other markers are near.
class CanvasMarkerView: MKAnnotationView {
    required override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        clusteringIdentifier = nil
        displayPriority = .required
    }

    required init?(coder: NSCoder) { nil }

    func stack(_ priority: Float) {
        zPriority = MKAnnotationViewZPriority(rawValue: priority)
        selectedZPriority = zPriority
    }
}

final class VehicleMarkerView: CanvasMarkerView {
    private let picture = UIImageView()

    required init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        picture.frame = bounds
        picture.layer.shadowColor = UIColor.black.cgColor
        picture.layer.shadowOpacity = 0.9
        picture.layer.shadowRadius = 3
        picture.layer.shadowOffset = .zero
        addSubview(picture)
        stack(MKAnnotationViewZPriority.max.rawValue)
        isAccessibilityElement = true
        accessibilityLabel = "Vehicle"
    }

    required init?(coder: NSCoder) { nil }

    /// Only the picture turns; MapKit uses the view's own transform.
    func show(shape: VehicleShape, radians: Double, faded: Bool) {
        picture.image = Self.image(shape)
        picture.transform = CGAffineTransform(rotationAngle: CGFloat(radians))
        picture.alpha = faded ? 0.35 : 1
        accessibilityValue = faded ? "position out of date" : nil
    }

    private static let images: [VehicleShape: UIImage] = [.arrow: draw(.arrow), .rover: draw(.rover), .boat: draw(.boat)]

    private static func image(_ shape: VehicleShape) -> UIImage? { images[shape] }

    /// Seen from above with the nose up, in a fixed colour that no tint can change.
    private static func draw(_ shape: VehicleShape) -> UIImage {
        let path = UIBezierPath()
        switch shape {
        case .arrow:
            path.move(to: CGPoint(x: 22, y: 3))
            path.addLine(to: CGPoint(x: 37, y: 39))
            path.addLine(to: CGPoint(x: 22, y: 31))
            path.addLine(to: CGPoint(x: 7, y: 39))
        case .rover:
            path.move(to: CGPoint(x: 22, y: 3))
            path.addLine(to: CGPoint(x: 35, y: 18))
            path.addLine(to: CGPoint(x: 35, y: 39))
            path.addLine(to: CGPoint(x: 9, y: 39))
            path.addLine(to: CGPoint(x: 9, y: 18))
        case .boat:
            path.move(to: CGPoint(x: 22, y: 2))
            path.addQuadCurve(to: CGPoint(x: 32, y: 40), controlPoint: CGPoint(x: 40, y: 20))
            path.addLine(to: CGPoint(x: 12, y: 40))
            path.addQuadCurve(to: CGPoint(x: 22, y: 2), controlPoint: CGPoint(x: 4, y: 20))
        }
        path.close()
        path.lineWidth = 2.5
        path.lineJoinStyle = .round
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 44, height: 44))
        return renderer.image { _ in
            UIColor(red: 1, green: 0.13, blue: 0.62, alpha: 1).setFill()
            UIColor.white.setStroke()
            path.fill()
            path.stroke()
        }.withRenderingMode(.alwaysOriginal)
    }
}

/// Home, plan and tool markers: a letter or number on a coloured shape.
final class LabelMarkerView: CanvasMarkerView {
    private let label = UILabel()

    required init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        label.font = .systemFont(ofSize: 12, weight: .heavy)
        label.textAlignment = .center
        label.textColor = .white
        label.layer.borderWidth = 2
        label.layer.borderColor = UIColor.white.cgColor
        label.layer.masksToBounds = true
        label.isAccessibilityElement = false
        addSubview(label)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.6
        layer.shadowRadius = 2
        layer.shadowOffset = .zero
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { nil }

    func show(_ marker: CanvasMarker, draggable: Bool) {
        var look: MarkerLook?
        var priority: Float = 500
        switch marker.kind {
        case .plan(_, _, let value): look = value
        case .tool(let value): look = value
        default: priority = 400
        }
        // Home (no look): a green H.
        var text = "H"
        var color = UIColor(red: 0.02, green: 0.55, blue: 0.3, alpha: 1)
        var round = true
        var name = "Home"
        switch look {
        case .waypoint(let n): (text, color, name) = ("\(n)", .systemBlue, "Waypoint \(n)")
        case .fenceIn(let n): (text, color, round, name) = ("F\(n)", UIColor(red: 0.1, green: 0.45, blue: 0.2, alpha: 1), false, "Fence point \(n)")
        case .fenceOut(let n): (text, color, round, name) = ("F\(n)", UIColor(red: 0.75, green: 0.05, blue: 0.35, alpha: 1), false, "Exclusion fence point \(n)")
        case .rally(let n): (text, color, name) = ("R\(n)", .systemPurple, "Rally point \(n)")
        case .survey(let n): (text, color, round, name) = ("S\(n)", UIColor(red: 0, green: 0.45, blue: 0.55, alpha: 1), false, "Survey corner \(n)")
        case .measure(let letter): (text, color, name) = (letter, .darkGray, "Distance point \(letter)")
        case .orbit: (text, color, name) = ("O", .systemPurple, "Orbit centre")
        case nil: break
        }
        label.text = text
        label.backgroundColor = color
        let width = max(28, ceil(label.intrinsicContentSize.width) + 12)
        frame.size = CGSize(width: width, height: 28)
        label.frame = bounds
        label.layer.cornerRadius = round ? 14 : 4
        accessibilityLabel = name
        stack(priority)
        isDraggable = draggable
    }

    override func setDragState(_ newDragState: MKAnnotationView.DragState, animated: Bool) {
        super.setDragState(newDragState, animated: animated)
        switch newDragState {
        case .starting:
            transform = CGAffineTransform(scaleX: 1.4, y: 1.4)
            dragState = .dragging
        case .ending, .canceling:
            transform = .identity
            dragState = .none
        default: break
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        transform = .identity
    }
}

/// An aircraft seen from above along its course, with callsign, altitude and distance.
final class TrafficMarkerView: CanvasMarkerView {
    private let picture = UIImageView(image: TrafficMarkerView.aircraft)
    private let label = UILabel()

    required init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 32, height: 32)
        picture.frame = bounds
        addSubview(picture)
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        label.textColor = .white
        label.textAlignment = .center
        label.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        label.layer.cornerRadius = 4
        label.layer.masksToBounds = true
        addSubview(label)
        stack(450)
        isAccessibilityElement = true
        accessibilityTraits = .staticText
    }

    required init?(coder: NSCoder) { nil }

    func show(_ marker: CanvasMarker) {
        picture.transform = CGAffineTransform(rotationAngle: CGFloat(marker.radians))
        if label.text != marker.text {
            label.text = marker.text
            let size = label.intrinsicContentSize
            label.frame = CGRect(x: 16 - (size.width + 8) / 2, y: 32, width: size.width + 8, height: size.height + 2)
            accessibilityLabel = marker.text
        }
    }

    private static let aircraft: UIImage = {
        let points: [(CGFloat, CGFloat)] = [(16, 1), (19, 5), (19, 12), (31, 19), (31, 22), (19, 19), (18, 26), (22, 29), (22, 31),
                                            (16, 29), (10, 31), (10, 29), (14, 26), (13, 19), (1, 22), (1, 19), (13, 12), (13, 5)]
        let path = UIBezierPath()
        for (i, p) in points.enumerated() {
            let point = CGPoint(x: p.0, y: p.1)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.close()
        path.lineWidth = 1.5
        return UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { _ in
            UIColor.white.setFill()
            UIColor.black.setStroke()
            path.fill()
            path.stroke()
        }.withRenderingMode(.alwaysOriginal)
    }()
}
