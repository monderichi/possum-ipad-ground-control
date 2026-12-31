// Regression tests for testing/AUDIT_2026-12-27_CODE.md (CA-xx).

import Foundation
import XCTest
@testable import MAVLinkKit

final class AuditFixTests: XCTestCase {
    // MARK: CA-03 mission upload

    private func packet<M: MAVLinkMessage>(_ m: M) throws -> MAVLinkPacket {
        let bytes = MAVLinkSender(systemID: 1, componentID: 1).pack(m)
        return try XCTUnwrap(MAVLinkParser().parse(Data(bytes)).first)
    }

    private func ack(_ type: UInt8 = 0, system: UInt8 = 255, component: UInt8 = 190) throws -> MAVLinkPacket {
        try packet(MAV.MissionAck(targetSystem: system, targetComponent: component, type: type, missionType: 0))
    }

    private func request(_ seq: UInt16) throws -> MAVLinkPacket {
        try packet(MAV.MissionRequestInt(seq: seq, targetSystem: 255, targetComponent: 190, missionType: 0))
    }

    private func upload(_ count: Int) -> MissionSession {
        let s = MissionSession(targetSystem: 1)
        _ = s.startUpload(.mission, items: (0..<count).map { MissionItem(latitude: 1, longitude: Double($0), altitude: 10) }, now: 0)
        return s
    }

    func testAckBeforeTheLastItemDoesNotEndTheUpload() throws {
        let s = upload(3)
        XCTAssertTrue(s.handle(try ack(), now: 0.1).events.isEmpty, "before the first request")
        XCTAssertTrue(s.isBusy)
        for i: UInt16 in 0...1 {
            XCTAssertEqual(s.handle(try request(i), now: 0.2).messages.count, 1)
            XCTAssertTrue(s.handle(try ack(), now: 0.3).events.isEmpty, "the ACK of a guided target, after item \(i)")
        }
        XCTAssertTrue(s.isBusy)
        _ = s.handle(try request(2), now: 0.4)
        XCTAssertEqual(s.handle(try ack(), now: 0.5).events, [.uploaded(type: .mission, count: 3)])
        XCTAssertFalse(s.isBusy)
    }

    func testAckForAnotherStationIsIgnored() throws {
        let s = upload(1)
        _ = s.handle(try request(0), now: 0.1)
        XCTAssertTrue(s.handle(try ack(system: 254), now: 0.2).events.isEmpty)
        XCTAssertTrue(s.handle(try ack(4, component: 1), now: 0.2).events.isEmpty, "also a refusal")
        XCTAssertTrue(s.isBusy)
        XCTAssertEqual(s.handle(try ack(system: 0, component: 0), now: 0.3).events, [.uploaded(type: .mission, count: 1)])
    }

    func testLateRequestForAnEarlierItemDoesNotHideTheEnd() throws {
        let s = upload(2)
        for i: UInt16 in [0, 1, 0] { _ = s.handle(try request(i), now: 0.1) }
        XCTAssertEqual(s.handle(try ack(), now: 0.2).events, [.uploaded(type: .mission, count: 2)])
    }

    func testAckOfAnEmptyList() throws {
        XCTAssertEqual(upload(0).handle(try ack(), now: 0.1).events, [.uploaded(type: .mission, count: 0)])
    }

    func testARestartNeedsTheLastItemAgain() throws {
        let s = upload(2)
        _ = s.handle(try request(0), now: 0.1)
        _ = s.handle(try request(1), now: 0.2)
        XCTAssertEqual(s.handle(try ack(15), now: 5).messages.count, 1, "starts again with the count")
        XCTAssertTrue(s.handle(try ack(), now: 10).events.isEmpty)
        XCTAssertTrue(s.isBusy)
    }

    // MARK: CA-04 same vehicle on both links

    private func version(_ uid2: [UInt8] = [], uid: UInt64 = 0) -> MAV.AutopilotVersion {
        MAV.AutopilotVersion(uid: uid, uid2: uid2 + [UInt8](repeating: 0, count: 18 - uid2.count))
    }

    func testBoardIDsDecide() {
        var c = SameVehicleCheck()
        c.noteBoardID(.main, version([1, 2]))
        XCTAssertEqual(c.verdict, .unknown)
        c.noteBoardID(.backup, version([1, 3]))
        XCTAssertEqual(c.verdict, .different)
        c.noteBoardID(.backup, version([1, 2]))
        XCTAssertEqual(c.verdict, .same)
        // the same board while a mode change is still on its way over the slow link
        for t in 0..<20 {
            c.noteHeartbeat(.main, armed: true, mode: 5, now: Double(t))
            c.noteHeartbeat(.backup, armed: true, mode: 6, now: Double(t) + 0.5)
        }
        XCTAssertEqual(c.verdict, .same)
    }

    func testOlderUIDAndMissingIDs() {
        var c = SameVehicleCheck()
        c.noteBoardID(.main, version(uid: 7))
        c.noteBoardID(.backup, version())
        XCTAssertFalse(c.hasBoardID(.backup), "all zero is no ID")
        XCTAssertEqual(c.verdict, .unknown)
        c.noteBoardID(.backup, version(uid: 8))
        XCTAssertEqual(c.verdict, .different)
    }

    func testHeartbeatsThatDisagreeForFiveSeconds() {
        var c = SameVehicleCheck()
        for t in 0...4 {
            c.noteHeartbeat(.main, armed: false, mode: 5, now: Double(t))
            c.noteHeartbeat(.backup, armed: true, mode: 6, now: Double(t) + 0.1)
        }
        XCTAssertEqual(c.verdict, .unknown, "a mode change may take seconds on one link")
        for t in 5...7 {
            c.noteHeartbeat(.main, armed: false, mode: 5, now: Double(t))
            c.noteHeartbeat(.backup, armed: true, mode: 6, now: Double(t) + 0.1)
        }
        XCTAssertEqual(c.verdict, .different)
        for t in 8...30 { c.noteHeartbeat(.backup, armed: true, mode: 6, now: Double(t)) }
        XCTAssertEqual(c.verdict, .different, "stays when the main link dies")
        c.noteHeartbeat(.main, armed: true, mode: 6, now: 31)
        XCTAssertEqual(c.verdict, .unknown, "they agree")
    }

    func testModeChangeWhileTheMainLinkDiesIsNoEvidence() {
        var c = SameVehicleCheck()
        c.noteHeartbeat(.main, armed: true, mode: 5, now: 0)
        for t in 1...30 { c.noteHeartbeat(.backup, armed: true, mode: 6, now: Double(t)) }
        XCTAssertEqual(c.verdict, .unknown)
    }

    func testBlockedBackupIsNeverUsed() {
        var f = LinkFailover(now: 0)
        f.backupBlocked = true
        for t in 0...30 {
            f.noteHeartbeat(.backup, now: Double(t))
            XCTAssertNil(f.evaluate(now: Double(t), busy: false))
        }
        XCTAssertNil(f.commandUnanswered(now: 30))
        XCTAssertTrue(f.isHeard(.backup, now: 30) && !f.isUsable(.backup, now: 30), "still asked for its board ID")
        f.backupBlocked = false
        XCTAssertEqual(f.evaluate(now: 30.5, busy: false), .mainSilent)
        f.backupBlocked = true
        XCTAssertEqual(f.evaluate(now: 31, busy: true), .backupIsOtherVehicle)
        XCTAssertEqual(f.active, .main)
    }

    // MARK: CA-05 / CA-07 / CA-08 weather

    private let now = Date(timeIntervalSince1970: 1_797_171_000) // 2026-12-13T14:10Z

    private func met(_ times: [String], symbol: String = "fair_day", gust: Bool = true, at: Date? = nil) throws -> WeatherSnapshot {
        let entries = times.enumerated().map { i, t in
            "{\"time\":\"\(t)\",\"data\":{\"instant\":{\"details\":{\"wind_speed\":\(i + 1)" + (gust ? ",\"wind_speed_of_gust\":2" : "")
                + "}},\"next_1_hours\":{\"summary\":{\"symbol_code\":\"\(symbol)\"},\"details\":{\"precipitation_amount\":0}}}}"
        }
        let json = "{\"properties\":{\"timeseries\":[\(entries.joined(separator: ","))]}}"
        return try FlightConditionsParser.parseMETNorway(data: Data(json.utf8), latitude: 60, longitude: 10, now: at ?? now)
    }

    private func verdict(_ w: WeatherSnapshot) -> (verdict: FlightVerdict, reasons: [String]) {
        FlightConditionsParser.evaluate(
            weather: w, kp: KpSnapshot(fetchedAt: now, kpIndex: 1, observedTimeTag: "2026-12-13 12:00:00", attribution: ""),
            restrictedAirspaceCount: 0, cautionAirspaceCount: 0, airspace: .complete(radiusKm: 15, at: now),
            site: GeoPoint(latitude: w.latitude, longitude: w.longitude), now: now)
    }

    func testNoGustsFogAndThunderAreNeverGo() throws {
        let hour = ["2026-12-13T14:00:00Z"]
        XCTAssertEqual(verdict(try met(hour)).verdict, .go)
        let calm = verdict(try met(hour, gust: false))
        XCTAssertEqual(calm.verdict, .caution)
        XCTAssertTrue(calm.reasons.contains { $0.contains("Gusts not checked") }, "\(calm.reasons)")
        for symbol in ["fog", "rainandthunder", "lightssleetshowersandthunder_night"] {
            XCTAssertEqual(verdict(try met(hour, symbol: symbol)).verdict, .caution, symbol)
        }
    }

    func testMETEntryOfTheCurrentHour() throws {
        let day = ["2026-12-13T12:00:00Z", "2026-12-13T13:00:00Z", "2026-12-13T14:00:00Z", "2026-12-13T15:00:00Z"]
        XCTAssertEqual(try met(day).wind10mKmh, 3 * 3.6, accuracy: 0.001)
        XCTAssertEqual(try met(["2026-12-13T15:00:00Z"]).wind10mKmh, 3.6, accuracy: 0.001, "begins with the next hour")
        XCTAssertEqual(try met(["2026-12-13T12:00:00Z", "2026-12-13T18:00:00Z"]).wind10mKmh, 3.6, accuracy: 0.001, "6 h step")
        for bad in [["2020-01-01T00:00:00Z"], ["2026-12-13T13:00:00Z"], ["2026-12-13T16:00:00Z"], ["nonsense"],
                    ["2026-12-13T07:00:00Z", "2026-12-14T07:00:00Z"]] {
            XCTAssertThrowsError(try met(bad), "\(bad)")
        }
    }

    private func openMeteo(_ unit: String?, wind: Double, gust: Double, code: Int? = 0) throws -> WeatherSnapshot {
        let units = unit.map { "\"current_units\":{\"wind_speed_10m\":\"\($0)\",\"wind_gusts_10m\":\"\($0)\",\"temperature_2m\":\"°F\"}," } ?? ""
        let json = "{\(units)\"current\":{\"wind_speed_10m\":\(wind),\"wind_gusts_10m\":\(gust),\"precipitation\":0,"
            + "\"temperature_2m\":50,\"weather_code\":\(code.map(String.init) ?? "null")}}"
        return try FlightConditionsParser.parseOpenMeteo(data: Data(json.utf8), latitude: 37, longitude: -122, now: now)
    }

    func testOpenMeteoUnits() throws {
        XCTAssertEqual(verdict(try openMeteo("m/s", wind: 13, gust: 18)).verdict, .noGo)
        XCTAssertEqual(try openMeteo("m/s", wind: 10, gust: 20).gustKmh ?? 0, 72, accuracy: 0.001)
        XCTAssertEqual(try openMeteo("mp/h", wind: 10, gust: 20).wind10mKmh, 16.09344, accuracy: 0.001)
        XCTAssertEqual(try openMeteo("kn", wind: 10, gust: 20).wind10mKmh, 18.52, accuracy: 0.001)
        XCTAssertEqual(try openMeteo("km/h", wind: 10, gust: 20).wind10mKmh, 10, accuracy: 0.001)
        XCTAssertEqual(try openMeteo(nil, wind: 10, gust: 20).wind10mKmh, 10, accuracy: 0.001)
        XCTAssertEqual(try openMeteo("kn", wind: 10, gust: 20).temperatureC ?? 0, 10, accuracy: 0.001)
        XCTAssertThrowsError(try openMeteo("furlongs", wind: 1, gust: 1))
    }

    func testOpenMeteoHourlyUnitsAndWeatherCode() throws {
        let json = "{\"hourly_units\":{\"wind_speed_10m\":\"m/s\",\"precipitation\":\"inch\"},\"hourly\":{\"time\":[\"2026-12-13T14:00\"],"
            + "\"wind_speed_10m\":[5],\"precipitation\":[0.1],\"wind_speed_80m\":[null]}}"
        let w = try FlightConditionsParser.parseOpenMeteo(data: Data(json.utf8), latitude: 37, longitude: -122, now: now)
        XCTAssertEqual(w.wind10mKmh, 18, accuracy: 0.001)
        XCTAssertEqual(w.precipMm1h ?? 0, 2.54, accuracy: 0.001)
        XCTAssertEqual(verdict(try openMeteo(nil, wind: 5, gust: 8)).verdict, .go)
        let silent = verdict(try openMeteo(nil, wind: 5, gust: 8, code: nil))
        XCTAssertEqual(silent.verdict, .caution)
        XCTAssertTrue(silent.reasons.contains { $0.contains("not checked") }, "\(silent.reasons)")
        XCTAssertEqual(verdict(try openMeteo(nil, wind: 5, gust: 8, code: 45)).verdict, .caution)
        XCTAssertEqual(verdict(try openMeteo(nil, wind: 5, gust: 8, code: 95)).verdict, .caution)
    }

    // MARK: CA-06 / CA-13 / CA-14 / CA-15 airspace

    private func openAIP(_ type: Int, icaoClass: Int = 8) throws -> AirspaceZone {
        let json = "[{\"_id\":\"a\",\"name\":\"Z\",\"type\":\(type),\"icaoClass\":\(icaoClass),"
            + "\"geometry\":{\"type\":\"Polygon\",\"coordinates\":[[[0,0],[1,0],[1,1],[0,0]]]}}]"
        return try XCTUnwrap(AirspaceParser.parseOpenAIP(data: Data(json.utf8)).first)
    }

    func testEveryOpenAIPTypeWithoutAClass() throws {
        let red: Set<Int> = [1, 2, 3, 4, 12, 29, 36]
        let informationOnly: Set<Int> = [21, 27, 32, 33]
        for type in Array(0...36) + [37, 99, -1] {
            let expected: AirspaceSeverity = red.contains(type) ? .red : informationOnly.contains(type) ? .yellow : .amber
            XCTAssertEqual(try openAIP(type).severity, expected, "type \(type)")
        }
        for type in [1, 2, 3, 4, 5, 6, 7, 8, 9, 12, 13, 14, 15, 16, 17, 18, 19, 20, 22, 23, 24, 25, 26, 28, 29, 30, 31, 36, 99] {
            for icaoClass in [0, 1, 2, 3, 4, 5, 6, 7, 8] {
                let s = try openAIP(type, icaoClass: icaoClass).severity
                XCTAssertTrue(s == .red || s == .amber, "type \(type) class \(icaoClass): \(s)")
            }
        }
        XCTAssertEqual(try openAIP(25).category, "Military training area")
        XCTAssertEqual(try openAIP(0, icaoClass: 6).severity, .green, "class G")
    }

    func testUnreadableOpenAirCentreIsNotTheOldOne() {
        let text = "AC R\nAN One\nV X=48:00:00 N 011:00:00 E\nDC 2\nV X=garbage\nDC 5\n"
        let r = AirspaceParser.parseOpenAirReport(text: text)
        XCTAssertEqual(r.zones.first?.shapes.count, 1)
        XCTAssertEqual(r.unreadable, 2, "the centre and the circle that needs it")
    }

    func testDroppedGeoJSONCornersAreCounted() throws {
        func report(_ ring: String) throws -> (zones: [AirspaceZone], unreadable: Int) {
            let json = "{\"type\":\"Feature\",\"properties\":{},\"geometry\":{\"type\":\"Polygon\",\"coordinates\":[[\(ring)]]}}"
            return try AirspaceParser.parseGeoJSONReport(data: Data(json.utf8), source: "t")
        }
        XCTAssertEqual(try report("[0,0],[1,0],[1,1],[0,0]").unreadable, 0)
        XCTAssertEqual(try report("[179,0],[181,0],[181,1],[179,1],[179,0]").unreadable, 2)
        let none = try report("[181,0],[182,0],[182,1]")
        XCTAssertTrue(none.zones.isEmpty && none.unreadable > 0)
    }

    func testHostileFilesAreFast() {
        let start = Date()
        let r = AirspaceParser.parseOpenAirReport(text: "AC R\nDP " + String(repeating: "1", count: 200_000) + "\n")
        XCTAssertEqual(r.unreadable, 1)
        let zones = (0..<8000).map { i in
            AirspaceZone(id: "same", name: "\(i)", category: "R", severity: .red,
                         shapes: [.circle(center: AirspaceCoord(lat: 1, lon: 1), radiusMeters: Double(i + 1))], source: "t")
        }
        let unique = AirspaceParser.deduplicateAndSort(zones)
        XCTAssertEqual(Set(unique.map { $0.id }).count, 8000)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    func testFAAClassE() throws {
        func severity(_ type: String, floor: String, letter: String = "E") throws -> AirspaceSeverity? {
            let json = "{\"type\":\"Feature\",\"properties\":{\"CLASS\":\"\(letter)\",\"LOCAL_TYPE\":\"\(type)\",\"TYPE_CODE\":\"CLASS\","
                + "\"NAME\":\"X\",\"LOWER_VAL\":\(floor)},\"geometry\":{\"type\":\"Polygon\",\"coordinates\":[[[0,0],[1,0],[1,1],[0,0]]]}}"
            return try AirspaceParser.parseGeoJSON(data: Data(json.utf8), source: "FAA").first?.severity
        }
        XCTAssertEqual(try severity("CLASS_E2", floor: "0"), .amber, "surface area: authorization needed")
        XCTAssertEqual(try severity("CLASS_E4", floor: "null"), .amber, "floor unknown")
        XCTAssertEqual(try severity("CLASS_E5", floor: "700"), .yellow)
        XCTAssertEqual(try severity("CLASS_B", floor: "0", letter: "B"), .red)
        XCTAssertEqual(try severity("CLASS_C", floor: "0", letter: "C"), .amber)
        XCTAssertEqual(try severity("CLASS_D", floor: "0", letter: "D"), .amber)
    }
}
