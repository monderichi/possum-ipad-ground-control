import XCTest
@testable import MAVLinkKit

final class AirspaceSavedTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let point = GeoPoint(latitude: 38.0, longitude: 23.0)

    private func zone(_ name: String) -> AirspaceZone {
        AirspaceZone(id: name, name: name, category: "Prohibited", severity: .red,
                     shapes: [.circle(center: AirspaceCoord(lat: 38.0, lon: 23.0), radiusMeters: 500)],
                     source: "test")
    }

    private func record(source: String = "s", lat: Double = 38.0, age: TimeInterval = 0,
                        incomplete: String? = nil) -> AirspaceSearchRecord {
        AirspaceSearchRecord(sourceKey: source, latitude: lat, longitude: 23.0, radiusKm: 10,
                             fetchedAt: now.addingTimeInterval(-age), incompleteReason: incomplete)
    }

    private func area(_ name: String, zones: [AirspaceZone], source: String = "s",
                      incomplete: String? = nil) -> SavedAirspaceArea {
        SavedAirspaceArea(name: name, latitude: 38.0, longitude: 23.0, radiusKm: 10,
                          record: record(source: source, incomplete: incomplete), zones: zones)
    }

    private func coverage(live: AirspaceSearchRecord?, saved: [AirspaceSearchRecord], failure: String? = nil,
                          selected: String = "s", lost: Bool = false,
                          at p: GeoPoint? = nil) -> AirspaceCoverage {
        AirspaceCoverage.resolve(live: live, saved: saved, sourceKey: selected, usOnlyKey: "faa", point: p ?? point,
                                 isLoading: false, failure: failure, savedLost: lost, now: now)
    }

    func testAllSourcesAreMerged() {
        let areas = [area("a", zones: [zone("A"), zone("B")]), area("b", zones: [zone("C")], source: "other")]
        let merged = SavedAirspaceArea.merge(live: [zone("A")], areas: areas)
        XCTAssertEqual(merged.map { $0.name }, ["A", "B", "C"])
    }

    func testCompleteNeedsOneCompleteFreshCoveringRecord() {
        XCTAssertNil(coverage(live: nil, saved: [record()]).unknownReason)
        XCTAssertNil(coverage(live: record(incomplete: "x"), saved: [record()]).unknownReason)
        XCTAssertNil(coverage(live: nil, saved: [record()], failure: "offline").unknownReason)
        XCTAssertEqual(coverage(live: nil, saved: [record(age: 25 * 3600)]), .stale(now.addingTimeInterval(-25 * 3600)))
        XCTAssertEqual(coverage(live: nil, saved: [record(incomplete: "cut off")]), .partial("cut off"))
        XCTAssertEqual(coverage(live: nil, saved: [record(lat: 39.0)]), .notSearched)
        XCTAssertEqual(coverage(live: nil, saved: [record(age: 25 * 3600)], failure: "offline"), .failed("offline"))
    }

    /// Saved zones of another source draw and warn, but must not turn "not checked" into "checked".
    func testAnotherSourceNeverCertifiesCoverage() {
        let other = AirspaceCoverage.partial("only checked with another source")
        XCTAssertEqual(coverage(live: nil, saved: [record(source: "other")]), other)
        XCTAssertEqual(coverage(live: nil, saved: [record(source: "other")], failure: "offline"), .failed("offline"))
        XCTAssertNotNil(coverage(live: nil, saved: [record(source: "other")], selected: "faa").unknownReason)
        // The selected source's own saved record counts even when another one is newer.
        XCTAssertNil(coverage(live: nil, saved: [record(source: "other"), record(age: 60)]).unknownReason)
        // The live record only counts while its source is selected.
        XCTAssertEqual(coverage(live: record(), saved: [], selected: "other"), .notSearched)
        // A saved FAA record outside the US never reads complete, whatever is selected.
        XCTAssertNotNil(coverage(live: nil, saved: [record(source: "faa")], selected: "faa").unknownReason)
    }

    func testUnacknowledgedLossNeverReadsComplete() {
        XCTAssertNotNil(coverage(live: record(), saved: [record()], lost: true).unknownReason)
    }

    func testRefreshKeepsOldZonesOnAFailedOrPartialResult() {
        let old = area("a", zones: [zone("A")])
        XCTAssertNil(SavedAirspaceArea.refreshed(old: old, new: area("a", zones: [], incomplete: "x"),
                                                 keepOldZones: true))
        let partial = SavedAirspaceArea.refreshed(old: old, new: area("a", zones: [zone("B")], incomplete: "x"),
                                                  keepOldZones: true)
        XCTAssertEqual(partial?.zones.map { $0.name }, ["A", "B"])
        XCTAssertEqual(partial?.record.incompleteReason, "x")
        XCTAssertEqual(SavedAirspaceArea.refreshed(old: old, new: area("a", zones: []), keepOldZones: true)?.zones, [])
    }

    func testUpdateAndDelete() throws {
        let list = [area("a", zones: [zone("A")]), area("b", zones: [zone("B")])]
        let updated = try SavedAirspaceArea.adding(area("b", zones: [zone("C")]), to: list).get()
        XCTAssertEqual(updated.map { $0.name }, ["b", "a"])
        XCTAssertEqual(updated.first?.zones.map { $0.name }, ["C"])
        XCTAssertEqual(SavedAirspaceArea.removing("b", from: updated), [list[0]])
    }

    func testAreaAndZoneLimits() throws {
        let full = (0..<SavedAirspaceArea.maxAreas).map { area("\($0)", zones: []) }
        XCTAssertEqual(SavedAirspaceArea.adding(area("new", zones: []), to: full), .failure(.tooManyAreas))
        XCTAssertEqual(try SavedAirspaceArea.adding(area("3", zones: []), to: full).get().count, full.count)
        let many = Array(repeating: zone("A"), count: SavedAirspaceArea.maxZones)
        XCTAssertEqual(SavedAirspaceArea.adding(area("x", zones: many + [zone("B")]), to: []),
                       .failure(.tooManyZones(SavedAirspaceArea.maxZones + 1)))
        let four = (0..<4).map { area("\($0)", zones: many) }
        XCTAssertEqual(SavedAirspaceArea.adding(area("x", zones: [zone("B")]), to: four),
                       .failure(.tooManyZonesInTotal(SavedAirspaceArea.maxTotalZones + 1)))
    }

    func testDecodingReportsWhatWasLost() throws {
        let good = try JSONEncoder().encode([area("a", zones: [zone("A")])])
        XCTAssertEqual(SavedAirspaceArea.decodeList(good).areas, [area("a", zones: [zone("A")])])
        XCTAssertFalse(SavedAirspaceArea.decodeList(good).lost)
        var list = try XCTUnwrap(JSONSerialization.jsonObject(with: good) as? [[String: Any]])
        var zones = try XCTUnwrap(list[0]["zones"] as? [Any])
        zones.append(["name": "broken"])
        list[0]["zones"] = zones
        let badZone = SavedAirspaceArea.decodeList(try JSONSerialization.data(withJSONObject: list))
        XCTAssertTrue(badZone.lost)
        XCTAssertEqual(badZone.areas.first?.zones.count, 1)
        XCTAssertNotNil(badZone.areas.first?.record.incompleteReason)
        list.append(["name": "broken area"])
        let badArea = SavedAirspaceArea.decodeList(try JSONSerialization.data(withJSONObject: list))
        XCTAssertTrue(badArea.lost)
        XCTAssertEqual(badArea.areas.count, 1)
        XCTAssertTrue(SavedAirspaceArea.decodeList(Data("junk".utf8)).lost)
        let tooMany = (0...SavedAirspaceArea.maxAreas).map { area("\($0)", zones: []) }
        XCTAssertTrue(SavedAirspaceArea.decodeList(try JSONEncoder().encode(tooMany)).lost)
    }

    func testCorruptFileIsCopiedAsideOrLeftAlone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("areas.json")
        let junk = Data("junk".utf8)
        try junk.write(to: url)

        let failing = SavedAreaFile(url: url, copy: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        XCTAssertTrue(failing.load().lost)
        XCTAssertThrowsError(try failing.write([]))
        XCTAssertEqual(try Data(contentsOf: url), junk)

        let file = SavedAreaFile(url: url)
        try file.write([area("a", zones: [zone("A")])])
        XCTAssertFalse(file.load().lost)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let backup = try XCTUnwrap(names.first { $0.hasPrefix("areas.corrupt-") })
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(backup)), junk)
    }

    func testTileCountMatchesThePlan() {
        let (x, y) = (0.57, 0.38)
        for radius in [0.00003, 0.0003] {
            let tiles = TileMath.plan(x: x, y: y, radius: radius, detailRadius: 0.00005, maxZoom: 17)
            XCTAssertEqual(TileMath.count(x: x, y: y, radius: radius, detailRadius: 0.00005, maxZoom: 17,
                                          cap: 40_000), tiles.count)
        }
        // Far above the cap the count is an estimate: still above the cap, and near the real number.
        let real = TileMath.plan(x: x, y: y, radius: 0.002, detailRadius: nil, maxZoom: 17).count
        let estimated = TileMath.count(x: x, y: y, radius: 0.002, detailRadius: nil, maxZoom: 17, cap: 40_000)
        XCTAssertGreaterThan(estimated, 40_000)
        XCTAssertEqual(Double(estimated), Double(real), accuracy: Double(real) * 0.1)
    }
}
