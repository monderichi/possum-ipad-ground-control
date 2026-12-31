import XCTest
@testable import MAVLinkKit

final class AirspaceConflictsTests: XCTestCase {
    private func p(_ lat: Double, _ lon: Double) -> GeoPoint { GeoPoint(latitude: lat, longitude: lon) }

    private func zone(_ name: String, _ ring: [(Double, Double)], severity: AirspaceSeverity = .red) -> AirspaceZone {
        AirspaceZone(id: name, name: name, category: "Prohibited", severity: severity,
                     shapes: [.polygon(ring.map { AirspaceCoord(lat: $0.0, lon: $0.1) })], source: "test")
    }

    private func circle(_ name: String, _ lat: Double, _ lon: Double, _ radius: Double) -> AirspaceZone {
        AirspaceZone(id: name, name: name, category: "Restricted", severity: .red,
                     shapes: [.circle(center: AirspaceCoord(lat: lat, lon: lon), radiusMeters: radius)], source: "test")
    }

    /// Unit square: lat 0...1, lon 0...1.
    private var square: AirspaceZone { zone("SQ", [(0, 0), (0, 1), (1, 1), (1, 0), (0, 0)]) }

    private func path(_ points: [GeoPoint]) -> [AirspacePathPoint] {
        points.enumerated().map { AirspacePathPoint(point: $0.element, item: $0.offset) }
    }

    private func items(_ zones: [AirspaceZone], _ points: [GeoPoint]) -> [[Int]] {
        AirspaceIndex(zones: zones).conflicts(path: path(points)).map { $0.items }
    }

    func testPointInsideAndOutside() {
        XCTAssertEqual(items([square], [p(0.5, 0.5)]), [[0]])
        XCTAssertEqual(items([square], [p(2, 2), p(3, 3)]), [])
    }

    func testLegPassingThroughEntirely() {
        XCTAssertEqual(items([square], [p(0.5, -1), p(0.5, 2)]), [[0, 1]])
    }

    func testLegClippingACorner() {
        XCTAssertEqual(items([square], [p(0.8, -0.2), p(1.1, 0.2)]), [[0, 1]])
    }

    func testLegTouchingEdgeOrCorner() {
        XCTAssertEqual(items([square], [p(1, -1), p(1, 2)]), [[0, 1]], "along the top edge")
        XCTAssertEqual(items([square], [p(2, 0), p(0, 2)]), [[0, 1]], "through the corner (1, 1)")
        XCTAssertEqual(items([square], [p(1.001, -1), p(1.001, 2)]), [], "just outside")
    }

    func testConcavePolygon() {
        // U shape open to the north.
        let u = zone("U", [(0, 0), (0, 3), (3, 3), (3, 2), (1, 2), (1, 1), (3, 1), (3, 0)])
        XCTAssertEqual(items([u], [p(2, 1.5), p(4, 1.5)]), [], "inside the notch")
        XCTAssertEqual(items([u], [p(2, 1.5), p(2.5, 2.5)]), [[1]])
        XCTAssertEqual(items([u], [p(2, -1), p(2, 4)]), [[0, 1]], "crosses both arms")
    }

    func testCircle() {
        let c = circle("C", 0, 0, 1000)
        XCTAssertEqual(items([c], [p(0, -0.05), p(0, 0.05)]), [[0, 1]], "through the middle")
        XCTAssertEqual(items([c], [p(0.0085, -0.05), p(0.0085, 0.05)]), [[0, 1]], "about 945 m north")
        XCTAssertEqual(items([c], [p(0.0095, -0.05), p(0.0095, 0.05)]), [], "about 1056 m north")
        XCTAssertEqual(items([c], [p(0, 0.02), p(0, 0.05)]), [], "beyond the end of the segment")
        XCTAssertEqual(items([c], [p(0, 0.005)]), [[0]])
    }

    func testAntimeridianCircle() {
        let c = circle("C", 0, 180, 1000)
        XCTAssertEqual(items([c], [p(0, 179.95), p(0, -179.95)]), [[0, 1]])
        XCTAssertEqual(items([c], [p(0.05, 179.95), p(0.05, -179.95)]), [])
    }

    func testAntimeridianLegDoesNotGoTheLongWay() {
        let atZero = zone("Z", [(-1, -1), (-1, 1), (1, 1), (1, -1)])
        XCTAssertEqual(items([atZero], [p(0, 179), p(0, -179)]), [])
        let eastSide = zone("E", [(-1, -179.9), (-1, -179.5), (1, -179.5), (1, -179.9)])
        XCTAssertEqual(items([eastSide], [p(0, 179), p(0, -179)]), [[0, 1]])
        XCTAssertEqual(items([eastSide], [p(0, -179), p(0, 179)]), [[0, 1]])
    }

    func testInvalidDuplicateAndZeroLength() {
        XCTAssertEqual(items([square], [p(0.5, -1), p(.nan, 0), p(0.5, 2)]), [], "no leg across an invalid point")
        XCTAssertEqual(items([square], [p(.infinity, 0), p(91, 0), p(0, 181)]), [])
        XCTAssertEqual(items([square], [p(2, 2), p(2, 2)]), [])
        XCTAssertEqual(items([square], [p(0.5, 0.5), p(0.5, 0.5)]), [[0, 1]])
    }

    func testBadZonesAreIgnored() {
        let line = zone("L", [(0, 0), (1, 1)])
        let nan = zone("N", [(0, 0), (0, .nan), (1, 1)])
        XCTAssertEqual(items([line, nan, circle("C", 0, 0, -1)], [p(0.5, -1), p(0.5, 2)]), [])
    }

    func testOnlyRedAndAmberRedFirst() {
        let ring: [(Double, Double)] = [(0, 0), (0, 1), (1, 1), (1, 0)]
        let zones = [zone("A", ring, severity: .amber), zone("Y", ring, severity: .yellow),
                     zone("G", ring, severity: .green), zone("R", ring)]
        XCTAssertEqual(AirspaceIndex(zones: zones).zonesContaining(p(0.5, 0.5)).map { $0.name }, ["R", "A"])
    }

    func testBreakInPath() {
        let points = [AirspacePathPoint(point: p(0.5, -1), item: 0),
                      AirspacePathPoint(point: p(0.5, 2), item: 1, joinsPrevious: false)]
        XCTAssertEqual(AirspaceIndex(zones: [square]).conflicts(path: points), [])
    }

    func testMissionPath() {
        let mission = [
            MissionItem(frame: MAVFrame.global, latitude: 10, longitude: 10),
            MissionItem(command: MissionCmd.takeoff),
            MissionItem(latitude: 11, longitude: 11),
            MissionItem(command: MissionCmd.doJump, param1: 1),
            MissionItem(command: 201, latitude: 50, longitude: 50), // ROI is not flown to
            MissionItem(latitude: 0, longitude: 0),
            MissionItem(latitude: 12, longitude: 12),
            MissionItem(command: MissionCmd.returnToLaunch),
        ]
        let out = AirspaceConflicts.missionPath(items: mission, home: nil)
        XCTAssertEqual(out.map { $0.item }, [0, 2, 6, 7])
        XCTAssertEqual(out.map { $0.joinsPrevious }, [false, true, true, true])
        XCTAssertEqual(out.last?.point, p(10, 10))
        XCTAssertEqual(AirspaceConflicts.missionPath(items: mission, home: p(1, 1)).first?.point, p(1, 1))
        XCTAssertEqual(AirspaceConflicts.missionPath(items: [mission[0]], home: nil), [])
        XCTAssertEqual(AirspaceConflicts.missionPath(items: [], home: p(1, 1)), [])
    }

    func testReturnToLaunchLegCrossesZone() {
        // Home west of the square, waypoints go round it, RTL flies straight back through it.
        let mission = [
            MissionItem(latitude: 0.5, longitude: -1),
            MissionItem(latitude: 3, longitude: -1),
            MissionItem(latitude: 3, longitude: 2),
            MissionItem(latitude: 0.5, longitude: 2),
            MissionItem(command: MissionCmd.returnToLaunch),
        ]
        let out = AirspaceIndex(zones: [square]).conflicts(path: AirspaceConflicts.missionPath(items: mission, home: nil))
        XCTAssertEqual(out.map { $0.items }, [[3, 4]])
    }

    func testAhead() {
        let index = AirspaceIndex(zones: [circle("C", 0, 0, 100)])
        // 0.002 deg south = 222 m from the centre, 122 m from the edge.
        let here = p(-0.002, 0)
        let hit = index.redZoneAhead(from: here, velocityNorth: 10, velocityEast: 0)
        XCTAssertEqual(hit?.meters ?? 0, 122, accuracy: 2)
        XCTAssertNil(index.redZoneAhead(from: here, velocityNorth: -10, velocityEast: 0), "flying away")
        XCTAssertNil(index.redZoneAhead(from: here, velocityNorth: 2, velocityEast: 0), "range is 100 m")
        XCTAssertNil(index.redZoneAhead(from: here, velocityNorth: 0, velocityEast: 0), "no track")
        XCTAssertNotNil(index.redZoneAhead(from: p(-0.0015, 0), velocityNorth: 1, velocityEast: 0), "within 100 m")
        XCTAssertNil(index.redZoneAhead(from: p(0, 0), velocityNorth: 10, velocityEast: 0), "already inside")
        XCTAssertNil(index.redZoneAhead(from: here, velocityNorth: .nan, velocityEast: 0))
        let amber = zone("A", [(0, -1), (0, 1), (1, 1), (1, -1)], severity: .amber)
        XCTAssertNil(AirspaceIndex(zones: [amber]).redZoneAhead(from: p(-0.0005, 0), velocityNorth: 10, velocityEast: 0))
    }

    func testTexts() {
        XCTAssertEqual(AirspaceConflicts.itemsText([0]), "home")
        XCTAssertEqual(AirspaceConflicts.itemsText([2, 3]), "WP 2-3")
        XCTAssertEqual(AirspaceConflicts.itemsText([5, 0, 1, 2]), "home, WP 1-2, 5")
        XCTAssertNil(AirspaceConflicts.limitsText(square))
        XCTAssertNil(AirspaceConflicts.missionSummary([]))
        let z = AirspaceZone(id: "z", name: "Z", category: "P", severity: .red, lowerLimit: "SFC", upperLimit: "400 FT",
                             shapes: [], source: "t")
        XCTAssertEqual(AirspaceConflicts.limitsText(z), "limits SFC to 400 FT")
        XCTAssertEqual(AirspaceConflicts.missionSummary([AirspaceConflict(zone: square, items: [2, 3])]),
                       "Mission enters 1 no-fly zone: SQ (WP 2-3)")
        let two = [AirspaceConflict(zone: square, items: [1]), AirspaceConflict(zone: z, items: [0])]
        XCTAssertEqual(AirspaceConflicts.missionSummary(two),
                       "Mission enters 2 no-fly zones: SQ (WP 1); Z (home, limits SFC to 400 FT)")
    }

    func testAmberOnlySummaryIsNotCalledNoFly() {
        let ring = [AirspaceCoord(lat: 0, lon: 0), AirspaceCoord(lat: 0, lon: 1), AirspaceCoord(lat: 1, lon: 1)]
        let moa = AirspaceZone(id: "m", name: "M", category: "MOA", severity: .amber, shapes: [.polygon(ring)], source: "t")
        XCTAssertEqual(AirspaceConflicts.missionSummary([AirspaceConflict(zone: moa, items: [1])]),
                       "Mission enters 1 caution zone: M (WP 1)")
    }

    private func flown(_ mission: [MissionItem]) -> [[Int]] {
        AirspaceIndex(zones: [square]).conflicts(path: AirspaceConflicts.missionPath(items: mission, home: nil))
            .map { $0.items }
    }

    func testLoiterTurnsCircleIsFlown() {
        // Home 1.1 km west of the square; the loiter centre about 100 m west of its edge.
        func mission(_ lon: Double, _ radius: Float) -> [MissionItem] {
            [MissionItem(latitude: 0.5, longitude: -0.01),
             MissionItem(command: MissionCmd.loiterTurns, param1: 1, param3: radius, latitude: 0.5, longitude: lon)]
        }
        XCTAssertEqual(flown(mission(-0.0009, 300)), [[1]])
        XCTAssertEqual(flown(mission(-0.0009, -300)), [[1]], "counter-clockwise")
        XCTAssertEqual(flown(mission(-0.0009, 0)), [], "vehicle default radius: centre only")
        XCTAssertEqual(flown(mission(-0.0028, 300)), [], "about 311 m from the edge")
    }

    func testDoJumpLeg() {
        func mission(_ target: Float, _ repeats: Float) -> [MissionItem] {
            [MissionItem(latitude: 0.5, longitude: -1),
             MissionItem(latitude: 0.5, longitude: -1),
             MissionItem(latitude: 2, longitude: -1),
             MissionItem(latitude: 2, longitude: 2),
             MissionItem(latitude: 0.5, longitude: 2),
             MissionItem(command: MissionCmd.doJump, param1: target, param2: repeats),
             MissionItem(latitude: 0.5, longitude: 3)]
        }
        XCTAssertEqual(flown(mission(1, 2)), [[1, 4]], "the next leg starts at item 4, not at the jump target")
        XCTAssertEqual(flown(mission(1, -1)), [[1, 4]])
        XCTAssertEqual(flown(mission(1, 0)), [])
        for bad in [Float(0), -3, 5, 99, .nan, .infinity] {
            XCTAssertEqual(flown(mission(bad, 2)), [], "target \(bad)")
        }
    }

    func testTakeoffPositionIsIgnored() {
        for command in [MissionCmd.takeoff, 84] {
            let mission = [
                MissionItem(latitude: 0.5, longitude: -1),
                MissionItem(command: command, latitude: 0.5, longitude: 0.5),
                MissionItem(latitude: 0.5, longitude: -2),
            ]
            XCTAssertEqual(AirspaceConflicts.missionPath(items: mission, home: nil).map { $0.item }, [0, 2])
            XCTAssertEqual(flown(mission), [])
        }
    }

    func testPresenceExitDelayAndRepeatLimit() {
        var a = AirspacePresence()
        let t = Date(timeIntervalSince1970: 1000)
        func step(_ inside: Bool, _ s: TimeInterval) -> Int {
            a.update(inside: inside ? [square] : [], now: t.addingTimeInterval(s), canSpeak: true).count
        }
        XCTAssertEqual(step(true, 0), 1)
        XCTAssertEqual(step(true, 60), 0, "only on entry")
        XCTAssertEqual(step(false, 61), 0)
        XCTAssertEqual(a.zones.count, 1, "not left yet")
        XCTAssertEqual(step(false, 63.5), 0)
        XCTAssertEqual(a.zones.count, 1)
        XCTAssertEqual(step(true, 63.8), 0, "edge jitter is not a new entry")
        XCTAssertEqual(step(false, 64), 0)
        XCTAssertEqual(step(false, 67), 0)
        XCTAssertEqual(a.zones.count, 0, "3 s outside")
        XCTAssertEqual(step(true, 68), 1, "entered again")
        _ = step(false, 70)
        _ = step(false, 73)
        XCTAssertEqual(step(true, 80), 0, "within 30 s of the last one")
        a.reset()
        XCTAssertEqual(step(true, 81), 1)
    }

    func testPresenceLostPositionDoesNotCountAsOutside() {
        var a = AirspacePresence()
        let t = Date(timeIntervalSince1970: 1000)
        _ = a.update(inside: [square], now: t, canSpeak: true)
        _ = a.update(inside: [], now: t.addingTimeInterval(1), canSpeak: true)
        a.positionLost()
        _ = a.update(inside: [], now: t.addingTimeInterval(20), canSpeak: true)
        XCTAssertEqual(a.zones.count, 1)
    }

    func testPresenceAnnouncesWhenSpeechBecomesAvailable() {
        var a = AirspacePresence()
        let t = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(a.update(inside: [square], now: t, canSpeak: false), [])
        XCTAssertEqual(a.update(inside: [square], now: t.addingTimeInterval(10), canSpeak: true), [square])
        XCTAssertEqual(a.update(inside: [square], now: t.addingTimeInterval(50), canSpeak: true), [])
    }

    // MARK: OpenAir arcs (centre 48 N 11 E, radius 10 NM = 18520 m = 0.166554 deg of latitude)

    /// Whether the point `nm` from the centre on `bearing` is inside.
    private func covers(_ zone: AirspaceZone, _ bearing: Double, _ nm: Double = 8) -> Bool {
        let d = nm * 1852 / 111_194.93
        let lat = 48 + d * cos(bearing * .pi / 180)
        let lon = 11 + d * sin(bearing * .pi / 180) / cos(48 * Double.pi / 180)
        return AirspaceParser.contains(lat: lat, lon: lon, in: zone)
    }

    private func openAir(_ body: String) -> (zones: [AirspaceZone], unreadable: Int) {
        AirspaceParser.parseOpenAirReport(text: "AC R\nAN A\nV X=48.0 11.0\n" + body)
    }

    private func assertNorthEastQuarter(_ body: String, line: UInt = #line) {
        let out = openAir(body)
        XCTAssertEqual(out.unreadable, 0, line: line)
        XCTAssertEqual(out.zones.count, 1, line: line)
        guard let z = out.zones.first else { return }
        XCTAssertTrue(covers(z, 45), line: line)
        XCTAssertTrue(covers(z, 10) && covers(z, 80), line: line)
        XCTAssertTrue(covers(z, 45, 9.9), "the arc bulges out to the radius", line: line)
        XCTAssertFalse(covers(z, 45, 10.2), line: line)
        XCTAssertFalse(covers(z, 135) || covers(z, 225) || covers(z, 315), line: line)
    }

    func testOpenAirArcByAngles() {
        assertNorthEastQuarter("DP 48.0 11.0\nDA 10, 0, 90")
        assertNorthEastQuarter("V D=-\nDP 48.0 11.0\nDA 10, 90, 0")
    }

    func testOpenAirArcByPoints() {
        assertNorthEastQuarter("DP 48.0 11.0\nDB 48.166554 11.0, 48.0 11.248911")
        assertNorthEastQuarter("V D=-\nDP 48.0 11.0\nDB 48.0 11.248911, 48.166554 11.0")
        assertNorthEastQuarter("DP 48.0 11.0\nDP 48.166554 11.0\nDB 48:09:59.6 N 011:00:00 E, 48.0 11.248911\nDP 48.0 11.0")
    }

    func testOpenAirArcAcrossNorthAndTheLongWay() throws {
        let north = try XCTUnwrap(openAir("DP 48.0 11.0\nDA 10, 315, 45").zones.first)
        XCTAssertTrue(covers(north, 0) && covers(north, 340) && covers(north, 20))
        XCTAssertFalse(covers(north, 90) || covers(north, 180) || covers(north, 270))
        let long = try XCTUnwrap(openAir("V D=-\nDP 48.0 11.0\nDA 10, 0, 90").zones.first)
        XCTAssertFalse(covers(long, 45))
        XCTAssertTrue(covers(long, 135) && covers(long, 225) && covers(long, 315))
    }

    func testOpenAirDirectionResetsPerAirspace() {
        let out = openAir("V D=-\nDP 48.0 11.0\nDA 10, 90, 0\nAC R\nAN B\nV X=48.0 11.0\nDP 48.0 11.0\nDA 10, 0, 90")
        XCTAssertEqual(out.zones.count, 2)
        XCTAssertTrue(out.zones.allSatisfy { covers($0, 45) && !covers($0, 225) })
    }

    func testOpenAirUnreadableArcIsReported() {
        let out = openAir("DP 48.0 11.0\nDP 48.2 11.0\nDP 48.0 11.3\nDA ten, 0, 90\nDB nowhere")
        XCTAssertEqual(out.zones.count, 1, "the readable outline is kept")
        XCTAssertEqual(out.unreadable, 2)
    }

    /// 700 waypoints against 500 zones must stay quick.
    func testPerformanceBound() {
        var zones: [AirspaceZone] = []
        for i in 0..<500 {
            let lat = Double(i / 25) * 0.05
            let lon = Double(i % 25) * 0.05
            zones.append(zone("Z\(i)", [(lat, lon), (lat, lon + 0.01), (lat + 0.01, lon + 0.01), (lat + 0.01, lon)]))
        }
        let points = (0..<700).map { p(Double($0 / 35) * 0.05 + 0.03, Double($0 % 35) * 0.03) }
        let index = AirspaceIndex(zones: zones)
        let start = Date()
        _ = index.conflicts(path: path(points))
        // Loose bound: tests run unoptimised on shared machines.
        XCTAssertLessThan(Date().timeIntervalSince(start), 2.0)
    }
}
