// Horizontal conflicts between airspace zones and a flight path, for warnings (never blocks).
// Same geometry convention as `AirspaceParser.contains`: polygon edges are straight in raw lon/lat, circles are
// great-circle radii. A leg whose longitudes differ by more than 180 degrees is split at the antimeridian.
// Altitude limits are not evaluated.

import Foundation

public struct AirspacePathPoint: Equatable {
    public let point: GeoPoint
    /// Mission item index (the row number in Plan; 0 = home).
    public let item: Int
    /// False starts a new run: no leg from the previous point.
    public let joinsPrevious: Bool

    public init(point: GeoPoint, item: Int, joinsPrevious: Bool = true) {
        self.point = point
        self.item = item
        self.joinsPrevious = joinsPrevious
    }
}

public struct AirspaceConflict: Equatable {
    public let zone: AirspaceZone
    /// Items inside the zone, plus both ends of every leg that crosses it from outside. Sorted.
    public let items: [Int]

    public init(zone: AirspaceZone, items: [Int]) {
        self.zone = zone
        self.items = items
    }
}

public struct AirspaceAhead: Equatable {
    public let zone: AirspaceZone
    public let meters: Double
}

/// Red and amber zones with bounding boxes, built once per zone list.
public struct AirspaceIndex: Sendable {
    public static let lookAheadSeconds = 30.0
    public static let lookAheadMinMeters = 100.0
    /// Below this ground speed there is no meaningful ground track.
    public static let minTrackSpeed = 0.5

    private struct Box {
        var minLat: Double
        var maxLat: Double
        var minLon: Double
        var maxLon: Double

        func overlaps(_ o: Box) -> Bool {
            minLat <= o.maxLat && maxLat >= o.minLat && minLon <= o.maxLon && maxLon >= o.minLon
        }
    }

    private struct Entry {
        let zone: AirspaceZone
        let shapes: [(shape: AirspaceShape, box: Box)]
        /// Around all shapes: most zones are rejected on this alone.
        let box: Box
    }

    /// Part of a leg that does not cross the antimeridian; t0...t1 is its share of the whole leg.
    private struct Piece {
        let lat1: Double
        let lon1: Double
        let lat2: Double
        let lon2: Double
        let t0: Double
        let t1: Double

        var box: Box {
            Box(minLat: min(lat1, lat2) - 1e-9, maxLat: max(lat1, lat2) + 1e-9,
                minLon: min(lon1, lon2) - 1e-9, maxLon: max(lon1, lon2) + 1e-9)
        }
    }

    private static let earthRadius = 6_371_000.0

    private let entries: [Entry]

    public init(zones: [AirspaceZone]) {
        var list: [Entry] = []
        for zone in zones where AirspaceConflicts.isWarningZone(zone) {
            var shapes: [(shape: AirspaceShape, box: Box)] = []
            for shape in zone.shapes {
                if let box = AirspaceIndex.box(of: shape) {
                    shapes.append((shape: shape, box: box))
                }
            }
            guard var all = shapes.first?.box else { continue }
            for s in shapes {
                all.minLat = min(all.minLat, s.box.minLat)
                all.maxLat = max(all.maxLat, s.box.maxLat)
                all.minLon = min(all.minLon, s.box.minLon)
                all.maxLon = max(all.maxLon, s.box.maxLon)
            }
            list.append(Entry(zone: zone, shapes: shapes, box: all))
        }
        // Red first, otherwise the given order.
        entries = list.filter { $0.zone.severity == .red } + list.filter { $0.zone.severity != .red }
    }

    public var isEmpty: Bool { entries.isEmpty }

    // MARK: queries

    public func zonesContaining(_ p: GeoPoint) -> [AirspaceZone] {
        guard AirspaceIndex.isValid(p) else { return [] }
        return entries.filter { contains($0, p) }.map { $0.zone }
    }

    /// Zones the path enters: a point inside, or a leg crossing or touching it although both ends are outside.
    public func conflicts(path: [AirspacePathPoint]) -> [AirspaceConflict] {
        var hits: [Set<Int>] = [Set<Int>](repeating: [], count: entries.count)
        var previousInside: [Bool] = []
        var previous: AirspacePathPoint?
        for current in path {
            guard AirspaceIndex.isValid(current.point) else {
                previous = nil
                continue
            }
            let inside = entries.map { contains($0, current.point) }
            for (k, isInside) in inside.enumerated() where isInside {
                hits[k].insert(current.item)
            }
            if current.joinsPrevious, let prev = previous {
                let pieces = AirspaceIndex.pieces(prev.point, current.point)
                for (k, entry) in entries.enumerated() where !inside[k] && !previousInside[k] {
                    if AirspaceIndex.entryFraction(entry, pieces: pieces) != nil {
                        hits[k].insert(prev.item)
                        hits[k].insert(current.item)
                    }
                }
            }
            previous = current
            previousInside = inside
        }
        var out: [AirspaceConflict] = []
        for (k, entry) in entries.enumerated() where !hits[k].isEmpty {
            out.append(AirspaceConflict(zone: entry.zone, items: hits[k].sorted()))
        }
        return out
    }

    /// Nearest red zone (not already containing `p`) on the ground track, within 30 s of flight or 100 m.
    public func redZoneAhead(from p: GeoPoint, velocityNorth vn: Double, velocityEast ve: Double) -> AirspaceAhead? {
        guard AirspaceIndex.isValid(p), abs(p.latitude) < 89, vn.isFinite, ve.isFinite else { return nil }
        let speed = (vn * vn + ve * ve).squareRoot()
        guard speed >= AirspaceIndex.minTrackSpeed, speed < 1000 else { return nil }
        let range = max(AirspaceIndex.lookAheadMinMeters, speed * AirspaceIndex.lookAheadSeconds)
        var end = Geo.fromLocal(x: ve / speed * range, y: vn / speed * range, origin: p)
        if end.longitude > 180 { end.longitude -= 360 }
        if end.longitude < -180 { end.longitude += 360 }
        end.latitude = min(90, max(-90, end.latitude))
        let pieces = AirspaceIndex.pieces(p, end)
        var best: AirspaceAhead?
        for entry in entries where entry.zone.severity == .red && !contains(entry, p) {
            guard let t = AirspaceIndex.entryFraction(entry, pieces: pieces) else { continue }
            let meters = t * range
            if let b = best, b.meters <= meters { continue }
            best = AirspaceAhead(zone: entry.zone, meters: meters)
        }
        return best
    }

    // MARK: geometry

    private static func isValid(_ p: GeoPoint) -> Bool {
        p.latitude.isFinite && p.longitude.isFinite && abs(p.latitude) <= 90 && abs(p.longitude) <= 180
    }

    private func contains(_ entry: Entry, _ p: GeoPoint) -> Bool {
        let here = Box(minLat: p.latitude, maxLat: p.latitude, minLon: p.longitude, maxLon: p.longitude)
        guard entry.box.overlaps(here) else { return false }
        return AirspaceParser.contains(lat: p.latitude, lon: p.longitude, in: entry.zone)
    }

    private static func box(of shape: AirspaceShape) -> Box? {
        switch shape {
        case .polygon(let coords):
            guard coords.count >= 3, coords.allSatisfy({ $0.lat.isFinite && $0.lon.isFinite }) else { return nil }
            var box = Box(minLat: coords[0].lat, maxLat: coords[0].lat, minLon: coords[0].lon, maxLon: coords[0].lon)
            for c in coords {
                box.minLat = min(box.minLat, c.lat)
                box.maxLat = max(box.maxLat, c.lat)
                box.minLon = min(box.minLon, c.lon)
                box.maxLon = max(box.maxLon, c.lon)
            }
            box.minLat -= 1e-9
            box.maxLat += 1e-9
            box.minLon -= 1e-9
            box.maxLon += 1e-9
            return box
        case .circle(let center, let radius):
            guard center.lat.isFinite, center.lon.isFinite, radius.isFinite, radius > 0 else { return nil }
            let dLat = radius / earthRadius * 180 / .pi * 1.01 + 1e-7
            let widest = min(89.9, abs(center.lat) + dLat)
            let dLon = dLat / cos(widest * .pi / 180)
            var box = Box(minLat: center.lat - dLat, maxLat: center.lat + dLat,
                          minLon: center.lon - dLon, maxLon: center.lon + dLon)
            if box.minLon < -180 || box.maxLon > 180 {
                box.minLon = -180
                box.maxLon = 180
            }
            return box
        }
    }

    private static func pieces(_ p: GeoPoint, _ q: GeoPoint) -> [Piece] {
        let d = q.longitude - p.longitude
        if abs(d) <= 180 {
            return [Piece(lat1: p.latitude, lon1: p.longitude, lat2: q.latitude, lon2: q.longitude, t0: 0, t1: 1)]
        }
        let unwrapped = d > 0 ? q.longitude - 360 : q.longitude + 360
        let edge: Double = d > 0 ? -180 : 180
        let span = unwrapped - p.longitude
        let t = span == 0 ? 0 : (edge - p.longitude) / span
        let lat = p.latitude + (q.latitude - p.latitude) * t
        return [Piece(lat1: p.latitude, lon1: p.longitude, lat2: lat, lon2: edge, t0: 0, t1: t),
                Piece(lat1: lat, lon1: -edge, lat2: q.latitude, lon2: q.longitude, t0: t, t1: 1)]
    }

    /// Fraction of the leg at which it first touches the zone's boundary (or circle), nil if it never does.
    private static func entryFraction(_ entry: Entry, pieces: [Piece]) -> Double? {
        for piece in pieces {
            let box = piece.box
            if !entry.box.overlaps(box) { continue }
            var best: Double?
            for item in entry.shapes where item.box.overlaps(box) {
                let t: Double?
                switch item.shape {
                case .polygon(let coords):
                    t = polygonEntry(piece, coords)
                case .circle(let center, let radius):
                    t = circleEntry(piece, center: center, radius: radius)
                }
                if let t, t < (best ?? 2) { best = t }
            }
            if let best { return piece.t0 + (piece.t1 - piece.t0) * best }
        }
        return nil
    }

    private static func polygonEntry(_ leg: Piece, _ coords: [AirspaceCoord]) -> Double? {
        let rx = leg.lon2 - leg.lon1
        let ry = leg.lat2 - leg.lat1
        let rLength = (rx * rx + ry * ry).squareRoot()
        if rLength == 0 { return nil } // a single point: `contains` decides
        var best: Double?
        var j = coords.count - 1
        for i in 0..<coords.count {
            let a = coords[j]
            let b = coords[i]
            j = i
            let sx = b.lon - a.lon
            let sy = b.lat - a.lat
            let ax = a.lon - leg.lon1
            let ay = a.lat - leg.lat1
            let denom = rx * sy - ry * sx
            let sLength = (sx * sx + sy * sy).squareRoot()
            var hit: Double?
            if abs(denom) > 1e-12 * rLength * sLength {
                let t = (ax * sy - ay * sx) / denom
                let u = (ax * ry - ay * rx) / denom
                if t >= -1e-9 && t <= 1 + 1e-9 && u >= -1e-9 && u <= 1 + 1e-9 {
                    hit = min(1, max(0, t))
                }
            } else if abs(ax * ry - ay * rx) / rLength <= 1e-9 {
                // collinear: overlap of the edge with the leg
                let t0 = (ax * rx + ay * ry) / (rLength * rLength)
                let t1 = ((ax + sx) * rx + (ay + sy) * ry) / (rLength * rLength)
                let lo = max(0, min(t0, t1))
                let hi = min(1, max(t0, t1))
                if lo <= hi { hit = lo }
            }
            if let hit, hit < (best ?? 2) { best = hit }
        }
        return best
    }

    private static func circleEntry(_ leg: Piece, center: AirspaceCoord, radius: Double) -> Double? {
        let ky = earthRadius * .pi / 180
        let kx = ky * cos(center.lat * .pi / 180)
        var dLon = (leg.lon1 - center.lon).truncatingRemainder(dividingBy: 360)
        if dLon > 180 { dLon -= 360 }
        if dLon < -180 { dLon += 360 }
        let x = dLon * kx
        let y = (leg.lat1 - center.lat) * ky
        let dx = (leg.lon2 - leg.lon1) * kx
        let dy = (leg.lat2 - leg.lat1) * ky
        let c = x * x + y * y - radius * radius
        if c <= 0 { return 0 }
        let a = dx * dx + dy * dy
        if a == 0 { return nil }
        let b = 2 * (x * dx + y * dy)
        let disc = b * b - 4 * a * c
        if disc < 0 { return nil }
        let t = (-b - disc.squareRoot()) / (2 * a)
        return (t >= 0 && t <= 1) ? t : nil
    }
}

public enum AirspaceConflicts {
    /// Same filter as the map-point card.
    public static func isWarningZone(_ zone: AirspaceZone) -> Bool {
        zone.severity == .red || zone.severity == .amber
    }

    /// The path's points plus points along each leg, at most `step` metres apart (more on very long missions, so that there
    /// are never more than about `limit` extra points). For "was this checked?": a leg can cross ground that no download
    /// covers although both its ends are covered.
    public static func samples(along path: [AirspacePathPoint], step: Double = 50, limit: Int = 2000) -> [GeoPoint] {
        func usable(_ p: GeoPoint) -> Bool { p.latitude.isFinite && p.longitude.isFinite } // Geo.distance reads NaN as far away
        func length(_ i: Int) -> Double {
            guard i > 0, path[i].joinsPrevious, usable(path[i - 1].point), usable(path[i].point) else { return 0 }
            return Geo.distance(path[i - 1].point, path[i].point)
        }
        let total = path.indices.reduce(0) { $0 + length($1) }
        let gap = max(step, total / Double(max(limit, 1)))
        var out: [GeoPoint] = []
        for i in path.indices {
            let d = length(i)
            if d > gap {
                let a = path[i - 1].point, b = path[i].point
                var dLon = b.longitude - a.longitude
                if dLon > 180 { dLon -= 360 } else if dLon < -180 { dLon += 360 } // the short way over 180 degrees
                let n = Int((d / gap).rounded(.up))
                for k in 1..<n {
                    let f = Double(k) / Double(n)
                    var lon = a.longitude + dLon * f
                    if lon > 180 { lon -= 360 } else if lon < -180 { lon += 360 }
                    out.append(GeoPoint(latitude: a.latitude + (b.latitude - a.latitude) * f, longitude: lon))
                }
            }
            out.append(path[i].point)
        }
        return out
    }

    /// The horizontal path a mission flies: home, then navigation items with a position. ROI and DO_ commands are
    /// not flown to, takeoffs climb in place (copters ignore their position), RTL adds the leg back to home and ends
    /// that run, and each active DO_JUMP adds its own leg at the end of the path.
    public static func missionPath(items: [MissionItem], home: GeoPoint?) -> [AirspacePathPoint] {
        guard items.count > 1 else { return [] }
        var start = home
        if start == nil && items[0].hasLocation {
            start = GeoPoint(latitude: items[0].latitude, longitude: items[0].longitude)
        }
        var path: [AirspacePathPoint] = []
        var last: AirspacePathPoint?
        var jumps: [(from: AirspacePathPoint, target: Int)] = []
        if let start {
            let p = AirspacePathPoint(point: start, item: 0, joinsPrevious: false)
            path.append(p)
            last = p
        }
        func fly(_ point: GeoPoint, _ item: Int) {
            let p = AirspacePathPoint(point: point, item: item, joinsPrevious: last != nil)
            path.append(p)
            last = p
        }
        for i in 1..<items.count {
            let it = items[i]
            if it.command == MissionCmd.returnToLaunch {
                if let start { fly(start, i) }
                last = nil
                continue
            }
            if it.command == MissionCmd.doJump {
                // param1 = target item, param2 = repeat count (-1 = for ever, 0 = never).
                let t = it.param1
                if let from = last, it.param2.isFinite, it.param2 != 0, t.isFinite, t >= 1, t < Float(items.count),
                   Int(t) != i {
                    jumps.append((from: from, target: Int(t)))
                }
                continue
            }
            // MAV_CMD navigation commands are below 95 (ROI and DO_ commands with a position are above).
            guard it.hasLocation, it.command < 95 else { continue }
            if it.command == MissionCmd.takeoff || it.command == vtolTakeoff { continue }
            let center = GeoPoint(latitude: it.latitude, longitude: it.longitude)
            let radius = it.command == MissionCmd.loiterTurns ? Double(abs(it.param3)) : 0
            if radius > 0 && radius <= maxLoiterRadius && abs(center.latitude) < 89 {
                for point in ring(center: center, radius: radius, from: last?.point) { fly(point, i) }
            } else {
                fly(center, i)
            }
        }
        let flown = path
        for jump in jumps {
            guard let to = flown.first(where: { $0.item >= jump.target && $0.item > 0 }) else { continue }
            path.append(AirspacePathPoint(point: jump.from.point, item: jump.from.item, joinsPrevious: false))
            path.append(AirspacePathPoint(point: to.point, item: to.item))
        }
        return path
    }

    private static let vtolTakeoff: UInt16 = 84
    private static let maxLoiterRadius = 100_000.0
    private static let ringSides = 24

    /// Closed polygon around the loiter circle: its sides touch the circle, so it errs outward (under 1 %).
    private static func ring(center: GeoPoint, radius: Double, from: GeoPoint?) -> [GeoPoint] {
        var first = 0.0
        if let from {
            let local = Geo.toLocal(from, origin: center)
            first = atan2(local.x, local.y)
        }
        let outer = radius / cos(.pi / Double(ringSides))
        return (0...ringSides).map { k -> GeoPoint in
            let bearing = first + Double(k) / Double(ringSides) * 2 * .pi
            var p = Geo.fromLocal(x: outer * sin(bearing), y: outer * cos(bearing), origin: center)
            if p.longitude > 180 { p.longitude -= 360 }
            if p.longitude < -180 { p.longitude += 360 }
            return p
        }
    }

    /// The zone's vertical limits as published, nil when it has none.
    public static func limitsText(_ zone: AirspaceZone) -> String? {
        switch (zone.lowerLimit, zone.upperLimit) {
        case let (lower?, upper?): return "limits \(lower) to \(upper)"
        case let (lower?, nil): return "lower limit \(lower)"
        case let (nil, upper?): return "upper limit \(upper)"
        default: return nil
        }
    }

    /// "home, WP 2-3, 5"
    public static func itemsText(_ items: [Int]) -> String {
        var runs: [(first: Int, last: Int)] = []
        for i in items.sorted() where i > 0 {
            if let last = runs.last, i <= last.last + 1 {
                runs[runs.count - 1].last = i
            } else {
                runs.append((first: i, last: i))
            }
        }
        var parts: [String] = []
        if items.contains(0) { parts.append("home") }
        if !runs.isEmpty {
            let text = runs.map { $0.first == $0.last ? "\($0.first)" : "\($0.first)-\($0.last)" }
            parts.append("WP " + text.joined(separator: ", "))
        }
        return parts.joined(separator: ", ")
    }

    /// "Mission enters 2 no-fly zones: A (WP 2-3); B (home, limits SFC to 400 FT)", nil without conflicts.
    public static func missionSummary(_ conflicts: [AirspaceConflict], maxListed: Int = 4) -> String? {
        guard !conflicts.isEmpty else { return nil }
        var listed: [String] = []
        for c in conflicts.prefix(maxListed) {
            var detail = itemsText(c.items)
            if let limits = limitsText(c.zone) { detail += ", " + limits }
            listed.append("\(c.zone.name) (\(detail))")
        }
        var text = listed.joined(separator: "; ")
        if conflicts.count > maxListed { text += "; and \(conflicts.count - maxListed) more" }
        let red = conflicts.filter { $0.zone.severity == .red }.count
        let kind = red == conflicts.count ? "no-fly" : (red == 0 ? "caution" : "no-fly / caution")
        let noun = conflicts.count == 1 ? "zone" : "zones"
        return "Mission enters \(conflicts.count) \(kind) \(noun): \(text)"
    }
}

/// Which zones the vehicle counts as being in, and when to say so. A zone is left only after 3 s outside (no edge
/// jitter). Each entry is announced once, when speech is available, and never within 30 s of the same zone.
public struct AirspacePresence {
    public static let exitDelay: TimeInterval = 3
    public static let minInterval: TimeInterval = 30

    private struct Held {
        var zone: AirspaceZone
        var outsideSince: Date?
        var toAnnounce: Bool
    }

    private var held: [(key: String, value: Held)] = []
    private var spoken: [String: Date] = [:]

    public init() {}

    /// Zones counted as inside, red first.
    public var zones: [AirspaceZone] {
        let all = held.map { $0.value.zone }
        return all.filter { $0.severity == .red } + all.filter { $0.severity != .red }
    }

    /// Stable across a new search, unlike the id of a custom source.
    private static func key(_ z: AirspaceZone) -> String {
        "\(z.name)|\(z.category)|\(z.lowerLimit ?? "")|\(z.upperLimit ?? "")"
    }

    /// `inside` = zones containing the fresh position; returns the ones to announce now.
    public mutating func update(inside: [AirspaceZone], now: Date, canSpeak: Bool) -> [AirspaceZone] {
        var current: [String: AirspaceZone] = [:]
        for z in inside { current[AirspacePresence.key(z)] = z }
        var next: [(key: String, value: Held)] = []
        for (key, old) in held {
            var h = old
            if let z = current[key] {
                h.zone = z
                h.outsideSince = nil
            } else {
                let since = h.outsideSince ?? now
                if now.timeIntervalSince(since) >= AirspacePresence.exitDelay { continue }
                h.outsideSince = since
            }
            next.append((key: key, value: h))
        }
        for z in inside {
            let key = AirspacePresence.key(z)
            if next.contains(where: { $0.key == key }) { continue }
            var recent = false
            if let last = spoken[key] { recent = now.timeIntervalSince(last) < AirspacePresence.minInterval }
            next.append((key: key, value: Held(zone: z, outsideSince: nil, toAnnounce: !recent)))
        }
        var announce: [AirspaceZone] = []
        if canSpeak {
            for i in next.indices where next[i].value.toAnnounce && next[i].value.outsideSince == nil {
                next[i].value.toAnnounce = false
                spoken[next[i].key] = now
                announce.append(next[i].value.zone)
            }
        }
        held = next
        return announce.filter { $0.severity == .red } + announce.filter { $0.severity != .red }
    }

    /// No fresh position: time outside has to be observed, so it starts again.
    public mutating func positionLost() {
        for i in held.indices { held[i].value.outsideSince = nil }
    }

    public mutating func reset() {
        held = []
        spoken = [:]
    }
}
