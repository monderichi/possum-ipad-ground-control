import Foundation
#if canImport(CoreFoundation)
import CoreFoundation
#endif

public enum AirspaceSeverity: String, Codable, Equatable, Comparable, Sendable {
    case red
    case amber
    case yellow
    case green

    private var sortRank: Int {
        switch self {
        case .red: return 0
        case .amber: return 1
        case .yellow: return 2
        case .green: return 3
        }
    }

    public static func < (lhs: AirspaceSeverity, rhs: AirspaceSeverity) -> Bool {
        lhs.sortRank < rhs.sortRank
    }
}

public struct AirspaceCoord: Codable, Hashable, Sendable {
    public let lat: Double
    public let lon: Double

    public init(lat: Double, lon: Double) {
        self.lat = lat
        self.lon = lon
    }
}

public enum AirspaceShape: Codable, Hashable, Sendable {
    case polygon([AirspaceCoord])
    case circle(center: AirspaceCoord, radiusMeters: Double)
}

/// What one airspace search (or file import) actually retrieved. Stored with the cached zones.
public struct AirspaceSearchRecord: Codable, Equatable, Sendable {
    /// Provider plus file/URL: zones from another source say nothing about this one.
    public let sourceKey: String
    /// Searched circle. All nil for a local file, whose extent is unknown.
    public let latitude: Double?
    public let longitude: Double?
    public let radiusKm: Double?
    public let fetchedAt: Date
    /// Why the result may be missing zones; nil when the whole area was retrieved.
    public let incompleteReason: String?

    public init(sourceKey: String, latitude: Double?, longitude: Double?, radiusKm: Double?,
                fetchedAt: Date, incompleteReason: String?) {
        self.sourceKey = sourceKey
        self.latitude = latitude
        self.longitude = longitude
        self.radiusKm = radiusKm
        self.fetchedAt = fetchedAt
        self.incompleteReason = incompleteReason
    }
}

/// Whether the loaded zones can be trusted to say anything about a point. Only `.complete` may read as "no zones".
public enum AirspaceCoverage: Equatable, Sendable {
    case notSearched
    case loading
    case complete(radiusKm: Double, at: Date)
    case partial(String)
    case failed(String)
    case areaNotCovered
    case stale(Date)

    /// Restrictions can be added or activated from one day to the next, so an older search is not trusted.
    public static let maxAgeSeconds: TimeInterval = 24 * 3600

    /// nil only for a complete, fresh search covering the point.
    public var unknownReason: String? {
        switch self {
        case .notSearched: return "Airspace not checked here"
        case .loading: return "Airspace search still loading"
        case .complete: return nil
        case .partial(let why): return "Airspace data incomplete: \(why)"
        case .failed(let why): return "Airspace search failed: \(why)"
        case .areaNotCovered: return "Airspace not covered here (FAA data is US only)"
        case .stale: return "Airspace data is more than \(Int(Self.maxAgeSeconds / 3600)) h old"
        }
    }

    /// `zoneCount` = zones loaded: only an empty complete result may say "No zones found".
    public func statusText(zoneCount: Int) -> String {
        if case .complete(let radiusKm, _) = self {
            if zoneCount > 0 {
                return String(format: "%d zone(s) loaded; the search within %.0f km is complete.", zoneCount, radiusKm)
            }
            return String(format: "No zones found within %.0f km of the searched point.", radiusKm)
        }
        var why = unknownReason ?? ""
        if why.hasSuffix(".") { why.removeLast() }
        return why + ". Restrictions may exist."
    }

    /// Reason to store in `AirspaceSearchRecord` after a multi-layer fetch; nil when everything arrived.
    public static func incompleteReason(failed: [String], truncated: [String], unreadable: [String]) -> String? {
        let parts = failed.map { "\($0) did not load" }
            + truncated.map { "\($0) results were cut off" }
            + unreadable.map { "some \($0) zones could not be read" }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }

    public static func resolve(
        record: AirspaceSearchRecord?,
        sourceKey: String,
        usOnly: Bool,
        point: GeoPoint?,
        isLoading: Bool,
        failure: String?,
        now: Date
    ) -> AirspaceCoverage {
        guard let point else { return .notSearched }
        if usOnly && !faaCovers(point) { return .areaNotCovered }

        if let record, record.sourceKey == sourceKey, covers(record, point) {
            let age = now.timeIntervalSince(record.fetchedAt)
            if age > maxAgeSeconds || age < -600 {
                return isLoading ? .loading : .stale(record.fetchedAt)
            }
            if let why = record.incompleteReason {
                return isLoading ? .loading : .partial(why)
            }
            if let radiusKm = record.radiusKm {
                return .complete(radiusKm: radiusKm, at: record.fetchedAt)
            }
            return .partial("the extent of this data is unknown")
        }
        if isLoading { return .loading }
        if let failure { return .failed(failure) }
        return .notSearched
    }

    /// A record without an area (local file) "covers" every point, but is always incomplete.
    private static func covers(_ record: AirspaceSearchRecord, _ point: GeoPoint) -> Bool {
        guard let lat = record.latitude, let lon = record.longitude, let radiusKm = record.radiusKm else {
            return record.incompleteReason != nil
        }
        let meters = AirspaceParser.distanceMeters(lat1: lat, lon1: lon, lat2: point.latitude, lon2: point.longitude)
        return meters <= radiusKm * 1000.0
    }

    // Deliberately inside the real borders: a US point near a border reads "not covered", a foreign one never "covered".
    private static let usAreas: [[(Double, Double)]] = [
        // Contiguous US (lat, lon)
        [(48.15, -124.8), (48.15, -122.9), (48.95, -122.9), (48.95, -95.2), (48.5, -93.3), (47.9, -89.8),
         (47.5, -90.5), (46.9, -87.0), (46.4, -84.6), (45.7, -83.6), (43.6, -82.6), (43.0, -82.5), (42.6, -82.65),
         (42.35, -83.0), (42.15, -83.2), (41.7, -82.9), (42.2, -81.2), (42.75, -79.2), (42.9, -78.93),
         (43.3, -79.1), (43.6, -78.7), (43.6, -77.0), (44.0, -76.5), (44.65, -75.6), (44.9, -74.8), (44.95, -71.5),
         (45.2, -71.1), (46.3, -70.1), (47.2, -69.0), (47.0, -68.0), (45.9, -67.85), (45.1, -67.45), (44.6, -66.9),
         (41.0, -69.5), (35.0, -75.0), (30.0, -80.8), (26.5, -79.9), (25.0, -80.0), (24.4, -81.8), (24.4, -82.3),
         (28.5, -90.0), (26.0, -97.0), (26.0, -97.45), (26.15, -97.8), (26.3, -98.3), (26.5, -99.1),
         (27.5, -99.45), (28.7, -100.45), (29.4, -100.85), (29.85, -101.5), (29.85, -102.8), (29.4, -103.1),
         (29.65, -104.3), (31.2, -105.6), (31.76, -106.4), (31.8, -106.55), (31.85, -108.2), (31.4, -108.25),
         (31.4, -111.0), (32.55, -114.7), (32.73, -114.75), (32.58, -117.0), (32.58, -117.4), (34.0, -121.0),
         (40.0, -124.8)],
        // Alaska west of the Canadian border
        [(54.0, -166.0), (54.0, -141.1), (71.5, -141.1), (71.5, -168.0), (60.0, -168.0)],
        // Hawaii
        [(18.8, -160.6), (18.8, -154.7), (22.4, -154.7), (22.4, -160.6)],
        // Puerto Rico
        [(17.85, -67.35), (17.85, -65.2), (18.55, -65.2), (18.55, -67.35)],
        // Guam
        [(13.2, 144.6), (13.2, 145.0), (13.7, 145.0), (13.7, 144.6)],
    ]

    // Built once: views call `resolve` on every redraw.
    private static let usZone = AirspaceZone(
        id: "us", name: "us", category: "us", severity: .green,
        shapes: usAreas.map { ring in AirspaceShape.polygon(ring.map { AirspaceCoord(lat: $0.0, lon: $0.1) }) },
        source: "us"
    )

    public static func faaCovers(_ point: GeoPoint) -> Bool {
        AirspaceParser.contains(lat: point.latitude, lon: point.longitude, in: usZone)
    }
}

public struct AirspaceZone: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let category: String
    public let severity: AirspaceSeverity
    public let lowerLimit: String?
    public let upperLimit: String?
    public let shapes: [AirspaceShape]
    public let source: String

    public init(
        id: String,
        name: String,
        category: String,
        severity: AirspaceSeverity,
        lowerLimit: String? = nil,
        upperLimit: String? = nil,
        shapes: [AirspaceShape],
        source: String
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.severity = severity
        self.lowerLimit = lowerLimit
        self.upperLimit = upperLimit
        self.shapes = shapes
        self.source = source
    }
}

public enum AirspaceParser {
    private static let errorDomain = "MAVLinkKit.AirspaceParser"
    private static let earthRadiusMeters = 6_371_000.0

    // MARK: - GeoJSON

    /// Parses a GeoJSON FeatureCollection or single Feature into `AirspaceZone` values.
    public static func parseGeoJSON(data: Data, source: String) throws -> [AirspaceZone] {
        try parseGeoJSONReport(data: data, source: source).zones
    }

    /// `unreadable` counts zones and corner points that could not be used, so zones may be too small or missing.
    public static func parseGeoJSONReport(data: Data, source: String) throws -> (zones: [AirspaceZone], unreadable: Int) {
        var unreadable = 0
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw parserError("GeoJSON root is not an object")
        }
        guard let rootType = (root["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            throw parserError("GeoJSON missing top-level type")
        }

        let features: [[String: Any]]
        switch rootType.lowercased() {
        case "featurecollection":
            guard let list = root["features"] as? [[String: Any]] else {
                throw parserError("GeoJSON FeatureCollection missing features array")
            }
            features = list
        case "feature":
            features = [root]
        default:
            throw parserError("Unsupported GeoJSON type: \(rootType)")
        }

        var zones: [AirspaceZone] = []
        for (index, feature) in features.enumerated() {
            let props = (feature["properties"] as? [String: Any]) ?? [:]
            guard let geometry = feature["geometry"] as? [String: Any] else {
                unreadable += 1
                continue
            }
            let pointRadius = firstPositiveFiniteDouble(props, keys: ["radius", "radius_m", "RADIUS"]) ?? 1000.0
            let shapes = parseGeoJSONGeometry(geometry, defaultPointRadiusMeters: pointRadius, unreadable: &unreadable)
            guard !shapes.isEmpty else {
                unreadable += 1
                continue
            }

            let name = firstString(props, keys: ["NAME", "name", "title", "AIRSPACE", "IDENT"])
                ?? "Airspace \(index + 1)"
            let id = stringValue(feature["id"])
                ?? firstString(props, keys: ["id", "GLOBAL_ID", "OBJECTID"])
                ?? "\(source)-\(index)"

            let classVal = firstString(props, keys: ["CLASS", "class", "icaoClass"])
            let typeVal = firstString(props, keys: ["LOCAL_TYPE", "TYPE_CODE", "category", "type"])
            let category = geoJSONCategory(classVal: classVal, typeVal: typeVal)
            let severity = geoJSONSeverity(props: props, classVal: classVal, typeVal: typeVal, name: name)

            let lowerLimit = formatGeoJSONLimit(
                props: props,
                valueKey: "LOWER_VAL",
                uomKey: "LOWER_UOM",
                fallbackKeys: ["lower", "floor", "lowerLimit"]
            )
            let upperLimit = formatGeoJSONLimit(
                props: props,
                valueKey: "UPPER_VAL",
                uomKey: "UPPER_UOM",
                fallbackKeys: ["upper", "ceiling", "CEILING", "upperLimit"]
            )

            zones.append(AirspaceZone(
                id: id,
                name: name,
                category: category,
                severity: severity,
                lowerLimit: lowerLimit,
                upperLimit: upperLimit,
                shapes: shapes,
                source: source
            ))
        }

        return (zones, unreadable)
    }

    // MARK: - Paging

    /// Raw feature count and ArcGIS `exceededTransferLimit` of one GeoJSON page.
    public static func geoJSONPageInfo(data: Data) -> (featureCount: Int, exceededTransferLimit: Bool) {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return (0, false)
        }
        let props = root["properties"] as? [String: Any]
        let exceeded = (root["exceededTransferLimit"] as? Bool) == true
            || (props?["exceededTransferLimit"] as? Bool) == true
        return ((root["features"] as? [Any])?.count ?? 0, exceeded)
    }

    /// Item count of one OpenAIP page and whether more pages exist.
    public static func openAIPPageInfo(data: Data, page: Int, limit: Int) -> (itemCount: Int, hasMore: Bool) {
        let json = try? JSONSerialization.jsonObject(with: data)
        if let list = json as? [Any] {
            return (list.count, list.count >= limit)
        }
        guard let root = json as? [String: Any] else { return (0, false) }
        let count = (root["items"] as? [Any])?.count ?? 0
        if let total = finiteInt(root["totalPages"]) {
            return (count, page < total)
        }
        return (count, finiteInt(root["nextPage"]) != nil || count >= limit)
    }

    // MARK: - Search area

    /// Points to look up which countries a search circle touches: the centre and eight directions at the radius, above
    /// 30 km also at half of it. A country that only touches the circle between two points can still be missed.
    public static func samplePoints(center: GeoPoint, radiusKm: Double) -> [GeoPoint] {
        guard center.latitude.isFinite, center.longitude.isFinite, radiusKm.isFinite, radiusKm > 0 else { return [] }
        let north = radiusKm / 111.2
        let east = north / max(cos(center.latitude * .pi / 180), 0.01)
        var points = [center]
        for part in radiusKm > 30 ? [0.5, 1.0] : [1.0] {
            for step in 0..<8 {
                let angle = Double(step) * .pi / 4
                let lat = center.latitude + part * north * cos(angle)
                let lon = (center.longitude + part * east * sin(angle)).remainder(dividingBy: 360)
                if abs(lat) <= 90 { points.append(GeoPoint(latitude: lat, longitude: lon)) }
            }
        }
        return points
    }

    /// The zones that can touch the search circle. Cautious: a polygon counts when its bounding box overlaps that of
    /// the search, and a zone with geometry that cannot be judged is kept.
    public static func zones(_ zones: [AirspaceZone], near center: GeoPoint, radiusKm: Double) -> [AirspaceZone] {
        guard center.latitude.isFinite, center.longitude.isFinite, radiusKm.isFinite, radiusKm > 0 else {
            return zones
        }
        // With longitude 0 the box holds offsets from the centre, which also works across the date line.
        let box = boundingBox(centerLat: center.latitude, centerLon: 0, radiusKm: radiusKm)
        let south = box.minLat <= -85 ? -90 : box.minLat
        let north = box.maxLat >= 85 ? 90 : box.maxLat
        func touches(_ shape: AirspaceShape) -> Bool {
            switch shape {
            case .circle(let c, let radiusMeters):
                guard radiusMeters.isFinite, radiusMeters > 0 else { return true }
                let d = distanceMeters(lat1: center.latitude, lon1: center.longitude, lat2: c.lat, lon2: c.lon)
                return d <= radiusMeters + radiusKm * 1000
            case .polygon(let coords):
                guard !coords.isEmpty, coords.allSatisfy({ $0.lat.isFinite && $0.lon.isFinite }) else { return true }
                let lats = coords.map { $0.lat }
                let lons = coords.map { ($0.lon - center.longitude).remainder(dividingBy: 360) }
                return lats.max()! >= south && lats.min()! <= north
                    && lons.max()! >= box.minLon && lons.min()! <= box.maxLon
            }
        }
        return zones.filter { $0.shapes.isEmpty || $0.shapes.contains(where: touches) }
    }

    // MARK: - De-duplication

    private struct DedupeKey: Hashable {
        let name: String
        let category: String
        let lower: String
        let upper: String
        let shapes: [AirspaceShape]
    }

    /// Reads a zone file of unknown format, GeoJSON or OpenAir. `unreadable` counts outlines that could not be fully read.
    /// Slow for a national file: do not call it on the main thread.
    public static func readFile(_ data: Data, source: String) -> (zones: [AirspaceZone], unreadable: Int) {
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        let start = text.first { !$0.isWhitespace }
        let geoJSON = try? parseGeoJSONReport(data: data, source: source)
        if start == "{" || start == "[", let geoJSON, !geoJSON.zones.isEmpty { return geoJSON }
        let openAir = parseOpenAirReport(text: text, source: source)
        return (openAir.zones.isEmpty ? geoJSON?.zones ?? [] : openAir.zones, geoJSON?.unreadable ?? openAir.unreadable)
    }

    /// Drops true duplicates (same labels and geometry), sorts by severity, and keeps ids unique across layers.
    public static func deduplicateAndSort(_ input: [AirspaceZone]) -> [AirspaceZone] {
        var seen: Set<DedupeKey> = []
        var usedIds: Set<String> = []
        var copies: [String: Int] = [:] // last number given per id
        var unique: [AirspaceZone] = []
        for zone in input {
            let key = DedupeKey(name: zone.name, category: zone.category, lower: zone.lowerLimit ?? "",
                                upper: zone.upperLimit ?? "", shapes: zone.shapes)
            guard seen.insert(key).inserted else { continue }
            var id = zone.id
            var n = copies[zone.id] ?? 1
            while !usedIds.insert(id).inserted {
                n += 1
                id = "\(zone.id)#\(n)"
            }
            copies[zone.id] = n
            unique.append(AirspaceZone(id: id, name: zone.name, category: zone.category, severity: zone.severity,
                                       lowerLimit: zone.lowerLimit, upperLimit: zone.upperLimit,
                                       shapes: zone.shapes, source: zone.source))
        }
        return unique.sorted { a, b in
            if a.severity != b.severity { return a.severity < b.severity }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    // MARK: - OpenAIP

    /// Parses OpenAIP JSON (`{ "items": [...] }` or top-level array `[...]`) into `AirspaceZone` values.
    public static func parseOpenAIP(data: Data, source: String = "OpenAIP") throws -> [AirspaceZone] {
        try parseOpenAIPReport(data: data, source: source).zones
    }

    /// `unreadable` as in `parseGeoJSONReport`.
    public static func parseOpenAIPReport(data: Data, source: String = "OpenAIP") throws -> (zones: [AirspaceZone], unreadable: Int) {
        var unreadable = 0
        let json = try JSONSerialization.jsonObject(with: data)
        let items: [[String: Any]]
        if let dict = json as? [String: Any] {
            guard let list = dict["items"] as? [[String: Any]] else {
                throw parserError("OpenAIP JSON object missing items array")
            }
            items = list
        } else if let list = json as? [[String: Any]] {
            items = list
        } else {
            throw parserError("OpenAIP JSON is neither an items object nor an array")
        }

        var zones: [AirspaceZone] = []
        for (index, item) in items.enumerated() {
            guard let geometry = item["geometry"] as? [String: Any] else {
                unreadable += 1
                continue
            }
            let shapes = parseGeoJSONGeometry(geometry, defaultPointRadiusMeters: 1000.0, unreadable: &unreadable)
            guard !shapes.isEmpty else {
                unreadable += 1
                continue
            }

            let id = stringValue(item["_id"]) ?? stringValue(item["id"]) ?? "\(source)-\(index)"
            let name = firstString(item, keys: ["name"]) ?? "Airspace \(index + 1)"

            let typeName = openAIPTypeName(item["type"])
            let icaoClassName = openAIPICAOClassName(item["icaoClass"])
            let category = openAIPCategory(typeName: typeName, icaoClass: icaoClassName)
            let severity = openAIPSeverity(typeName: typeName, icaoClass: icaoClassName)

            let lowerLimit = formatOpenAIPLimit(item["lowerLimit"])
            let upperLimit = formatOpenAIPLimit(item["upperLimit"])

            zones.append(AirspaceZone(
                id: id,
                name: name,
                category: category,
                severity: severity,
                lowerLimit: lowerLimit,
                upperLimit: upperLimit,
                shapes: shapes,
                source: source
            ))
        }

        return (zones, unreadable)
    }

    // MARK: - OpenAir

    /// Parses OpenAir plain-text airspace definitions into `AirspaceZone` values.
    public static func parseOpenAir(text: String, source: String = "OpenAir File") -> [AirspaceZone] {
        parseOpenAirReport(text: text, source: source).zones
    }

    /// `unreadable` counts outline lines (DP, DA, DB, DC) that could not be used, so zones may be too small or missing.
    public static func parseOpenAirReport(text: String, source: String = "OpenAir File")
        -> (zones: [AirspaceZone], unreadable: Int) {
        var unreadable = 0
        var clockwise = true
        var zones: [AirspaceZone] = []
        var currentClass: String?
        var currentName: String?
        var currentLower: String?
        var currentUpper: String?
        var currentCenter: AirspaceCoord?
        var currentPolygon: [AirspaceCoord] = []
        var currentShapes: [AirspaceShape] = []
        var zoneIndex = 0

        func flushPolygonIfNeeded() {
            if currentPolygon.count >= 3 {
                currentShapes.append(.polygon(currentPolygon))
            }
            currentPolygon.removeAll(keepingCapacity: true)
        }

        func flushZoneIfNeeded() {
            flushPolygonIfNeeded()
            guard !currentShapes.isEmpty else {
                currentClass = nil
                currentName = nil
                currentLower = nil
                currentUpper = nil
                currentCenter = nil
                return
            }
            let classCode = (currentClass ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (currentName?.isEmpty == false ? currentName : nil) ?? "Airspace \(zoneIndex + 1)"
            let category = classCode.isEmpty ? "Airspace" : openAirCategory(classCode)
            let severity = openAirSeverity(classCode)

            zones.append(AirspaceZone(
                id: "\(source)-\(zoneIndex)",
                name: name,
                category: category,
                severity: severity,
                lowerLimit: currentLower,
                upperLimit: currentUpper,
                shapes: currentShapes,
                source: source
            ))
            zoneIndex += 1
            currentClass = nil
            currentName = nil
            currentLower = nil
            currentUpper = nil
            currentCenter = nil
            currentShapes.removeAll(keepingCapacity: true)
        }

        let lines = text.components(separatedBy: .newlines)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("*") {
                continue
            }

            let parts = splitFirstToken(line)
            let cmd = parts.command.uppercased()
            let arg = parts.argument

            switch cmd {
            case "AC":
                flushZoneIfNeeded()
                clockwise = true
                currentClass = arg
            case "AN":
                if !arg.isEmpty {
                    currentName = arg
                }
            case "AL":
                if !arg.isEmpty {
                    currentLower = arg
                }
            case "AH":
                if !arg.isEmpty {
                    currentUpper = arg
                }
            case "DP":
                if let coord = parseOpenAirCoordinate(arg) {
                    currentPolygon.append(coord)
                } else {
                    unreadable += 1
                }
            case "DA":
                if let center = currentCenter, let arc = openAirArcByAngles(arg, center: center, clockwise: clockwise) {
                    currentPolygon.append(contentsOf: arc)
                } else {
                    unreadable += 1
                }
            case "DB":
                if let center = currentCenter, let arc = openAirArcByPoints(arg, center: center, clockwise: clockwise) {
                    currentPolygon.append(contentsOf: arc)
                } else {
                    unreadable += 1
                }
            case "V":
                // Handle `V X=<coord>` (with optional spaces around `=`)
                if let eqIdx = arg.firstIndex(of: "=") {
                    let varName = arg[..<eqIdx].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    if varName == "D" {
                        let sign = arg[arg.index(after: eqIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)
                        clockwise = !sign.hasPrefix("-")
                    }
                    if varName == "X" {
                        let coordStr = String(arg[arg.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                        // Never the previous centre: the circle would land in the wrong place.
                        currentCenter = parseOpenAirCoordinate(coordStr)
                        if currentCenter == nil { unreadable += 1 }
                    }
                }
            case "DC":
                if let nm = Double(arg), nm.isFinite, nm > 0, let center = currentCenter {
                    flushPolygonIfNeeded()
                    currentShapes.append(.circle(center: center, radiusMeters: nm * 1852.0))
                } else {
                    unreadable += 1
                }
            default:
                continue
            }
        }

        flushZoneIfNeeded()
        return (zones, unreadable)
    }

    /// Comma-separated values of an arc line, without a trailing `*` comment.
    private static func openAirFields(_ arg: String) -> [String] {
        let body = arg.split(separator: "*", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return body.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// `DA radius(NM), start angle, end angle`, angles clockwise from true north.
    private static func openAirArcByAngles(_ arg: String, center: AirspaceCoord, clockwise: Bool) -> [AirspaceCoord]? {
        let values = openAirFields(arg).compactMap { Double($0) }.filter { $0.isFinite }
        guard values.count == 3, values[0] > 0, values[0] < 1000,
              abs(values[1]) <= 360, abs(values[2]) <= 360 else { return nil }
        let meters = values[0] * 1852.0
        return arc(center: center, from: values[1], to: values[2], startMeters: meters, endMeters: meters,
                   clockwise: clockwise)
    }

    /// `DB coordinate1, coordinate2`: the arc around the centre from the first point to the second.
    private static func openAirArcByPoints(_ arg: String, center: AirspaceCoord, clockwise: Bool) -> [AirspaceCoord]? {
        var fields = openAirFields(arg)
        if fields.count == 4 { fields = ["\(fields[0]) \(fields[1])", "\(fields[2]) \(fields[3])"] }
        guard fields.count == 2, let a = parseOpenAirCoordinate(fields[0]),
              let b = parseOpenAirCoordinate(fields[1]) else { return nil }
        let origin = GeoPoint(latitude: center.lat, longitude: center.lon)
        let r1 = distanceMeters(lat1: center.lat, lon1: center.lon, lat2: a.lat, lon2: a.lon)
        let r2 = distanceMeters(lat1: center.lat, lon1: center.lon, lat2: b.lat, lon2: b.lon)
        guard r1 > 0, r2 > 0 else { return nil }
        var points = arc(center: center,
                         from: Geo.bearing(origin, GeoPoint(latitude: a.lat, longitude: a.lon)),
                         to: Geo.bearing(origin, GeoPoint(latitude: b.lat, longitude: b.lon)),
                         startMeters: r1, endMeters: r2, clockwise: clockwise)
        // The given end points are exact.
        points[0] = a
        points[points.count - 1] = b
        return points
    }

    /// Points at most 5 degrees apart; equal angles mean a full turn.
    private static func arc(center: AirspaceCoord, from: Double, to: Double, startMeters: Double, endMeters: Double,
                            clockwise: Bool) -> [AirspaceCoord] {
        var sweep = (clockwise ? to - from : from - to).truncatingRemainder(dividingBy: 360)
        if sweep <= 0 { sweep += 360 }
        let steps = max(1, Int((sweep / 5).rounded(.up)))
        let lat1 = center.lat * .pi / 180
        return (0...steps).map { k -> AirspaceCoord in
            let f = Double(k) / Double(steps)
            let bearing = (from + (clockwise ? sweep : -sweep) * f) * .pi / 180
            let d = (startMeters + (endMeters - startMeters) * f) / earthRadiusMeters
            let lat2 = asin(sin(lat1) * cos(d) + cos(lat1) * sin(d) * cos(bearing))
            let dLon = atan2(sin(bearing) * sin(d) * cos(lat1), cos(d) - sin(lat1) * sin(lat2))
            var lon = center.lon + dLon * 180 / .pi
            if lon > 180 { lon -= 360 }
            if lon < -180 { lon += 360 }
            return AirspaceCoord(lat: lat2 * 180 / .pi, lon: lon)
        }
    }

    // MARK: - Geometry Queries

    /// Returns true if `(lat, lon)` falls inside any shape of `zone`.
    public static func contains(lat: Double, lon: Double, in zone: AirspaceZone) -> Bool {
        guard lat.isFinite, lon.isFinite, abs(lat) <= 90.0, abs(lon) <= 180.0 else {
            return false
        }
        for shape in zone.shapes {
            switch shape {
            case .circle(let center, let radiusMeters):
                guard center.lat.isFinite, center.lon.isFinite,
                      radiusMeters.isFinite, radiusMeters > 0 else {
                    continue
                }
                if distanceMeters(lat1: lat, lon1: lon, lat2: center.lat, lon2: center.lon) <= radiusMeters {
                    return true
                }
            case .polygon(let coords):
                if pointInPolygon(lat: lat, lon: lon, polygon: coords) {
                    return true
                }
            }
        }
        return false
    }

    /// Great-circle haversine distance in meters. Returns 0 for non-finite inputs.
    public static func distanceMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        guard lat1.isFinite, lon1.isFinite, lat2.isFinite, lon2.isFinite else {
            return 0
        }
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let rLat1 = lat1 * .pi / 180.0
        let rLat2 = lat2 * .pi / 180.0
        let sinDLat = sin(dLat / 2.0)
        let sinDLon = sin(dLon / 2.0)
        let a = sinDLat * sinDLat + cos(rLat1) * cos(rLat2) * sinDLon * sinDLon
        let clampedA = min(1.0, max(0.0, a))
        let c = 2.0 * atan2(sqrt(clampedA), sqrt(1.0 - clampedA))
        let dist = earthRadiusMeters * c
        return dist.isFinite ? dist : 0
    }

    /// Returns a clamped `(minLat, minLon, maxLat, maxLon)` bounding box around `(centerLat, centerLon)`.
    public static func boundingBox(
        centerLat: Double,
        centerLon: Double,
        radiusKm: Double
    ) -> (minLat: Double, minLon: Double, maxLat: Double, maxLon: Double) {
        guard centerLat.isFinite, centerLon.isFinite else {
            return (0, 0, 0, 0)
        }
        let clampedLat = min(85.0, max(-85.0, centerLat))
        let clampedLon = min(180.0, max(-180.0, centerLon))
        guard radiusKm.isFinite, radiusKm > 0 else {
            return (clampedLat, clampedLon, clampedLat, clampedLon)
        }

        let latDelta = (radiusKm / (earthRadiusMeters / 1000.0)) * (180.0 / .pi)
        let cosLat = max(cos(clampedLat * .pi / 180.0), 0.01)
        let lonDelta = latDelta / cosLat

        let minLat = min(85.0, max(-85.0, clampedLat - latDelta))
        let maxLat = min(85.0, max(-85.0, clampedLat + latDelta))
        let minLon = min(180.0, max(-180.0, clampedLon - lonDelta))
        let maxLon = min(180.0, max(-180.0, clampedLon + lonDelta))
        return (minLat, minLon, maxLat, maxLon)
    }

    // MARK: - Private Geometry Helpers

    private static func pointInPolygon(lat: Double, lon: Double, polygon: [AirspaceCoord]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let xi = polygon[i].lon
            let yi = polygon[i].lat
            let xj = polygon[j].lon
            let yj = polygon[j].lat
            guard xi.isFinite, yi.isFinite, xj.isFinite, yj.isFinite else {
                return false
            }
            if (yi > lat) != (yj > lat) {
                let xIntersect = (xj - xi) * (lat - yi) / (yj - yi) + xi
                if lon < xIntersect {
                    inside.toggle()
                }
            }
            j = i
        }
        return inside
    }

    private static func parseGeoJSONGeometry(
        _ geometry: [String: Any],
        defaultPointRadiusMeters: Double,
        unreadable: inout Int
    ) -> [AirspaceShape] {
        guard let type = (geometry["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return []
        }

        switch type.lowercased() {
        case "polygon":
            guard let rings = geometry["coordinates"] as? [Any],
                  let outerRing = rings.first as? [Any] else {
                return []
            }
            let coords = parseGeoJSONRing(outerRing, unreadable: &unreadable)
            return coords.count >= 3 ? [.polygon(coords)] : []

        case "multipolygon":
            guard let polygons = geometry["coordinates"] as? [Any] else {
                return []
            }
            var shapes: [AirspaceShape] = []
            for poly in polygons {
                guard let rings = poly as? [Any],
                      let outerRing = rings.first as? [Any] else {
                    unreadable += 1
                    continue
                }
                let coords = parseGeoJSONRing(outerRing, unreadable: &unreadable)
                if coords.count >= 3 {
                    shapes.append(.polygon(coords))
                }
            }
            return shapes

        case "point":
            guard let rawCoord = geometry["coordinates"] as? [Any],
                  let coord = parseGeoJSONCoord(rawCoord) else {
                return []
            }
            let radius = (defaultPointRadiusMeters.isFinite && defaultPointRadiusMeters > 0)
                ? defaultPointRadiusMeters
                : 1000.0
            return [.circle(center: coord, radiusMeters: radius)]

        default:
            return []
        }
    }

    private static func parseGeoJSONRing(_ ring: [Any], unreadable: inout Int) -> [AirspaceCoord] {
        var coords: [AirspaceCoord] = []
        coords.reserveCapacity(ring.count)
        for item in ring {
            guard let rawPair = item as? [Any],
                  let coord = parseGeoJSONCoord(rawPair) else {
                unreadable += 1
                continue
            }
            coords.append(coord)
        }
        return coords
    }

    private static func parseGeoJSONCoord(_ pair: [Any]) -> AirspaceCoord? {
        guard pair.count >= 2,
              let lon = finiteDouble(pair[0]),
              let lat = finiteDouble(pair[1]),
              abs(lat) <= 90.0,
              abs(lon) <= 180.0 else {
            return nil
        }
        return AirspaceCoord(lat: lat, lon: lon)
    }

    // MARK: - Private GeoJSON Classification Helpers

    private static func geoJSONCategory(classVal: String?, typeVal: String?) -> String {
        let trimmedType = typeVal?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedClass = classVal?.trimmingCharacters(in: .whitespacesAndNewlines)

        if let t = trimmedType, !t.isEmpty, t.uppercased() != "CLASS" {
            return specialUseCodes[t.uppercased()]?.name ?? t
        }
        if let c = trimmedClass, !c.isEmpty {
            return c.count == 1 ? "Class \(c.uppercased())" : c
        }
        return "Airspace"
    }

    /// FAA Special Use Airspace `TYPE_CODE` values. Matched whole, never as substrings.
    private static let specialUseCodes: [String: (name: String, severity: AirspaceSeverity)] = [
        "P": ("Prohibited", .red),
        "R": ("Restricted", .red),
        "D": ("Danger", .red),
        "A": ("Alert", .amber),
        "W": ("Warning", .amber),
        "MOA": ("MOA", .amber),
    ]

    private static func geoJSONSeverity(
        props: [String: Any],
        classVal: String?,
        typeVal: String?,
        name: String
    ) -> AirspaceSeverity {
        if let explicit = firstString(props, keys: ["severity"])?.lowercased(),
           let sev = AirspaceSeverity(rawValue: explicit) {
            return sev
        }

        if let ceiling = finiteDouble(props["CEILING"]), ceiling == 0 {
            return .red
        }

        if let code = stringValue(props["TYPE_CODE"])?.uppercased(), let known = specialUseCodes[code] {
            return known.severity
        }

        var rawTokens: [String] = []
        if let classVal, !classVal.isEmpty {
            let trimmed = classVal.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count == 1 {
                rawTokens.append("class \(trimmed)")
            } else {
                rawTokens.append(trimmed)
            }
        }
        if let typeVal, !typeVal.isEmpty {
            rawTokens.append(typeVal)
        }
        for key in ["TYPE_CODE", "LOCAL_TYPE", "category", "type", "class", "icaoClass", "CLASS"] {
            if let s = firstString(props, keys: [key]) {
                if s.count == 1 && (key.lowercased().contains("class")) {
                    rawTokens.append("class \(s)")
                } else {
                    rawTokens.append(s)
                }
            }
        }
        rawTokens.append(name)

        // Separated, so that two fields side by side ("CLASS", "CLASS_E2") never read as "class c".
        let combined = rawTokens
            .joined(separator: " | ")
            .lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
        let words = Set(combined.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })

        func matches(_ phrase: String) -> Bool {
            if phrase.contains(" ") {
                return combined.contains(phrase)
            }
            return words.contains(phrase)
        }

        let redTerms = ["prohibited", "restricted", "danger", "tfr", "nsufr", "ctr", "class a", "class b"]
        if redTerms.contains(where: matches) {
            return .red
        }

        // FAA Class E: a drone needs an authorization only where it starts at the surface (E2 to E4). E5 and up start above.
        if classVal?.uppercased() == "E",
           stringValue(props["TYPE_CODE"])?.uppercased() == "CLASS" || typeVal?.uppercased().hasPrefix("CLASS_E") == true {
            if let floor = finiteDouble(props["LOWER_VAL"]), floor > 0 { return .yellow }
            return .amber
        }

        let amberTerms = ["class c", "class d", "moa", "warning", "alert", "tmz", "rmz", "airway", "heliport", "airport"]
        if amberTerms.contains(where: matches) {
            return .amber
        }

        let yellowTerms = ["class e", "glider", "wave", "advisory", "uas", "caution"]
        if yellowTerms.contains(where: matches) {
            return .yellow
        }

        let greenTerms = ["permitted", "open", "fly zone", "recreational"]
        if greenTerms.contains(where: matches) {
            return .green
        }

        return .amber
    }

    private static func formatGeoJSONLimit(
        props: [String: Any],
        valueKey: String,
        uomKey: String,
        fallbackKeys: [String]
    ) -> String? {
        if let val = stringValue(props[valueKey]) {
            if let uom = firstString(props, keys: [uomKey]) {
                return "\(val) \(uom)"
            }
            return val
        }
        return firstString(props, keys: fallbackKeys)
    }

    // MARK: - Private OpenAIP Helpers

    /// Codes of the `type` parameter of GET /airspaces in the official specification
    /// (api.core.openaip.net/api/system/specs/v1/schema.json, read 2026-12-27).
    private static func openAIPTypeName(_ raw: Any?) -> String? {
        if let s = raw as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let code = finiteInt(raw) {
            switch code {
            case 0: return "Other"
            case 1: return "Restricted"
            case 2: return "Danger"
            case 3: return "Prohibited"
            case 4: return "CTR"
            case 5: return "TMZ"
            case 6: return "RMZ"
            case 7: return "TMA"
            case 8: return "TRA"
            case 9: return "TSA"
            case 10: return "FIR"
            case 11: return "UIR"
            case 12: return "ADIZ"
            case 13, 23: return "ATZ"
            case 14: return "MATZ"
            case 15: return "Airway"
            case 16: return "MTR"
            case 17: return "Alert"
            case 18: return "Warning"
            case 19: return "Protected"
            case 20: return "HTZ"
            case 21: return "Glider"
            case 22: return "Transponder setting"
            case 24: return "TIA"
            case 25: return "Military training area"
            case 26: return "CTA"
            case 27: return "ACC sector"
            case 28: return "Aerial sport"
            case 29: return "Low overflight restriction"
            case 30: return "Military route"
            case 31: return "TSA/TRA feeding route"
            case 32: return "VFR sector"
            case 33: return "FIS sector"
            case 34: return "LTA"
            case 35: return "UTA"
            case 36: return "Military CTR"
            default: return "Type \(code)"
            }
        }
        return nil
    }

    private static func openAIPICAOClassName(_ raw: Any?) -> String? {
        if let s = raw as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return trimmed.isEmpty ? nil : trimmed
        }
        if let code = finiteInt(raw) {
            switch code {
            case 0: return "A"
            case 1: return "B"
            case 2: return "C"
            case 3: return "D"
            case 4: return "E"
            case 5: return "F"
            case 6: return "G"
            default: return nil
            }
        }
        return nil
    }

    private static func openAIPCategory(typeName: String?, icaoClass: String?) -> String {
        if let t = typeName, t.lowercased() != "other" {
            return t
        }
        if let c = icaoClass {
            return c.count == 1 ? "Class \(c)" : c
        }
        return typeName ?? "Airspace"
    }

    private static func openAIPSeverity(typeName: String?, icaoClass: String?) -> AirspaceSeverity {
        let t = (typeName ?? "").lowercased()
        let c = (icaoClass ?? "").uppercased()

        if ["prohibited", "restricted", "danger", "ctr", "military ctr", "low overflight restriction", "tfr", "adiz"].contains(t) || c == "A" || c == "B" {
            return .red
        }
        if ["rmz", "tmz", "tma", "cta", "atz", "matz", "warning", "alert", "tra", "tsa", "airway", "htz",
            "mtr", "protected", "tia", "transponder setting", "military training area", "aerial sport", "military route", "tsa/tra feeding route"].contains(t)
            || t.hasPrefix("type ") || c == "C" || c == "D" {
            return .amber
        }
        // From here on the class decides: a harmless class must not hide a type that asks for care.
        // Sectors of an information service cover whole countries and restrict nothing.
        if ["glider", "wave", "uas", "acc sector", "vfr sector", "fis sector"].contains(t) || c == "E" || c == "F" {
            return .yellow
        }
        if t == "permitted" || t == "open" || c == "G" {
            return .green
        }
        return .amber // also "Other" without a class, and codes this app does not know
    }

    private static func formatOpenAIPLimit(_ raw: Any?) -> String? {
        if let str = raw as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        guard let dict = raw as? [String: Any],
              let val = stringValue(dict["value"]) else {
            return nil
        }

        let unitStr: String?
        if let uStr = dict["unit"] as? String {
            unitStr = uStr
        } else if let uCode = finiteInt(dict["unit"]) {
            switch uCode {
            case 0: unitStr = "M"
            case 1: unitStr = "FT"
            case 6: unitStr = "FL"
            default: unitStr = nil
            }
        } else {
            unitStr = nil
        }

        let datumStr: String?
        if let dStr = dict["referenceDatum"] as? String {
            datumStr = dStr
        } else if let dCode = finiteInt(dict["referenceDatum"]) {
            switch dCode {
            case 0: datumStr = "GND"
            case 1: datumStr = "MSL"
            case 2: datumStr = "STD"
            default: datumStr = nil
            }
        } else {
            datumStr = nil
        }

        if unitStr == "FL" {
            return "FL \(val)"
        }
        var parts = [val]
        if let unitStr { parts.append(unitStr) }
        if let datumStr { parts.append(datumStr) }
        return parts.joined(separator: " ")
    }

    // MARK: - Private OpenAir Helpers

    private static func splitFirstToken(_ line: String) -> (command: String, argument: String) {
        if let wsIdx = line.firstIndex(where: { $0.isWhitespace }) {
            let cmd = String(line[..<wsIdx])
            let arg = String(line[wsIdx...]).trimmingCharacters(in: .whitespacesAndNewlines)
            return (cmd, arg)
        }
        return (line, "")
    }

    private static func openAirCategory(_ classCode: String) -> String {
        switch classCode.uppercased() {
        case "P": return "Prohibited"
        case "R": return "Restricted"
        case "Q": return "Danger"
        case "CTR": return "CTR"
        case "TMZ": return "TMZ"
        case "RMZ": return "RMZ"
        case "W": return "Wave / Warning"
        case "GP": return "Glider Prohibited"
        case "A", "B", "C", "D", "E", "F", "G": return "Class \(classCode.uppercased())"
        default: return classCode
        }
    }

    private static func openAirSeverity(_ classCode: String) -> AirspaceSeverity {
        switch classCode.uppercased() {
        case "P", "PROHIBITED", "R", "RESTRICTED", "Q", "DANGER", "CTR", "A", "B", "TFR":
            return .red
        case "C", "D", "W", "TMZ", "RMZ":
            return .amber
        case "E", "G":
            return .yellow
        case "GP", "OPEN":
            return .green
        default:
            return .amber
        }
    }

    private static let dmsRegex: NSRegularExpression? = {
        try? NSRegularExpression(
            pattern: #"([0-9]+(?:\.[0-9]+)?)(?::([0-9]+(?:\.[0-9]+)?))?(?::([0-9]+(?:\.[0-9]+)?))?\s*([NSEW])"#,
            options: [.caseInsensitive]
        )
    }()

    private static func parseOpenAirCoordinate(_ raw: String) -> AirspaceCoord? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // The longest real form is about 40 characters; matching time grows with the square of the length.
        guard !trimmed.isEmpty, trimmed.utf8.count <= 120 else { return nil }

        if let regex = dmsRegex {
            let ns = trimmed as NSString
            let matches = regex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
            if matches.count >= 2 {
                var lat: Double?
                var lon: Double?
                for match in matches.prefix(2) {
                    guard match.numberOfRanges >= 5 else { continue }
                    let degStr = ns.substring(with: match.range(at: 1))
                    guard let deg = Double(degStr), deg.isFinite else { continue }

                    var minVal = 0.0
                    if match.range(at: 2).location != NSNotFound {
                        let minStr = ns.substring(with: match.range(at: 2))
                        guard let m = Double(minStr), m.isFinite else { continue }
                        minVal = m
                    }

                    var secVal = 0.0
                    if match.range(at: 3).location != NSNotFound {
                        let secStr = ns.substring(with: match.range(at: 3))
                        guard let s = Double(secStr), s.isFinite else { continue }
                        secVal = s
                    }

                    let hemi = ns.substring(with: match.range(at: 4)).uppercased()
                    let magnitude = deg + minVal / 60.0 + secVal / 3600.0
                    guard magnitude.isFinite else { continue }

                    switch hemi {
                    case "N": lat = magnitude
                    case "S": lat = -magnitude
                    case "E": lon = magnitude
                    case "W": lon = -magnitude
                    default: break
                    }
                }

                if let lat, let lon, abs(lat) <= 90.0, abs(lon) <= 180.0 {
                    return AirspaceCoord(lat: lat, lon: lon)
                }
            }
        }

        // Decimal fallback: "48.2083, 11.5708" or "48.2083 11.5708"
        let normalized = trimmed.replacingOccurrences(of: ",", with: " ")
        let tokens = normalized.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        if tokens.count >= 2,
           let lat = Double(tokens[0]), lat.isFinite,
           let lon = Double(tokens[1]), lon.isFinite,
           abs(lat) <= 90.0, abs(lon) <= 180.0 {
            return AirspaceCoord(lat: lat, lon: lon)
        }

        return nil
    }

    // MARK: - Generic Value Helpers

    private static func parserError(_ message: String) -> NSError {
        NSError(domain: errorDomain, code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func isJSONBool(_ value: Any) -> Bool {
        #if canImport(CoreFoundation)
        return CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID()
        #else
        return value is Bool
        #endif
    }

    private static func finiteDouble(_ value: Any?) -> Double? {
        guard let value else { return nil }
        if value is NSNull || isJSONBool(value) {
            return nil
        }
        if let d = value as? Double {
            return d.isFinite ? d : nil
        }
        if let i = value as? Int {
            return Double(i)
        }
        if let n = value as? NSNumber {
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if let s = value as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if let d = Double(trimmed), d.isFinite {
                return d
            }
        }
        return nil
    }

    private static func finiteInt(_ value: Any?) -> Int? {
        guard let value else { return nil }
        if value is NSNull || isJSONBool(value) {
            return nil
        }
        if let i = value as? Int {
            return i
        }
        if let d = finiteDouble(value), d >= Double(Int32.min), d <= Double(Int32.max) {
            return Int(d.rounded())
        }
        return nil
    }

    private static func stringValue(_ value: Any?) -> String? {
        guard let value else { return nil }
        if value is NSNull || isJSONBool(value) {
            return nil
        }
        if let s = value as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let i = value as? Int {
            return String(i)
        }
        if let d = finiteDouble(value) {
            if d.rounded() == d && abs(d) < 1e12 {
                return String(Int64(d))
            }
            return String(d)
        }
        return nil
    }

    private static func firstString(_ dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let s = stringValue(dict[key]) {
                return s
            }
        }
        return nil
    }

    private static func firstPositiveFiniteDouble(_ dict: [String: Any], keys: [String]) -> Double? {
        for key in keys {
            if let d = finiteDouble(dict[key]), d > 0 {
                return d
            }
        }
        return nil
    }
}
