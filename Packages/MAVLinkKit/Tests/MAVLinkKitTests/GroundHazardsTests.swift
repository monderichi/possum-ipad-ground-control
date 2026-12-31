import XCTest
@testable import MAVLinkKit

final class GroundHazardsTests: XCTestCase {
    private let home = GeoPoint(latitude: 38.24, longitude: 11.74)

    /// Shaped like a real Overpass answer (`out geom`).
    private let sample = """
    {"version":0.6,"elements":[
     {"type":"way","id":1,"tags":{"power":"line","voltage":"150000;20000"},
      "geometry":[{"lat":38.241,"lon":11.73},{"lat":38.241,"lon":11.75}]},
     {"type":"way","id":2,"tags":{"amenity":"school","name":"3ο Δημοτικό"},
      "geometry":[{"lat":38.230,"lon":11.740},{"lat":38.230,"lon":11.742},{"lat":38.232,"lon":11.742},{"lat":38.232,"lon":11.740},{"lat":38.230,"lon":11.740}]},
     {"type":"node","id":3,"lat":38.25,"lon":11.76,"tags":{"man_made":"mast"}},
     {"type":"way","id":4,"tags":{"railway":"rail","tunnel":"yes"},"geometry":[{"lat":38.2,"lon":11.7},{"lat":38.3,"lon":11.7}]},
     {"type":"relation","id":5,"tags":{"power":"substation","type":"multipolygon"},"members":[
       {"type":"way","ref":9,"role":"outer","geometry":[{"lat":38.26,"lon":11.70},{"lat":38.26,"lon":11.71},{"lat":38.27,"lon":11.71}]},
       {"type":"way","ref":10,"role":"outer","geometry":[{"lat":38.26,"lon":11.70},{"lat":38.27,"lon":11.70},{"lat":38.27,"lon":11.71}]},
       {"type":"way","ref":11,"role":"inner","geometry":[{"lat":38.262,"lon":11.702},{"lat":38.263,"lon":11.703}]}]},
     {"type":"way","id":6,"tags":{"building":"yes"},"geometry":[{"lat":38.2,"lon":11.7},{"lat":38.3,"lon":11.7}]}
    ]}
    """

    private func parsed() throws -> [GroundHazard] {
        try GroundHazardParser.parse(Data(sample.utf8)).hazards
    }

    private func path(_ pts: [(Double, Double)]) -> [AirspacePathPoint] {
        pts.enumerated().map { AirspacePathPoint(point: GeoPoint(latitude: $1.0, longitude: $1.1), item: $0 + 1, joinsPrevious: $0 > 0) }
    }

    func testReadsKindsNamesAndVoltage() throws {
        let h = try parsed()
        XCTAssertEqual(h.map { $0.id }, ["way/1", "relation/5", "node/3", "way/2"])
        XCTAssertEqual(h[0].label, "Power line 150 kV")
        XCTAssertEqual(h[3].label, "School: 3ο Δημοτικό")
        guard case .line = h[0].shapes[0], case .area = h[3].shapes[0], case .point = h[2].shapes[0] else {
            return XCTFail("wrong shapes")
        }
    }

    func testOutlinePiecesAreJoinedToOneArea() throws {
        let sub = try XCTUnwrap(parsed().first { $0.id == "relation/5" })
        XCTAssertEqual(sub.shapes.count, 1)
        guard case .area(let ring) = sub.shapes[0] else { return XCTFail("not an area") }
        XCTAssertEqual(ring.count, 5)
        XCTAssertEqual(ring.first, ring.last)
    }

    func testServerRemarkAndBadDataAreNotComplete() throws {
        let r = try GroundHazardParser.parse(Data(#"{"elements":[],"remark":"runtime error: Query timed out"}"#.utf8))
        XCTAssertNotNil(r.incompleteReason)
        let bad = #"{"elements":[{"type":"way","id":1,"tags":{"power":"line"},"geometry":[null,{"lat":999,"lon":1}]}]}"#
        let b = try GroundHazardParser.parse(Data(bad.utf8))
        XCTAssertTrue(b.hazards.isEmpty)
        XCTAssertNotNil(b.incompleteReason)
        XCTAssertThrowsError(try GroundHazardParser.parse(Data("<html>busy</html>".utf8)))
    }

    func testQueryIsClampedAndUsesPoints() {
        let q = GroundHazardParser.overpassQuery(center: home, radiusKm: 500)
        let box = String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), 38.24 - 15 / 111.2)
        XCTAssertTrue(q.contains("(\(box),"), q)
        XCTAssertTrue(q.hasSuffix("out geom qt;"))
        XCTAssertFalse(GroundHazardParser.overpassQuery(center: home, radiusKm: .nan).contains("nan"))
    }

    func testMissionCrossingAPowerLineIsReported() throws {
        let index = GroundHazardIndex(hazards: try parsed())
        let p = index.passed(by: path([(38.2400, 11.74), (38.2420, 11.74)]))
        XCTAssertEqual(p.map { $0.kind }, [.powerLine])
        XCTAssertEqual(p[0].items, [1, 2])
        XCTAssertTrue(GroundHazardIndex.missionSummary(p)?.contains("Power line 150 kV") ?? false)
        // 22 m beside the line, without crossing it
        XCTAssertEqual(index.passed(by: path([(38.2408, 11.74), (38.2408, 11.745)])).count, 1)
        // about 110 m away
        XCTAssertTrue(index.passed(by: path([(38.2400, 11.74), (38.2400, 11.745)])).isEmpty)
        XCTAssertNil(GroundHazardIndex.missionSummary([]))
    }

    func testMissionInsideAnAreaIsReported() throws {
        let index = GroundHazardIndex(hazards: try parsed())
        XCTAssertEqual(index.passed(by: path([(38.231, 11.741), (38.2311, 11.7411)])).map { $0.kind }, [.school])
    }

    func testUnjoinedPointsDoNotMakeALeg() throws {
        let index = GroundHazardIndex(hazards: try parsed())
        let apart = [AirspacePathPoint(point: GeoPoint(latitude: 38.2400, longitude: 11.74), item: 1, joinsPrevious: false),
                     AirspacePathPoint(point: GeoPoint(latitude: 38.2420, longitude: 11.74), item: 2, joinsPrevious: false)]
        XCTAssertTrue(index.passed(by: apart).isEmpty)
    }

    func testNearATap() throws {
        let index = GroundHazardIndex(hazards: try parsed())
        XCTAssertEqual(index.near(GeoPoint(latitude: 38.2502, longitude: 11.76), meters: 40).map { $0.kind }, [.tallStructure])
        XCTAssertEqual(index.near(GeoPoint(latitude: 38.231, longitude: 11.741), meters: 1).map { $0.kind }, [.school])
        XCTAssertTrue(index.near(home, meters: 40).isEmpty)
        XCTAssertTrue(index.near(GeoPoint(latitude: .nan, longitude: 0), meters: 40).isEmpty)
    }

    private func area(_ name: String, age: TimeInterval = 0, reason: String? = nil, _ h: [GroundHazard] = []) -> GroundHazardArea {
        GroundHazardArea(name: name, latitude: home.latitude, longitude: home.longitude, radiusKm: 5,
                         fetchedAt: Date(timeIntervalSince1970: 1_800_000_000 - age), incompleteReason: reason, hazards: h)
    }

    func testCoverageNeverReadsCompleteWhenItIsNot() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(GroundHazardArea.unknownReason([area("a")], at: home, now: now))
        XCTAssertNotNil(GroundHazardArea.unknownReason([], at: home, now: now))
        XCTAssertNotNil(GroundHazardArea.unknownReason([area("a", reason: "x")], at: home, now: now))
        XCTAssertNotNil(GroundHazardArea.unknownReason([area("a", age: 100 * 24 * 3600)], at: home, now: now))
        XCTAssertNotNil(GroundHazardArea.unknownReason([area("a")], at: GeoPoint(latitude: 39, longitude: 21), now: now))
    }

    /// Review of #16: both ends covered by downloads, the ground between them not.
    func testLegBetweenTwoAreasIsNotCovered() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ lat: Double, _ km: Double) -> GroundHazardArea {
            GroundHazardArea(name: "\(lat)", latitude: lat, longitude: 21, radiusKm: km, fetchedAt: now, incompleteReason: nil, hazards: [])
        }
        let path = [AirspacePathPoint(point: GeoPoint(latitude: 38, longitude: 21), item: 1, joinsPrevious: false),
                    AirspacePathPoint(point: GeoPoint(latitude: 38.2, longitude: 21), item: 2, joinsPrevious: true)] // 22 km
        func unknown(_ areas: [GroundHazardArea]) -> Bool {
            AirspaceConflicts.samples(along: path).contains { GroundHazardArea.unknownReason(areas, at: $0, now: now) != nil }
        }
        XCTAssertTrue(unknown([at(38, 5), at(38.2, 5)]))
        XCTAssertFalse(unknown([at(38, 12), at(38.2, 12)]))
    }

    func testPathSamples() {
        func p(_ lat: Double, _ lon: Double, _ joins: Bool) -> AirspacePathPoint {
            AirspacePathPoint(point: GeoPoint(latitude: lat, longitude: lon), item: 1, joinsPrevious: joins)
        }
        XCTAssertTrue(AirspaceConflicts.samples(along: []).isEmpty)
        XCTAssertEqual(AirspaceConflicts.samples(along: [p(38, 21, false), p(38, 21, true)]).count, 2) // no length
        XCTAssertEqual(AirspaceConflicts.samples(along: [p(38, 21, false), p(39, 21, false)]).count, 2) // not a leg
        XCTAssertLessThan(AirspaceConflicts.samples(along: [p(-60, 0, false), p(60, 170, true)]).count, 2010)
        XCTAssertEqual(AirspaceConflicts.samples(along: [p(38, 21, false), p(.nan, 21, true)]).count, 2)
        let over180 = AirspaceConflicts.samples(along: [p(0, 179.99, false), p(0, -179.99, true)])
        XCTAssertTrue(over180.count > 10 && over180.allSatisfy { abs($0.longitude) >= 179.98 && abs($0.longitude) <= 180 })
    }

    func testSavedAreasReplaceMergeAndRoundTrip() throws {
        let h = try parsed()
        let list = try XCTUnwrap(GroundHazardArea.adding(area("a", h), to: [area("a"), area("b", h)]))
        XCTAssertEqual(list.map { $0.name }, ["a", "b"])
        XCTAssertEqual(GroundHazardArea.merge(list).count, h.count)
        let back = try JSONDecoder().decode([GroundHazardArea].self, from: JSONEncoder().encode(list))
        XCTAssertEqual(back, list)
        let full = (0..<GroundHazardArea.maxAreas).map { area("n\($0)") }
        XCTAssertNil(GroundHazardArea.adding(area("one more"), to: full))
    }
}
