import XCTest
@testable import MAVLinkKit

final class ConditionsAndAirspaceTests: XCTestCase {
    func testEstimateWindAtAltitudeNormalAndGuards() {
        let base = 20.0
        let expected80 = base * pow(80.0 / 10.0, 0.143)
        let expected120 = base * pow(120.0 / 10.0, 0.143)

        XCTAssertEqual(FlightConditionsParser.estimateWindAtAltitude(wind10mKmh: base, altitudeMeters: 80.0), expected80, accuracy: 0.0001)
        XCTAssertEqual(FlightConditionsParser.estimateWindAtAltitude(wind10mKmh: base, altitudeMeters: 120.0), expected120, accuracy: 0.0001)
        XCTAssertEqual(FlightConditionsParser.estimateWindAtAltitude(wind10mKmh: base, altitudeMeters: 120.0, alpha: 0.0), base, accuracy: 0.0001)

        XCTAssertEqual(FlightConditionsParser.estimateWindAtAltitude(wind10mKmh: .nan, altitudeMeters: 80.0), 0.0, accuracy: 0.0001)
        XCTAssertEqual(FlightConditionsParser.estimateWindAtAltitude(wind10mKmh: base, altitudeMeters: .infinity), 0.0, accuracy: 0.0001)
        XCTAssertEqual(FlightConditionsParser.estimateWindAtAltitude(wind10mKmh: base, altitudeMeters: 80.0, alpha: .nan), 0.0, accuracy: 0.0001)
        XCTAssertEqual(FlightConditionsParser.estimateWindAtAltitude(wind10mKmh: -5.0, altitudeMeters: 80.0), 0.0, accuracy: 0.0001)
        XCTAssertEqual(FlightConditionsParser.estimateWindAtAltitude(wind10mKmh: base, altitudeMeters: 0.0), 0.0, accuracy: 0.0001)
        XCTAssertEqual(FlightConditionsParser.estimateWindAtAltitude(wind10mKmh: base, altitudeMeters: 80.0, alpha: -0.1), 0.0, accuracy: 0.0001)
    }

    func testParseMETNorway() throws {
        let json = """
        {
          "properties": {
            "timeseries": [
              {
                "time": "2026-12-13T14:00:00Z",
                "data": {
                  "instant": {
                    "details": {
                      "air_pressure_at_sea_level": 1015.4,
                      "air_temperature": 16.2,
                      "cloud_area_fraction": 35.0,
                      "wind_from_direction": 240.0,
                      "wind_speed": 5.0,
                      "wind_speed_of_gust": 8.0
                    }
                  },
                  "next_1_hours": {
                    "summary": { "symbol_code": "fair_day" },
                    "details": {
                      "precipitation_amount": 0.2,
                      "probability_of_precipitation": 15.0
                    }
                  }
                }
              }
            ]
          }
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let now = Date(timeIntervalSince1970: 1_797_171_000) // 2026-12-13T14:10Z
        let expires = now.addingTimeInterval(3600)
        let snap = try FlightConditionsParser.parseMETNorway(
            data: data,
            latitude: 59.9139,
            longitude: 10.7522,
            now: now,
            expiresAt: expires
        )

        XCTAssertEqual(snap.providerName, "MET Norway")
        XCTAssertEqual(snap.attribution, "Weather data from MET Norway (CC BY 4.0)")
        XCTAssertTrue(snap.upperWindEstimated)
        XCTAssertEqual(snap.wind10mKmh, 18.0, accuracy: 0.001)
        XCTAssertEqual(snap.wind80mKmh, FlightConditionsParser.estimateWindAtAltitude(wind10mKmh: 18.0, altitudeMeters: 80.0), accuracy: 0.001)
        XCTAssertEqual(snap.wind120mKmh, FlightConditionsParser.estimateWindAtAltitude(wind10mKmh: 18.0, altitudeMeters: 120.0), accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(snap.gustKmh), 28.8, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(snap.windDirectionDeg), 240.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(snap.temperatureC), 16.2, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(snap.cloudCoverPct), 35.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(snap.precipMm1h), 0.2, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(snap.rainProbabilityPct), 15.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(snap.pressureHpa), 1015.4, accuracy: 0.001)
        XCTAssertEqual(snap.symbolCode, "fair_day")
        XCTAssertEqual(snap.expiresAt, expires)

        let badData = try XCTUnwrap("{}".data(using: .utf8))
        XCTAssertThrowsError(try FlightConditionsParser.parseMETNorway(data: badData, latitude: 0, longitude: 0))
    }

    func testParseOpenMeteoCurrentAndHourlyNativeUpperWinds() throws {
        let json = """
        {
          "current": {
            "temperature_2m": 21.5,
            "cloud_cover": 20.0,
            "precipitation": 0.0,
            "surface_pressure": 1012.0,
            "wind_speed_10m": 14.0,
            "wind_direction_10m": 180.0,
            "wind_gusts_10m": 22.0
          },
          "hourly": {
            "time": ["2026-12-13T14:00", "2026-12-13T15:00"],
            "wind_speed_80m": [19.5, 21.0],
            "wind_speed_120m": [23.0, 24.5],
            "precipitation_probability": [10.0, 20.0]
          }
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let at = Date(timeIntervalSince1970: 1_797_171_000) // 2026-12-13T14:10Z
        let snap = try FlightConditionsParser.parseOpenMeteo(data: data, latitude: 37.7749, longitude: -122.4194, now: at)

        XCTAssertFalse(snap.upperWindEstimated)
        XCTAssertEqual(snap.wind10mKmh, 14.0, accuracy: 0.001)
        XCTAssertEqual(snap.wind80mKmh, 19.5, accuracy: 0.001)
        XCTAssertEqual(snap.wind120mKmh, 23.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(snap.gustKmh), 22.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(snap.windDirectionDeg), 180.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(snap.temperatureC), 21.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(snap.cloudCoverPct), 20.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(snap.precipMm1h), 0.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(snap.rainProbabilityPct), 10.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(snap.pressureHpa), 1012.0, accuracy: 0.001)

        // Missing upper winds triggers estimation
        let hourlyOnlyJSON = """
        {
          "hourly": {
            "time": ["2026-12-13T14:00"],
            "windspeed_10m": [10.0],
            "winddirection_10m": [90.0],
            "cloudcover": [50.0]
          }
        }
        """
        let hourlyData = try XCTUnwrap(hourlyOnlyJSON.data(using: .utf8))
        let estSnap = try FlightConditionsParser.parseOpenMeteo(data: hourlyData, latitude: 37.0, longitude: -122.0, now: at)
        XCTAssertTrue(estSnap.upperWindEstimated)
        XCTAssertEqual(estSnap.wind10mKmh, 10.0, accuracy: 0.001)
        XCTAssertEqual(estSnap.wind120mKmh, FlightConditionsParser.estimateWindAtAltitude(wind10mKmh: 10.0, altitudeMeters: 120.0), accuracy: 0.001)
    }

    func testParseNOAAKpBothFormats() throws {
        let arrayOfArrays = """
        [
          ["time_tag", "Kp", "a_running", "station_count"],
          ["2026-12-13 09:00:00.000", "2.00", "7", "8"],
          ["2026-12-13 12:00:00.000", "3.67", "22", "8"]
        ]
        """
        let d1 = try XCTUnwrap(arrayOfArrays.data(using: .utf8))
        let k1 = try FlightConditionsParser.parseNOAAKp(data: d1)
        XCTAssertEqual(k1.kpIndex, 3.67, accuracy: 0.001)
        XCTAssertEqual(k1.observedTimeTag, "2026-12-13 12:00:00.000")
        XCTAssertEqual(k1.attribution, "Geomagnetic Kp from NOAA SWPC (Public Domain)")

        let arrayOfObjects = """
        [
          {"time_tag": "2026-12-13T09:00:00", "Kp": 1.33},
          {"time_tag": "2026-12-13T12:00:00", "Kp": "4.33"}
        ]
        """
        let d2 = try XCTUnwrap(arrayOfObjects.data(using: .utf8))
        let k2 = try FlightConditionsParser.parseNOAAKp(data: d2)
        XCTAssertEqual(k2.kpIndex, 4.33, accuracy: 0.001)
        XCTAssertEqual(k2.observedTimeTag, "2026-12-13T12:00:00")
    }

    // MARK: - Verdict

    private let now = Date(timeIntervalSince1970: 1_797_000_000)
    private let site = GeoPoint(latitude: 37.0, longitude: -122.0)

    private func makeWeather(
        w120: Double = 10.0, gust: Double? = 12.0, precip: Double? = 0.0, rainProb: Double? = 10.0,
        age: TimeInterval = 0, latitude: Double = 37.0
    ) -> WeatherSnapshot {
        WeatherSnapshot(
            fetchedAt: now.addingTimeInterval(-age),
            providerName: "Test",
            attribution: "Test",
            latitude: latitude,
            longitude: -122.0,
            wind10mKmh: 10.0,
            wind80mKmh: 12.0,
            wind120mKmh: w120,
            upperWindEstimated: false,
            gustKmh: gust,
            precipMm1h: precip,
            rainProbabilityPct: rainProb,
            symbolCode: "fair_day"
        )
    }

    private func makeKp(_ value: Double = 2.0, fetchedAge: TimeInterval = 0, binStartAge: TimeInterval = 3600) -> KpSnapshot {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return KpSnapshot(fetchedAt: now.addingTimeInterval(-fetchedAge), kpIndex: value,
                          observedTimeTag: formatter.string(from: now.addingTimeInterval(-binStartAge)),
                          attribution: "NOAA")
    }

    private func verdict(
        _ weather: WeatherSnapshot?, _ kp: KpSnapshot?, restricted: Int = 0, caution: Int = 0,
        airspace: AirspaceCoverage? = nil
    ) -> (verdict: FlightVerdict, reasons: [String]) {
        FlightConditionsParser.evaluate(
            weather: weather, kp: kp,
            restrictedAirspaceCount: restricted, cautionAirspaceCount: caution,
            airspace: airspace ?? .complete(radiusKm: 15, at: now),
            site: site, now: now
        )
    }

    func testEvaluateVerdicts() {
        let go = verdict(makeWeather(w120: 15.0), makeKp())
        XCTAssertEqual(go.verdict, .go)
        XCTAssertTrue(go.reasons.isEmpty)

        XCTAssertEqual(verdict(makeWeather(w120: 24.0), makeKp()).verdict, .caution)
        XCTAssertEqual(verdict(makeWeather(), makeKp(4.2)).verdict, .caution)
        XCTAssertEqual(verdict(makeWeather(rainProb: 30.0), makeKp()).verdict, .caution)
        XCTAssertEqual(verdict(makeWeather(), makeKp(), caution: 1).verdict, .caution)

        XCTAssertEqual(verdict(makeWeather(w120: 35.0), makeKp()).verdict, .noGo)
        XCTAssertEqual(verdict(makeWeather(), makeKp(5.5)).verdict, .noGo)
        XCTAssertEqual(verdict(makeWeather(rainProb: 60.0), makeKp()).verdict, .noGo)
        XCTAssertEqual(verdict(makeWeather(precip: 1.5), makeKp()).verdict, .noGo)
        XCTAssertEqual(verdict(makeWeather(w120: 25.0), makeKp(), restricted: 1, caution: 1).verdict, .noGo)
    }

    func testMissingOrInvalidDataIsUnknownNeverGo() {
        XCTAssertEqual(verdict(nil, nil).verdict, .unknown)
        XCTAssertEqual(verdict(nil, makeKp()).verdict, .unknown)
        XCTAssertEqual(verdict(makeWeather(), nil).verdict, .unknown)
        XCTAssertEqual(verdict(makeWeather(w120: .nan), makeKp()).verdict, .unknown)
        XCTAssertEqual(verdict(makeWeather(precip: .nan, rainProb: .infinity), makeKp()).verdict, .unknown)
        XCTAssertEqual(verdict(makeWeather(precip: nil, rainProb: nil), makeKp()).verdict, .unknown)
        XCTAssertEqual(verdict(makeWeather(gust: .nan), makeKp()).verdict, .unknown)
        XCTAssertEqual(verdict(makeWeather(), makeKp(.nan)).verdict, .unknown)
        XCTAssertEqual(verdict(makeWeather(latitude: 38.0), makeKp()).verdict, .unknown)
        XCTAssertEqual(verdict(makeWeather(), makeKp(), airspace: .notSearched).verdict, .unknown)
        XCTAssertEqual(verdict(makeWeather(), makeKp(), airspace: .partial("x")).verdict, .unknown)
        XCTAssertEqual(verdict(makeWeather(), makeKp(), airspace: .areaNotCovered).verdict, .unknown)
        // Unknown outranks caution; a known NO-GO outranks unknown.
        XCTAssertEqual(verdict(nil, makeKp(), caution: 1).verdict, .unknown)
        XCTAssertEqual(verdict(nil, makeKp(5.5)).verdict, .noGo)
        XCTAssertEqual(verdict(nil, nil, restricted: 1).verdict, .noGo)
        XCTAssertEqual(verdict(makeWeather(w120: 40.0), nil, airspace: .notSearched).verdict, .noGo)
    }

    func testDataAgeBoundaries() {
        let limit = FlightConditionsParser.maxDataAgeSeconds
        XCTAssertEqual(verdict(makeWeather(age: limit), makeKp()).verdict, .go)
        XCTAssertEqual(verdict(makeWeather(age: limit + 1), makeKp()).verdict, .unknown)
        XCTAssertEqual(verdict(makeWeather(age: 3 * 86_400), makeKp()).verdict, .unknown)
        XCTAssertEqual(verdict(makeWeather(), makeKp(fetchedAge: limit)).verdict, .go)
        XCTAssertEqual(verdict(makeWeather(), makeKp(fetchedAge: limit + 1)).verdict, .unknown)
        // Kp observation: 3 h bin plus the age limit.
        XCTAssertEqual(verdict(makeWeather(), makeKp(binStartAge: limit + 3 * 3600)).verdict, .go)
        XCTAssertEqual(verdict(makeWeather(), makeKp(binStartAge: limit + 3 * 3600 + 1)).verdict, .unknown)
    }

    func testGustsAreEvaluated() {
        XCTAssertEqual(verdict(makeWeather(w120: 8.0, gust: 70.0), makeKp()).verdict, .noGo)
        XCTAssertEqual(verdict(makeWeather(w120: 8.0, gust: 25.0), makeKp()).verdict, .caution)
        XCTAssertEqual(verdict(makeWeather(w120: 8.0, gust: 12.0), makeKp()).verdict, .go)
    }

    // MARK: - Open-Meteo hour selection

    private func openMeteo(offset: Int, times: [String]) throws -> WeatherSnapshot {
        let list = times.map { "\"\($0)\"" }.joined(separator: ",")
        let json = "{\"utc_offset_seconds\":\(offset),"
            + "\"current\":{\"wind_speed_10m\":5,\"precipitation\":0},"
            + "\"hourly\":{\"time\":[\(list)],\"wind_speed_80m\":[11,22],\"wind_speed_120m\":[12,24]}}"
        // 2026-12-13T14:10Z
        return try FlightConditionsParser.parseOpenMeteo(
            data: Data(json.utf8), latitude: 37, longitude: -122, now: Date(timeIntervalSince1970: 1_797_171_000))
    }

    func testOpenMeteoPicksCurrentHourWithUTCOffset() throws {
        // UTC+2: 16:00 local is 14:00 UTC.
        let snap = try openMeteo(offset: 7200, times: ["2026-12-13T15:00", "2026-12-13T16:00"])
        XCTAssertEqual(snap.wind80mKmh, 22, accuracy: 0.001)
        XCTAssertEqual(snap.wind120mKmh, 24, accuracy: 0.001)
        XCTAssertNil(snap.uncoveredValues)
    }

    func testOpenMeteoHourlyEndingBeforeNowIsUnknown() throws {
        let snap = try openMeteo(offset: 0, times: ["2026-12-13T00:00", "2026-12-13T01:00"])
        XCTAssertEqual(snap.uncoveredValues, ["80m wind", "120m wind"])
        let result = FlightConditionsParser.evaluate(
            weather: snap, kp: nil, restrictedAirspaceCount: 0, cautionAirspaceCount: 0,
            airspace: .complete(radiusKm: 15, at: snap.fetchedAt),
            site: GeoPoint(latitude: 37, longitude: -122), now: snap.fetchedAt)
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertTrue(result.reasons.contains("120m wind has no value for this hour"))
    }

    func testVehiclePositionBeatsRememberedSite() {
        let drone = GeoPoint(latitude: 51.5, longitude: 0)
        let old = GeoPoint(latitude: 37, longitude: -122)
        func pick(_ vehicle: GeoPoint?, chose: Bool) -> FlightConditionsParser.VerdictSite {
            FlightConditionsParser.verdictSite(vehicle: vehicle, active: old, userChoseActive: chose, fallback: nil)
        }
        XCTAssertEqual(pick(drone, chose: false), .vehicle(drone))
        XCTAssertEqual(pick(drone, chose: true), .chosen(old))
        XCTAssertEqual(pick(nil, chose: false), .remembered(old))
    }

    // MARK: - Airspace safety

    private func square(_ lon: Double) -> String {
        "{\"type\":\"Polygon\",\"coordinates\":[[[\(lon),38],[\(lon + 0.1),38],[\(lon + 0.1),38.1],[\(lon),38]]]}"
    }

    func testFAASpecialUseTypeCodes() throws {
        let rows = [("P-56A", "P"), ("R-2508", "R"), ("D-1", "D"), ("A-211", "A"), ("W-237", "W"), ("BULLDOG", "MOA")]
        let features = rows.enumerated().map { index, row -> String in
            "{\"type\":\"Feature\",\"properties\":{\"OBJECTID\":\(index),\"NAME\":\"\(row.0)\","
                + "\"TYPE_CODE\":\"\(row.1)\",\"CLASS\":null},\"geometry\":\(square(-117))}"
        }
        let json = "{\"type\":\"FeatureCollection\",\"features\":[\(features.joined(separator: ","))]}"
        let zones = try AirspaceParser.parseGeoJSON(data: Data(json.utf8), source: "FAA Special Use Airspace")
        XCTAssertEqual(zones.map(\.severity), [.red, .red, .red, .amber, .amber, .amber])
        XCTAssertEqual(zones[0].category, "Prohibited")
        XCTAssertEqual(zones[1].category, "Restricted")
    }

    func testDeduplicationKeepsDistinctGeometry() {
        func zone(_ lat: Double) -> AirspaceZone {
            AirspaceZone(id: "1", name: "SAN FRANCISCO CLASS B", category: "CLASS_B", severity: .red,
                         lowerLimit: "3000 FT", upperLimit: "10000 FT",
                         shapes: [.circle(center: AirspaceCoord(lat: lat, lon: -122), radiusMeters: 1000)],
                         source: "FAA")
        }
        let zones = AirspaceParser.deduplicateAndSort([zone(37), zone(38), zone(37)])
        XCTAssertEqual(zones.count, 2)
        XCTAssertEqual(Set(zones.map(\.id)).count, 2)
    }

    private func record(
        age: TimeInterval = 0, source: String = "faa", incomplete: String? = nil, hasArea: Bool = true
    ) -> AirspaceSearchRecord {
        AirspaceSearchRecord(sourceKey: source, latitude: hasArea ? 37.6213 : nil,
                             longitude: hasArea ? -122.379 : nil, radiusKm: hasArea ? 15 : nil,
                             fetchedAt: now.addingTimeInterval(-age), incompleteReason: incomplete)
    }

    private func coverage(
        _ record: AirspaceSearchRecord?, at point: GeoPoint = GeoPoint(latitude: 37.6213, longitude: -122.379),
        usOnly: Bool = true, loading: Bool = false, failure: String? = nil
    ) -> AirspaceCoverage {
        AirspaceCoverage.resolve(record: record, sourceKey: "faa", usOnly: usOnly, point: point,
                                 isLoading: loading, failure: failure, now: now)
    }

    func testAirspaceCoverageStates() {
        XCTAssertEqual(coverage(nil), .notSearched)
        XCTAssertEqual(coverage(nil, loading: true), .loading)
        XCTAssertEqual(coverage(nil, failure: "HTTP 500"), .failed("HTTP 500"))
        XCTAssertNil(coverage(record()).unknownReason)
        XCTAssertEqual(coverage(record(source: "openAIP")), .notSearched)
        XCTAssertEqual(coverage(record(), at: GeoPoint(latitude: 34.05, longitude: -118.25)), .notSearched)
        XCTAssertEqual(coverage(record(incomplete: "cut off")), .partial("cut off"))
        XCTAssertNotNil(coverage(record(incomplete: "unknown extent", hasArea: false)).unknownReason)

        let limit = AirspaceCoverage.maxAgeSeconds
        XCTAssertNil(coverage(record(age: limit)).unknownReason)
        XCTAssertEqual(coverage(record(age: limit + 1)), .stale(now.addingTimeInterval(-limit - 1)))
    }

    func testAirspaceOutsideUSIsNeverClear() {
        let london = GeoPoint(latitude: 51.5, longitude: -0.12)
        XCTAssertEqual(coverage(record(), at: london), .areaNotCovered)
        XCTAssertFalse(coverage(record(), at: london).statusText(zoneCount: 0).contains("No zones found"))
        let foreign = [(43.65, -79.38), (49.28, -123.12), (45.5, -73.57), (32.51, -117.03), (42.30, -83.02),
                       (31.69, -106.48), (37.98, 23.73)]
        for (lat, lon) in foreign {
            XCTAssertFalse(AirspaceCoverage.faaCovers(GeoPoint(latitude: lat, longitude: lon)), "\(lat),\(lon)")
        }
        let domestic = [(37.62, -122.38), (40.71, -74.0), (25.76, -80.19), (47.6, -122.33), (32.72, -117.16),
                        (61.22, -149.9), (21.31, -157.86), (18.44, -66.0)]
        for (lat, lon) in domestic {
            XCTAssertTrue(AirspaceCoverage.faaCovers(GeoPoint(latitude: lat, longitude: lon)), "\(lat),\(lon)")
        }
    }

    func testPartialFailureAndTruncationAreReported() {
        XCTAssertNil(AirspaceCoverage.incompleteReason(failed: [], truncated: [], unreadable: []))
        XCTAssertEqual(AirspaceCoverage.incompleteReason(failed: ["SUA"], truncated: ["Class"], unreadable: []),
                       "SUA did not load; Class results were cut off")

        let cut = "{\"type\":\"FeatureCollection\",\"properties\":{\"exceededTransferLimit\":true},\"features\":[{}]}"
        let info = AirspaceParser.geoJSONPageInfo(data: Data(cut.utf8))
        XCTAssertTrue(info.exceededTransferLimit)
        XCTAssertEqual(info.featureCount, 1)
        let whole = "{\"type\":\"FeatureCollection\",\"features\":[]}"
        XCTAssertFalse(AirspaceParser.geoJSONPageInfo(data: Data(whole.utf8)).exceededTransferLimit)

        let paged = Data("{\"totalPages\":3,\"items\":[{}]}".utf8)
        XCTAssertTrue(AirspaceParser.openAIPPageInfo(data: paged, page: 1, limit: 100).hasMore)
        XCTAssertFalse(AirspaceParser.openAIPPageInfo(data: paged, page: 3, limit: 100).hasMore)
        let full = Data("[{},{}]".utf8)
        XCTAssertTrue(AirspaceParser.openAIPPageInfo(data: full, page: 1, limit: 2).hasMore)
    }

    func testParseGeoJSONFAAAndMultiPolygon() throws {
        let geoJSON = """
        {
          "type": "FeatureCollection",
          "features": [
            {
              "type": "Feature",
              "properties": {
                "NAME": "SFO Class B",
                "CLASS": "B",
                "TYPE_CODE": "CLASS",
                "LOWER_VAL": 0,
                "LOWER_UOM": "FT",
                "UPPER_VAL": 10000,
                "UPPER_UOM": "FT"
              },
              "geometry": {
                "type": "Polygon",
                "coordinates": [[
                  [-122.5, 37.5],
                  [-122.3, 37.5],
                  [-122.3, 37.7],
                  [-122.5, 37.7],
                  [-122.5, 37.5]
                ]]
              }
            },
            {
              "type": "Feature",
              "properties": {
                "NAME": "Palo Alto Airport",
                "CLASS": "D",
                "LOCAL_TYPE": "CLASS_D"
              },
              "geometry": {
                "type": "Polygon",
                "coordinates": [[
                  [-122.15, 37.44],
                  [-122.08, 37.44],
                  [-122.08, 37.48],
                  [-122.15, 37.48],
                  [-122.15, 37.44]
                ]]
              }
            },
            {
              "type": "Feature",
              "properties": {
                "NAME": "UASFM Zero Grid",
                "CEILING": 0
              },
              "geometry": {
                "type": "MultiPolygon",
                "coordinates": [
                  [[[-122.4, 37.6], [-122.35, 37.6], [-122.35, 37.65], [-122.4, 37.65], [-122.4, 37.6]]],
                  [[[-122.3, 37.6], [-122.25, 37.6], [-122.25, 37.65], [-122.3, 37.65], [-122.3, 37.6]]]
                ]
              }
            }
          ]
        }
        """
        let data = try XCTUnwrap(geoJSON.data(using: .utf8))
        let zones = try AirspaceParser.parseGeoJSON(data: data, source: "FAA")

        XCTAssertEqual(zones.count, 3)
        XCTAssertEqual(zones[0].name, "SFO Class B")
        XCTAssertEqual(zones[0].severity, .red)
        XCTAssertEqual(zones[0].lowerLimit, "0 FT")
        XCTAssertEqual(zones[0].upperLimit, "10000 FT")

        XCTAssertEqual(zones[1].name, "Palo Alto Airport")
        XCTAssertEqual(zones[1].severity, .amber)

        XCTAssertEqual(zones[2].name, "UASFM Zero Grid")
        XCTAssertEqual(zones[2].severity, .red)
        XCTAssertEqual(zones[2].shapes.count, 2)
        XCTAssertTrue(AirspaceSeverity.red < AirspaceSeverity.amber)
        XCTAssertTrue(AirspaceSeverity.amber < AirspaceSeverity.yellow)
        XCTAssertTrue(AirspaceSeverity.yellow < AirspaceSeverity.green)
    }

    func testParseOpenAIP() throws {
        let openAIP = """
        {
          "items": [
            {
              "_id": "aip-1",
              "name": "ED-R10 Restricted",
              "type": 1,
              "icaoClass": 8,
              "lowerLimit": { "value": 0, "unit": 1, "referenceDatum": 0 },
              "upperLimit": { "value": 3500, "unit": 1, "referenceDatum": 1 },
              "geometry": {
                "type": "Polygon",
                "coordinates": [[
                  [11.5, 48.1],
                  [11.7, 48.1],
                  [11.7, 48.3],
                  [11.5, 48.3],
                  [11.5, 48.1]
                ]]
              }
            }
          ]
        }
        """
        let data = try XCTUnwrap(openAIP.data(using: .utf8))
        let zones = try AirspaceParser.parseOpenAIP(data: data)

        XCTAssertEqual(zones.count, 1)
        XCTAssertEqual(zones[0].id, "aip-1")
        XCTAssertEqual(zones[0].name, "ED-R10 Restricted")
        XCTAssertEqual(zones[0].category, "Restricted")
        XCTAssertEqual(zones[0].severity, .red)
        XCTAssertEqual(zones[0].lowerLimit, "0 FT GND")
        XCTAssertEqual(zones[0].upperLimit, "3500 FT MSL")
        XCTAssertEqual(zones[0].source, "OpenAIP")
    }

    func testParseOpenAirAndSpatialQueries() {
        let openAirText = """
        * Sample OpenAir airspace file
        * Comments and blank lines should be ignored

        AC R
        AN Test Restricted Poly
        AL SFC
        AH 2500 FT
        DP 48:00:00 N 011:00:00 E
        DP 48:00:00 N 011:12:00 E
        DP 48:12:00 N 011:12:00 E
        DP 48:12:00 N 011:00:00 E
        DP 48:00:00 N 011:00:00 E

        AC D
        AN Circle Airport
        AL GND
        AH 3000 FT
        V X=48:30.0N 011:30.0E
        DC 2.0
        """

        let zones = AirspaceParser.parseOpenAir(text: openAirText, source: "Local.txt")
        XCTAssertEqual(zones.count, 2)

        let polyZone = zones[0]
        XCTAssertEqual(polyZone.name, "Test Restricted Poly")
        XCTAssertEqual(polyZone.severity, .red)
        XCTAssertEqual(polyZone.lowerLimit, "SFC")
        XCTAssertEqual(polyZone.upperLimit, "2500 FT")
        XCTAssertTrue(AirspaceParser.contains(lat: 48.1, lon: 11.1, in: polyZone))
        XCTAssertFalse(AirspaceParser.contains(lat: 48.5, lon: 11.1, in: polyZone))

        let circleZone = zones[1]
        XCTAssertEqual(circleZone.name, "Circle Airport")
        XCTAssertEqual(circleZone.severity, .amber)
        if case .circle(let center, let radius) = circleZone.shapes.first {
            XCTAssertEqual(center.lat, 48.5, accuracy: 0.0001)
            XCTAssertEqual(center.lon, 11.5, accuracy: 0.0001)
            XCTAssertEqual(radius, 3704.0, accuracy: 0.01)
        } else {
            XCTFail("Expected circle shape")
        }
        XCTAssertTrue(AirspaceParser.contains(lat: 48.51, lon: 11.5, in: circleZone))
        XCTAssertFalse(AirspaceParser.contains(lat: 48.6, lon: 11.5, in: circleZone))
        XCTAssertFalse(AirspaceParser.contains(lat: .nan, lon: 11.5, in: circleZone))

        let dist = AirspaceParser.distanceMeters(lat1: 48.5, lon1: 11.5, lat2: 48.5, lon2: 11.5)
        XCTAssertEqual(dist, 0.0, accuracy: 0.001)
        XCTAssertEqual(AirspaceParser.distanceMeters(lat1: .nan, lon1: 0, lat2: 0, lon2: 0), 0.0, accuracy: 0.001)

        // Bounding box clamping & NaN safety
        let clampedBox = AirspaceParser.boundingBox(centerLat: 84.5, centerLon: 179.5, radiusKm: 500.0)
        XCTAssertLessThanOrEqual(clampedBox.maxLat, 85.0)
        XCTAssertGreaterThanOrEqual(clampedBox.minLat, -85.0)
        XCTAssertLessThanOrEqual(clampedBox.maxLon, 180.0)
        XCTAssertGreaterThanOrEqual(clampedBox.minLon, -180.0)

        let nanBox = AirspaceParser.boundingBox(centerLat: .nan, centerLon: 10.0, radiusKm: 10.0)
        XCTAssertEqual(nanBox.minLat, 0.0, accuracy: 0.001)
        XCTAssertEqual(nanBox.maxLat, 0.0, accuracy: 0.001)
    }

    func testReadFileTellsGeoJSONFromOpenAir() {
        func ring(_ last: String) -> String { "[[11.0,48.0],[11.1,48.0],[11.1,48.1],\(last)]" }
        func geo(_ last: String) -> Data {
            Data(("\n {\"type\":\"FeatureCollection\",\"features\":[{\"type\":\"Feature\",\"properties\":{\"NAME\":\"G1\",\"TYPE_CODE\":\"P\"},"
                + "\"geometry\":{\"type\":\"Polygon\",\"coordinates\":[\(ring(last))]}}]}").utf8)
        }
        let whole = AirspaceParser.readFile(geo("[11.0,48.0]"), source: "a.geojson")
        XCTAssertEqual(whole.zones.map { $0.name }, ["G1"])
        XCTAssertEqual(whole.unreadable, 0)
        XCTAssertGreaterThan(AirspaceParser.readFile(geo("[\"x\",48.0]"), source: "a.geojson").unreadable, 0)

        let text = "AC R\nAN O1\nAL GND\nAH 3000ft\nDP 48:00:00 N 011:00:00 E\nDP 48:00:00 N 011:06:00 E\nDP 48:06:00 N 011:06:00 E\n"
        let open = AirspaceParser.readFile(Data(text.utf8), source: "b.txt")
        XCTAssertEqual(open.zones.map { $0.name }, ["O1"])
        XCTAssertEqual(open.zones.first?.source, "b.txt")
        // An umlaut in the old Windows encoding must not lose the file.
        let latin = AirspaceParser.readFile(Data(text.replacingOccurrences(of: "O1", with: "M\u{FC}nchen").data(using: .isoLatin1)!), source: "b.txt")
        XCTAssertEqual(latin.zones.map { $0.name }, ["M\u{FC}nchen"])

        XCTAssertTrue(AirspaceParser.readFile(Data(), source: "c").zones.isEmpty)
        XCTAssertTrue(AirspaceParser.readFile(Data("hello".utf8), source: "c").zones.isEmpty)
    }

    func testOnlyZonesThatCanTouchTheSearchAreaAreKept() {
        func zone(_ id: String, _ shape: AirspaceShape) -> AirspaceZone {
            AirspaceZone(id: id, name: id, category: "x", severity: .red, shapes: [shape], source: "t")
        }
        func box(_ id: String, _ lat: ClosedRange<Double>, _ lon: ClosedRange<Double>) -> AirspaceZone {
            let ring = [(lat.lowerBound, lon.lowerBound), (lat.lowerBound, lon.upperBound),
                        (lat.upperBound, lon.upperBound), (lat.upperBound, lon.lowerBound)]
            return zone(id, .polygon(ring.map { AirspaceCoord(lat: $0.0, lon: $0.1) }))
        }
        func circle(_ id: String, _ lat: Double, _ meters: Double) -> AirspaceZone {
            zone(id, .circle(center: AirspaceCoord(lat: lat, lon: 23.7), radiusMeters: meters))
        }
        // 15 km around 38 N 23.7 E: about 0.135 degrees north and 0.17 degrees east.
        let zones = [
            box("inside", 37.99...38.01, 23.69...23.71), box("around", 30...45, 10...40),
            box("edge", 38.1...38.5, 23.6...23.8), box("far north", 39...39.5, 23.6...23.8),
            box("far east", 37.9...38.1, 24.5...25), circle("circle near", 38.2, 10_000),
            circle("circle far", 38.5, 10_000)
        ]
        let kept = AirspaceParser.zones(zones, near: GeoPoint(latitude: 38, longitude: 23.7), radiusKm: 15)
        XCTAssertEqual(kept.map { $0.id }, ["inside", "around", "edge", "circle near"])
        let dateLine = AirspaceParser.zones([box("across", -0.1...0.1, -180 ... -179.95)],
                                            near: GeoPoint(latitude: 0, longitude: 179.99), radiusKm: 15)
        XCTAssertEqual(dateLine.count, 1)
    }

    func testCountrySamplePointsCoverTheDiagonals() {
        let small = AirspaceParser.samplePoints(center: GeoPoint(latitude: 38, longitude: 23.7), radiusKm: 15)
        XCTAssertEqual(small.count, 9)
        for p in small.dropFirst() {
            let d = AirspaceParser.distanceMeters(lat1: 38, lon1: 23.7, lat2: p.latitude, lon2: p.longitude)
            XCTAssertEqual(d, 15_000, accuracy: 150)
        }
        // 100 km around Vienna: Hungary is only in the south-east.
        let large = AirspaceParser.samplePoints(center: GeoPoint(latitude: 48.2, longitude: 16.4), radiusKm: 100)
        XCTAssertEqual(large.count, 17)
        XCTAssertTrue(large.contains { $0.latitude < 47.7 && $0.longitude > 17.2 })
        let dateLine = AirspaceParser.samplePoints(center: GeoPoint(latitude: 0, longitude: 179.99), radiusKm: 15)
        XCTAssertTrue(dateLine.allSatisfy { abs($0.longitude) <= 180 })
        XCTAssertTrue(dateLine.contains { $0.longitude < 0 })
    }

    func testStatusTextNeverSaysNoZonesWhenZonesAreLoaded() {
        let complete = AirspaceCoverage.complete(radiusKm: 50, at: Date())
        XCTAssertTrue(complete.statusText(zoneCount: 0).hasPrefix("No zones found"))
        XCTAssertFalse(complete.statusText(zoneCount: 3).contains("No zones"))
        XCTAssertFalse(AirspaceCoverage.areaNotCovered.statusText(zoneCount: 0).contains("No zones"))
    }
}
