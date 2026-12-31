// Ground hazards (power lines, substations, railways, main roads, schools, ...) from OpenStreetMap data (ODbL 1.0).
// Pure logic only: the Overpass query, the reader, saved areas, and which hazards lie on a mission or near a tap.
// OpenStreetMap is made by volunteers: a missing hazard is normal, so no text here ever says an area is clear.

import Foundation

public enum GroundHazardKind: String, Codable, CaseIterable, Sendable {
    // Order = importance in lists.
    case powerLine, minorPowerLine, substation, powerPlant, windTurbine, tallStructure
    case railway, mainRoad, hospital, school, stadium, pedestrianArea

    public var title: String {
        switch self {
        case .powerLine: return "Power line"
        case .minorPowerLine: return "Local power line"
        case .substation: return "Power substation"
        case .powerPlant: return "Power plant"
        case .windTurbine: return "Wind turbine"
        case .tallStructure: return "Tower, mast or chimney"
        case .railway: return "Railway"
        case .mainRoad: return "Main road"
        case .hospital: return "Hospital"
        case .school: return "School"
        case .stadium: return "Stadium"
        case .pedestrianArea: return "Pedestrian area"
        }
    }

    /// A path this close counts as passing the hazard (OpenStreetMap positions are a few metres off).
    public var warningMeters: Double {
        switch self {
        case .powerLine: return 30
        case .windTurbine, .tallStructure: return 50
        case .minorPowerLine, .substation: return 15
        default: return 5
        }
    }

    var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    /// The hazard an OpenStreetMap object stands for; nil = not a hazard shown here.
    static func from(tags t: [String: String]) -> GroundHazardKind? {
        switch t["power"] {
        case "line": return .powerLine
        case "minor_line": return .minorPowerLine
        case "substation": return .substation
        case "plant": return .powerPlant
        case "generator" where t["generator:source"] == "wind": return .windTurbine
        default: break
        }
        if ["mast", "tower", "chimney", "communications_tower"].contains(t["man_made"] ?? "") { return .tallStructure }
        let underground = t["tunnel"].map { $0 != "no" } ?? false
        if !underground {
            if ["rail", "light_rail", "narrow_gauge", "tram"].contains(t["railway"] ?? "") { return .railway }
            if ["motorway", "trunk", "primary"].contains(t["highway"] ?? "") { return .mainRoad }
        }
        switch t["amenity"] {
        case "hospital": return .hospital
        case "school", "kindergarten", "college", "university": return .school
        default: break
        }
        if t["leisure"] == "stadium" { return .stadium }
        if t["highway"] == "pedestrian" || t["place"] == "square" { return .pedestrianArea }
        return nil
    }
}

public enum GroundHazardShape: Codable, Hashable, Sendable {
    case point(AirspaceCoord)
    case line([AirspaceCoord])
    case area([AirspaceCoord])

    var coords: [AirspaceCoord] {
        switch self {
        case .point(let c): return [c]
        case .line(let c), .area(let c): return c
        }
    }
}

public struct GroundHazard: Codable, Hashable, Identifiable, Sendable {
    /// OpenStreetMap type and number, e.g. "way/123".
    public let id: String
    public let kind: GroundHazardKind
    public let name: String?
    public let volts: Int?
    public let shapes: [GroundHazardShape]

    public init(id: String, kind: GroundHazardKind, name: String? = nil, volts: Int? = nil, shapes: [GroundHazardShape]) {
        self.id = id
        self.kind = kind
        self.name = name
        self.volts = volts
        self.shapes = shapes
    }

    /// "Power line 150 kV", "School: 3rd Primary School".
    public var label: String {
        var text = kind.title
        if let volts {
            text += volts >= 1000 ? " \(String(format: "%g", Double(volts) / 1000)) kV" : " \(volts) V"
        }
        if let name { text += ": \(name)" }
        return text
    }
}

// MARK: - Overpass

public struct GroundHazardResult: Equatable, Sendable {
    public var hazards: [GroundHazard]
    /// Why the result may be missing hazards; nil when the server sent everything it has.
    public var incompleteReason: String?
}

public enum GroundHazardParser {
    public enum ParseError: Error, Equatable { case notOverpassJSON }

    public static let maxRadiusKm = 15.0

    /// Overpass QL for the hazards in a square around `center`. `out geom` sends the shapes with the objects.
    public static func overpassQuery(center: GeoPoint, radiusKm: Double) -> String {
        let km = min(max(radiusKm.isFinite ? radiusKm : 1, 0.5), maxRadiusKm)
        let dLat = km / 111.2
        let dLon = km / (111.2 * max(cos(center.latitude * .pi / 180), 0.05))
        let box = [center.latitude - dLat, center.longitude - dLon, center.latitude + dLat, center.longitude + dLon]
            .map { String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), $0) }.joined(separator: ",")
        let filters = [
            "way[\"power\"~\"^(line|minor_line)$\"]",
            "nwr[\"power\"~\"^(substation|plant)$\"]",
            "nwr[\"power\"=\"generator\"][\"generator:source\"=\"wind\"]",
            "nwr[\"man_made\"~\"^(mast|tower|chimney|communications_tower)$\"]",
            "way[\"railway\"~\"^(rail|light_rail|narrow_gauge|tram)$\"]",
            "way[\"highway\"~\"^(motorway|trunk|primary)$\"]",
            "nwr[\"amenity\"~\"^(school|kindergarten|college|university|hospital)$\"]",
            "nwr[\"leisure\"=\"stadium\"]",
            "nwr[\"highway\"=\"pedestrian\"]",
            "nwr[\"place\"=\"square\"]",
        ]
        return "[out:json][timeout:50][maxsize:67108864];(" + filters.map { "\($0)(\(box));" }.joined() + ");out geom qt;"
    }

    public static func parse(_ data: Data) throws -> GroundHazardResult {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let elements = root["elements"] as? [[String: Any]] else { throw ParseError.notOverpassJSON }
        var out: [GroundHazard] = []
        var seen = Set<String>()
        var unreadable = 0
        for e in elements {
            guard let type = e["type"] as? String, let number = (e["id"] as? NSNumber)?.int64Value,
                  let tags = e["tags"] as? [String: String], let kind = GroundHazardKind.from(tags: tags) else { continue }
            let id = "\(type)/\(number)"
            guard seen.insert(id).inserted else { continue }
            let shapes = shapes(of: e, type: type, tags: tags, kind: kind)
            if shapes.isEmpty { unreadable += 1; continue }
            let name = (tags["name"] ?? tags["name:en"]).map { String($0.prefix(80)) }
            // "150000;20000" = several circuits: the highest counts.
            let volts = tags["voltage"]?.split(separator: ";")
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter { $0 > 0 && $0 < 2_000_000 }.max()
            out.append(GroundHazard(id: id, kind: kind, name: name, volts: volts, shapes: shapes))
        }
        var reasons: [String] = []
        // Overpass answers 200 with a remark when it ran out of time or memory.
        if let remark = root["remark"] as? String, !remark.isEmpty { reasons.append("the server stopped early") }
        if unreadable > 0 { reasons.append("\(unreadable) hazard(s) could not be read") }
        out.sort { ($0.kind.rank, $0.id) < ($1.kind.rank, $1.id) }
        return GroundHazardResult(hazards: out, incompleteReason: reasons.isEmpty ? nil : reasons.joined(separator: "; "))
    }

    private static func coord(_ any: Any?) -> AirspaceCoord? {
        guard let d = any as? [String: Any], let lat = (d["lat"] as? NSNumber)?.doubleValue,
              let lon = (d["lon"] as? NSNumber)?.doubleValue,
              lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        return AirspaceCoord(lat: lat, lon: lon)
    }

    private static func geometry(_ e: [String: Any]) -> [AirspaceCoord] {
        (e["geometry"] as? [Any] ?? []).compactMap { coord($0) }
    }

    private static func shapes(of e: [String: Any], type: String, tags: [String: String],
                               kind: GroundHazardKind) -> [GroundHazardShape] {
        switch type {
        case "node":
            return coord(e).map { [.point($0)] } ?? []
        case "way":
            let pts = geometry(e)
            guard pts.count >= 2 else { return pts.first.map { [.point($0)] } ?? [] }
            return [isArea(pts, tags: tags, kind: kind) ? .area(pts) : .line(pts)]
        case "relation":
            let members = (e["members"] as? [[String: Any]] ?? []).filter { ($0["role"] as? String) != "inner" }
            let ways = members.filter { ($0["type"] as? String) == "way" }.map { geometry($0) }.filter { $0.count >= 2 }
            return joined(ways).map { ring in ring.count >= 4 && ring.first == ring.last ? .area(ring) : .line(ring) }
        default:
            return []
        }
    }

    private static func isArea(_ pts: [AirspaceCoord], tags: [String: String], kind: GroundHazardKind) -> Bool {
        guard pts.count >= 4, pts.first == pts.last else { return false }
        switch kind {
        case .powerLine, .minorPowerLine, .railway, .mainRoad: return false
        case .pedestrianArea: return tags["area"] == "yes" || tags["place"] == "square"
        default: return true
        }
    }

    /// Joins the pieces of a multipolygon outline end to end.
    static func joined(_ ways: [[AirspaceCoord]]) -> [[AirspaceCoord]] {
        var left = ways
        var out: [[AirspaceCoord]] = []
        while !left.isEmpty {
            var ring = left.removeFirst()
            while ring.first != ring.last,
                  let i = left.firstIndex(where: { $0.first == ring.last || $0.last == ring.last }) {
                let next = left.remove(at: i)
                ring += next.first == ring.last ? Array(next.dropFirst()) : Array(next.reversed().dropFirst())
            }
            out.append(ring)
        }
        return out
    }
}

// MARK: - Saved areas

/// Hazards of one search or one offline area.
public struct GroundHazardArea: Codable, Equatable, Identifiable, Sendable {
    public static let maxAreas = 20
    public static let maxHazards = 30_000
    /// Power lines and buildings change slowly; after this the area reads as old.
    public static let maxAgeSeconds: TimeInterval = 90 * 24 * 3600

    public let name: String
    public let latitude: Double
    public let longitude: Double
    public let radiusKm: Double
    public let fetchedAt: Date
    public let incompleteReason: String?
    public let hazards: [GroundHazard]

    public var id: String { name }

    public init(name: String, latitude: Double, longitude: Double, radiusKm: Double, fetchedAt: Date,
                incompleteReason: String?, hazards: [GroundHazard]) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.radiusKm = radiusKm
        self.fetchedAt = fetchedAt
        self.incompleteReason = incompleteReason
        self.hazards = hazards
    }

    public func isStale(now: Date) -> Bool {
        let age = now.timeIntervalSince(fetchedAt)
        return age > Self.maxAgeSeconds || age < -600
    }

    public func covers(_ p: GeoPoint) -> Bool {
        AirspaceParser.distanceMeters(lat1: latitude, lon1: longitude, lat2: p.latitude, lon2: p.longitude) <= radiusKm * 1000
    }

    /// `list` with `area` first, replacing the area of the same name; nil when over a limit.
    public static func adding(_ area: GroundHazardArea, to list: [GroundHazardArea]) -> [GroundHazardArea]? {
        let out = [area] + list.filter { $0.name != area.name }
        guard out.count <= maxAreas, out.reduce(0, { $0 + $1.hazards.count }) <= maxHazards else { return nil }
        return out
    }

    public static func merge(_ areas: [GroundHazardArea]) -> [GroundHazard] {
        var seen = Set<String>()
        // Newest first, so a later download wins over an older copy of the same object.
        return areas.sorted { $0.fetchedAt > $1.fetchedAt }.flatMap { $0.hazards }.filter { seen.insert($0.id).inserted }
    }

    /// nil only when a complete, recent download covers the point. Even then hazards can be missing from the map.
    public static func unknownReason(_ areas: [GroundHazardArea], at p: GeoPoint?, now: Date) -> String? {
        guard let p else { return "Ground hazards not checked here" }
        let here = areas.filter { $0.covers(p) }
        if here.contains(where: { !$0.isStale(now: now) && $0.incompleteReason == nil }) { return nil }
        if let partial = here.first(where: { !$0.isStale(now: now) }), let why = partial.incompleteReason {
            return "Ground hazard data incomplete: \(why)"
        }
        return here.isEmpty ? "Ground hazards not checked here" : "Ground hazard data is more than 90 days old"
    }
}

// MARK: - Checks

public struct GroundHazardIndex: Sendable {
    private struct Entry: Sendable {
        let hazard: GroundHazard
        let minLat: Double, maxLat: Double, minLon: Double, maxLon: Double
    }

    private struct XY { let x: Double, y: Double }

    private static let metersPerDegree = 111_195.0
    private let entries: [Entry]

    public init(hazards: [GroundHazard]) {
        entries = hazards.compactMap { h in
            let c = h.shapes.flatMap { $0.coords }
            guard let first = c.first else { return nil }
            var e = (first.lat, first.lat, first.lon, first.lon)
            for p in c { e = (min(e.0, p.lat), max(e.1, p.lat), min(e.2, p.lon), max(e.3, p.lon)) }
            return Entry(hazard: h, minLat: e.0, maxLat: e.1, minLon: e.2, maxLon: e.3)
        }
    }

    /// Hazards within `meters` of a point (or around it), most important kind first, then nearest.
    public func near(_ p: GeoPoint, meters: Double) -> [GroundHazard] {
        candidates(p, p, meters: meters)
            .map { ($0, Self.distance($0, p, p)) }
            .filter { $0.1 <= meters }
            .sorted { ($0.0.kind.rank, $0.1) < ($1.0.kind.rank, $1.1) }
            .map { $0.0 }
    }

    public struct Passing: Equatable {
        public let label: String
        public let kind: GroundHazardKind
        /// Mission items at the ends of the legs that pass it.
        public let items: [Int]
    }

    /// What the straight legs of a mission pass, one entry per label (a road is many OpenStreetMap pieces).
    public func passed(by path: [AirspacePathPoint]) -> [Passing] {
        var found: [String: (kind: GroundHazardKind, items: Set<Int>)] = [:]
        func check(_ a: GeoPoint, _ b: GeoPoint, _ items: [Int]) {
            for h in candidates(a, b, meters: 50) where Self.distance(h, a, b) <= h.kind.warningMeters {
                found[h.label, default: (h.kind, [])].items.formUnion(items)
            }
        }
        for (i, p) in path.enumerated() {
            if i > 0 && p.joinsPrevious {
                check(path[i - 1].point, p.point, [path[i - 1].item, p.item].filter { $0 > 0 })
            } else {
                check(p.point, p.point, p.item > 0 ? [p.item] : [])
            }
        }
        return found.map { Passing(label: $0.key, kind: $0.value.kind, items: $0.value.items.sorted()) }
            .sorted { ($0.kind.rank, $0.items.first ?? 0, $0.label) < ($1.kind.rank, $1.items.first ?? 0, $1.label) }
    }

    public static func missionSummary(_ passed: [Passing], maxListed: Int = 4) -> String? {
        guard !passed.isEmpty else { return nil }
        let listed = passed.prefix(maxListed).map { p in
            p.items.isEmpty ? p.label : "\(p.label) (\(AirspaceConflicts.itemsText(p.items)))"
        }
        var text = "Mission passes over or close to: " + listed.joined(separator: "; ")
        if passed.count > maxListed { text += "; and \(passed.count - maxListed) more" }
        return text
    }

    private func candidates(_ a: GeoPoint, _ b: GeoPoint, meters: Double) -> [GroundHazard] {
        guard a.latitude.isFinite, a.longitude.isFinite, b.latitude.isFinite, b.longitude.isFinite else { return [] }
        let dLat = meters / Self.metersPerDegree
        let dLon = dLat / max(cos(max(abs(a.latitude), abs(b.latitude)) * .pi / 180), 0.01)
        let south = min(a.latitude, b.latitude) - dLat, north = max(a.latitude, b.latitude) + dLat
        let west = min(a.longitude, b.longitude) - dLon, east = max(a.longitude, b.longitude) + dLon
        return entries.filter { $0.minLat <= north && $0.maxLat >= south && $0.minLon <= east && $0.maxLon >= west }
            .map { $0.hazard }
    }

    /// Metres from the leg a-b to the hazard; 0 when it crosses it or starts inside an area.
    private static func distance(_ h: GroundHazard, _ a: GeoPoint, _ b: GeoPoint) -> Double {
        // Flat map around the middle of the leg: exact enough for legs of some kilometres.
        let lat0 = (a.latitude + b.latitude) / 2, lon0 = (a.longitude + b.longitude) / 2
        let kx = metersPerDegree * cos(lat0 * .pi / 180)
        func xy(_ lat: Double, _ lon: Double) -> XY { XY(x: (lon - lon0) * kx, y: (lat - lat0) * metersPerDegree) }
        let p = xy(a.latitude, a.longitude), q = xy(b.latitude, b.longitude)
        var best = Double.infinity
        for s in h.shapes {
            let pts = s.coords.map { xy($0.lat, $0.lon) }
            if case .area = s, inside(p, pts) { return 0 }
            if pts.count == 1 { best = min(best, pointToSegment(pts[0], p, q)) }
            for i in pts.indices.dropFirst() { best = min(best, segmentToSegment(p, q, pts[i - 1], pts[i])) }
            if best == 0 { return 0 }
        }
        return best
    }

    private static func inside(_ p: XY, _ ring: [XY]) -> Bool {
        var result = false
        var j = ring.count - 1
        for i in ring.indices {
            let a = ring[i], b = ring[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { result.toggle() }
            j = i
        }
        return result
    }

    private static func pointToSegment(_ p: XY, _ a: XY, _ b: XY) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = dx * dx + dy * dy
        let t = len > 0 ? min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / len, 0), 1) : 0
        let ex = p.x - (a.x + t * dx), ey = p.y - (a.y + t * dy)
        return (ex * ex + ey * ey).squareRoot()
    }

    private static func segmentToSegment(_ a: XY, _ b: XY, _ c: XY, _ d: XY) -> Double {
        func side(_ p: XY, _ q: XY, _ r: XY) -> Double { (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x) }
        let s1 = side(a, b, c), s2 = side(a, b, d), s3 = side(c, d, a), s4 = side(c, d, b)
        if s1 * s2 < 0 && s3 * s4 < 0 { return 0 }
        return min(pointToSegment(a, c, d), pointToSegment(b, c, d), pointToSegment(c, a, b), pointToSegment(d, a, b))
    }
}
