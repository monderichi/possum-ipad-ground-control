// No-fly zones saved with an offline area: several areas, each with its own zones and fetch record.
// Pure logic only (merge, refresh rules, which record may speak for a point); storage is in the app.

import Foundation

public struct SavedAirspaceArea: Codable, Equatable, Identifiable, Sendable {
    public static let maxAreas = 20
    public static let maxZones = 5000
    public static let maxTotalZones = 20_000

    public let name: String
    public let latitude: Double
    public let longitude: Double
    public let radiusKm: Double
    /// Source, fetch date and incompleteness; its circle is nil for a local file (extent unknown).
    public let record: AirspaceSearchRecord
    public let zones: [AirspaceZone]
    /// Zones that could not be read from storage (not stored itself).
    public private(set) var lostZones = 0

    public var id: String { name }

    public init(name: String, latitude: Double, longitude: Double, radiusKm: Double,
                record: AirspaceSearchRecord, zones: [AirspaceZone]) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.radiusKm = radiusKm
        self.record = record
        self.zones = zones
    }

    private enum CodingKeys: String, CodingKey { case name, latitude, longitude, radiusKm, record, zones }

    private struct Lossy<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    /// An unreadable zone is skipped, and the area then never counts as complete.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        latitude = try c.decode(Double.self, forKey: .latitude)
        longitude = try c.decode(Double.self, forKey: .longitude)
        radiusKm = try c.decode(Double.self, forKey: .radiusKm)
        let stored = try c.decode(AirspaceSearchRecord.self, forKey: .record)
        let list = try c.decode([Lossy<AirspaceZone>].self, forKey: .zones)
        let read = list.compactMap { $0.value }
        zones = read
        lostZones = list.count - read.count
        if read.count < list.count {
            record = AirspaceSearchRecord(sourceKey: stored.sourceKey, latitude: stored.latitude,
                                          longitude: stored.longitude, radiusKm: stored.radiusKm,
                                          fetchedAt: stored.fetchedAt,
                                          incompleteReason: "some saved zones could not be read")
        } else {
            record = stored
        }
    }

    /// Reads a saved list. `lost` = something in `data` is not in the result: unreadable file, area or zone, or
    /// more areas than the limit.
    public static func decodeList(_ data: Data) -> (areas: [SavedAirspaceArea], lost: Bool) {
        guard let list = try? JSONDecoder().decode([Lossy<SavedAirspaceArea>].self, from: data) else {
            return ([], true)
        }
        let read = list.compactMap { $0.value }
        let lost = read.count < list.count || read.count > maxAreas || read.contains { $0.lostZones > 0 }
        return (Array(read.prefix(maxAreas)), lost)
    }

    public enum SaveRefusal: Error, Equatable {
        case tooManyAreas
        case tooManyZones(Int)
        case tooManyZonesInTotal(Int)
    }

    /// `list` with `area` first, replacing the area of the same name.
    public static func adding(_ area: SavedAirspaceArea,
                              to list: [SavedAirspaceArea]) -> Result<[SavedAirspaceArea], SaveRefusal> {
        if area.zones.count > maxZones { return .failure(.tooManyZones(area.zones.count)) }
        var out = list.filter { $0.name != area.name }
        out.insert(area, at: 0)
        if out.count > maxAreas { return .failure(.tooManyAreas) }
        let total = out.reduce(0) { $0 + $1.zones.count }
        if total > maxTotalZones { return .failure(.tooManyZonesInTotal(total)) }
        return .success(out)
    }

    public static func removing(_ name: String, from list: [SavedAirspaceArea]) -> [SavedAirspaceArea] {
        list.filter { $0.name != name }
    }

    public func deduplicated() -> SavedAirspaceArea {
        SavedAirspaceArea(name: name, latitude: latitude, longitude: longitude, radiusKm: radiusKm, record: record,
                          zones: AirspaceParser.deduplicateAndSort(zones))
    }

    public func isStale(now: Date) -> Bool {
        let age = now.timeIntervalSince(record.fetchedAt)
        return age > AirspaceCoverage.maxAgeSeconds || age < -600
    }

    /// What to store when `new` was fetched for an area already saved as `old`. nil = keep `old`: an incomplete
    /// result without any zone is a failed refresh. `keepOldZones` adds the old zones to a partial result of the
    /// same source.
    public static func refreshed(old: SavedAirspaceArea?, new: SavedAirspaceArea,
                                 keepOldZones: Bool) -> SavedAirspaceArea? {
        guard let old, new.record.incompleteReason != nil else { return new }
        if new.zones.isEmpty && !old.zones.isEmpty { return nil }
        guard keepOldZones, old.record.sourceKey == new.record.sourceKey else { return new }
        return SavedAirspaceArea(name: new.name, latitude: new.latitude, longitude: new.longitude,
                                 radiusKm: new.radiusKm, record: new.record,
                                 zones: AirspaceParser.deduplicateAndSort(new.zones + old.zones))
    }

    /// The live search result plus the zones of every saved area, whatever its source.
    public static func merge(live: [AirspaceZone], areas: [SavedAirspaceArea]) -> [AirspaceZone] {
        let saved = areas.flatMap { $0.zones }
        return saved.isEmpty ? live : AirspaceParser.deduplicateAndSort(live + saved)
    }
}

/// The saved list on disk. A file that cannot be fully read is copied aside before it is ever overwritten.
public struct SavedAreaFile: Sendable {
    public let url: URL
    private let copy: @Sendable (URL, URL) throws -> Void

    public init(url: URL, copy: @escaping @Sendable (URL, URL) throws -> Void = {
        try FileManager.default.copyItem(at: $0, to: $1)
    }) {
        self.url = url
        self.copy = copy
    }

    public func load() -> (areas: [SavedAirspaceArea], lost: Bool) {
        guard FileManager.default.fileExists(atPath: url.path) else { return ([], false) }
        guard let data = try? Data(contentsOf: url) else { return ([], true) }
        return SavedAirspaceArea.decodeList(data)
    }

    /// Throws, leaving the file as it is, if the needed backup copy cannot be made.
    public func write(_ areas: [SavedAirspaceArea]) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if load().lost {
            let stamp = Int(Date().timeIntervalSince1970 * 1000)
            try copy(url, folder.appendingPathComponent("areas.corrupt-\(stamp).json"))
        }
        try JSONEncoder().encode(areas).write(to: url, options: .atomic)
    }
}

extension AirspaceCoverage {
    /// Live search and saved areas together: complete only if one record covering the point is itself complete
    /// and fresh, and comes from the selected source (`sourceKey`). Saved zones of other sources are drawn and warn,
    /// but never certify an area the selected source has not checked.
    /// `savedLost`: saved zones were lost and the user has not acknowledged it, so nothing reads complete.
    public static func resolve(
        live: AirspaceSearchRecord?,
        saved: [AirspaceSearchRecord],
        sourceKey: String,
        usOnlyKey: String,
        point: GeoPoint?,
        isLoading: Bool,
        failure: String?,
        savedLost: Bool,
        now: Date
    ) -> AirspaceCoverage {
        let liveResult = resolve(record: live, sourceKey: sourceKey, usOnly: sourceKey == usOnlyKey, point: point,
                                 isLoading: isLoading, failure: failure, now: now)
        let others = saved.sorted { $0.fetchedAt > $1.fetchedAt }.map { record -> AirspaceCoverage in
            let own = resolve(record: record, sourceKey: record.sourceKey, usOnly: record.sourceKey == usOnlyKey,
                              point: point, isLoading: false, failure: nil, now: now)
            if own.unknownReason == nil && record.sourceKey != sourceKey {
                return .partial("only checked with another source")
            }
            return own
        }
        var result = liveResult
        if liveResult.unknownReason != nil {
            if let complete = others.first(where: { $0.unknownReason == nil }) {
                result = complete
            } else if liveResult == .notSearched || liveResult == .areaNotCovered {
                result = others.first(where: { $0 != .notSearched && $0 != .areaNotCovered }) ?? liveResult
            }
        }
        if savedLost && result.unknownReason == nil { return .partial("some saved zones could not be read") }
        return result
    }
}
