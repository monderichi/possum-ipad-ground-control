import Foundation
#if canImport(CoreFoundation)
import CoreFoundation
#endif

public enum FlightVerdict: String, Codable, Equatable, Sendable {
    case go = "GO"
    case caution = "CAUTION"
    case noGo = "NO-GO"
    case unknown = "UNKNOWN"
}

public struct WeatherThresholds: Codable, Equatable, Sendable {
    public var windCautionKmh: Double
    public var windNoGoKmh: Double
    public var kpCaution: Double
    public var kpNoGo: Double
    public var rainNoGoPct: Double

    public init(
        windCautionKmh: Double = 22.0,
        windNoGoKmh: Double = 32.0,
        kpCaution: Double = 4.0,
        kpNoGo: Double = 5.0,
        rainNoGoPct: Double = 50.0
    ) {
        self.windCautionKmh = windCautionKmh
        self.windNoGoKmh = windNoGoKmh
        self.kpCaution = kpCaution
        self.kpNoGo = kpNoGo
        self.rainNoGoPct = rainNoGoPct
    }
}

public struct WeatherSnapshot: Codable, Equatable, Sendable {
    public let fetchedAt: Date
    public let providerName: String
    public let attribution: String
    public let latitude: Double
    public let longitude: Double
    public let wind10mKmh: Double
    public let wind80mKmh: Double
    public let wind120mKmh: Double
    public let upperWindEstimated: Bool
    public let gustKmh: Double?
    public let windDirectionDeg: Double?
    public let temperatureC: Double?
    public let cloudCoverPct: Double?
    public let precipMm1h: Double?
    public let rainProbabilityPct: Double?
    public let pressureHpa: Double?
    public let symbolCode: String?
    public let expiresAt: Date?
    /// Values the source supplies hourly but has no entry for at fetch time.
    public let uncoveredValues: [String]?

    public init(
        fetchedAt: Date,
        providerName: String,
        attribution: String,
        latitude: Double,
        longitude: Double,
        wind10mKmh: Double,
        wind80mKmh: Double,
        wind120mKmh: Double,
        upperWindEstimated: Bool,
        gustKmh: Double? = nil,
        windDirectionDeg: Double? = nil,
        temperatureC: Double? = nil,
        cloudCoverPct: Double? = nil,
        precipMm1h: Double? = nil,
        rainProbabilityPct: Double? = nil,
        pressureHpa: Double? = nil,
        symbolCode: String? = nil,
        expiresAt: Date? = nil,
        uncoveredValues: [String]? = nil
    ) {
        self.uncoveredValues = uncoveredValues
        self.fetchedAt = fetchedAt
        self.providerName = providerName
        self.attribution = attribution
        self.latitude = latitude
        self.longitude = longitude
        self.wind10mKmh = wind10mKmh
        self.wind80mKmh = wind80mKmh
        self.wind120mKmh = wind120mKmh
        self.upperWindEstimated = upperWindEstimated
        self.gustKmh = gustKmh
        self.windDirectionDeg = windDirectionDeg
        self.temperatureC = temperatureC
        self.cloudCoverPct = cloudCoverPct
        self.precipMm1h = precipMm1h
        self.rainProbabilityPct = rainProbabilityPct
        self.pressureHpa = pressureHpa
        self.symbolCode = symbolCode
        self.expiresAt = expiresAt
    }
}

public struct KpSnapshot: Codable, Equatable, Sendable {
    public let fetchedAt: Date
    public let kpIndex: Double
    public let observedTimeTag: String
    public let attribution: String

    public init(
        fetchedAt: Date,
        kpIndex: Double,
        observedTimeTag: String,
        attribution: String
    ) {
        self.fetchedAt = fetchedAt
        self.kpIndex = kpIndex
        self.observedTimeTag = observedTimeTag
        self.attribution = attribution
    }
}

public enum FlightConditionsParser {
    private static let errorDomain = "MAVLinkKit.FlightConditionsParser"

    /// Power-law wind profile estimate from 10m reference wind speed.
    public static func estimateWindAtAltitude(
        wind10mKmh: Double,
        altitudeMeters: Double,
        alpha: Double = 0.143
    ) -> Double {
        guard wind10mKmh.isFinite, altitudeMeters.isFinite, alpha.isFinite else { return 0 }
        guard wind10mKmh > 0, altitudeMeters > 0, alpha >= 0 else { return 0 }
        if alpha == 0 {
            return wind10mKmh
        }
        let estimated = wind10mKmh * pow(altitudeMeters / 10.0, alpha)
        return estimated.isFinite ? estimated : 0
    }

    /// Parses MET Norway locationforecast 2.0 JSON into a `WeatherSnapshot`.
    public static func parseMETNorway(
        data: Data,
        latitude: Double,
        longitude: Double,
        now: Date = Date(),
        expiresAt: Date? = nil
    ) throws -> WeatherSnapshot {
        guard latitude.isFinite, longitude.isFinite else {
            throw parserError("Invalid non-finite coordinates")
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw parserError("MET Norway JSON root is not an object")
        }
        guard let properties = root["properties"] as? [String: Any],
              let timeseries = properties["timeseries"] as? [[String: Any]], !timeseries.isEmpty else {
            throw parserError("MET Norway JSON missing properties.timeseries[0]")
        }
        guard let entry = currentMETEntry(timeseries, now: now) else {
            throw parserError("The MET Norway forecast does not cover the current hour")
        }
        guard let entryData = entry["data"] as? [String: Any],
              let instant = entryData["instant"] as? [String: Any],
              let details = instant["details"] as? [String: Any] else {
            throw parserError("MET Norway JSON missing data.instant.details")
        }
        guard let windSpeedMs = finiteDouble(details["wind_speed"]), windSpeedMs >= 0 else {
            throw parserError("MET Norway JSON missing valid wind_speed")
        }

        let wind10mKmh = windSpeedMs * 3.6
        let wind80mKmh = estimateWindAtAltitude(wind10mKmh: wind10mKmh, altitudeMeters: 80.0)
        let wind120mKmh = estimateWindAtAltitude(wind10mKmh: wind10mKmh, altitudeMeters: 120.0)

        let gustKmh = finiteDouble(details["wind_speed_of_gust"]).map { $0 * 3.6 }
        let windDirectionDeg = finiteDouble(details["wind_from_direction"])
        let temperatureC = finiteDouble(details["air_temperature"])
        let cloudCoverPct = finiteDouble(details["cloud_area_fraction"])
        let pressureHpa = finiteDouble(details["air_pressure_at_sea_level"])

        let next1 = entryData["next_1_hours"] as? [String: Any]
        let next6 = entryData["next_6_hours"] as? [String: Any]
        let next1Summary = next1?["summary"] as? [String: Any]
        let next6Summary = next6?["summary"] as? [String: Any]
        let next1Details = next1?["details"] as? [String: Any]
        let next6Details = next6?["details"] as? [String: Any]

        let symbolCode = (next1Summary?["symbol_code"] as? String) ?? (next6Summary?["symbol_code"] as? String)
        let precipMm1h = finiteDouble(next1Details?["precipitation_amount"])
            ?? finiteDouble(next6Details?["precipitation_amount"])
        let rainProbabilityPct = finiteDouble(next1Details?["probability_of_precipitation"])
            ?? finiteDouble(next6Details?["probability_of_precipitation"])

        return WeatherSnapshot(
            fetchedAt: now,
            providerName: "MET Norway",
            attribution: "Weather data from MET Norway (CC BY 4.0)",
            latitude: latitude,
            longitude: longitude,
            wind10mKmh: wind10mKmh,
            wind80mKmh: wind80mKmh,
            wind120mKmh: wind120mKmh,
            upperWindEstimated: true,
            gustKmh: gustKmh,
            windDirectionDeg: windDirectionDeg,
            temperatureC: temperatureC,
            cloudCoverPct: cloudCoverPct,
            precipMm1h: precipMm1h,
            rainProbabilityPct: rainProbabilityPct,
            pressureHpa: pressureHpa,
            symbolCode: symbolCode,
            expiresAt: expiresAt
        )
    }

    /// The entry for `now`: they are 1 h apart for about two days, later 6 h. The last one counts for an hour.
    private static func currentMETEntry(_ entries: [[String: Any]], now: Date) -> [String: Any]? {
        let formatter = ISO8601DateFormatter()
        let timed = entries.compactMap { entry -> (start: Date, entry: [String: Any])? in
            (entry["time"] as? String).flatMap(formatter.date(from:)).map { ($0, entry) }
        }.sorted { $0.start < $1.start }
        guard let i = timed.lastIndex(where: { $0.start <= now }) else {
            // A new forecast may begin with the next full hour.
            return timed.first.flatMap { $0.start.timeIntervalSince(now) <= 3600 ? $0.entry : nil }
        }
        let end = i + 1 < timed.count ? timed[i + 1].start : timed[i].start.addingTimeInterval(3600)
        return now < end && now.timeIntervalSince(timed[i].start) < 6 * 3600 ? timed[i].entry : nil
    }

    /// Factor to the unit this app uses. A server may be asked for m/s, and the answer names it; nothing named means the
    /// Open-Meteo default. nil = unknown unit.
    private static func openMeteoFactor(_ unit: String?, _ known: [String: Double]) -> Double? {
        guard let unit = unit?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !unit.isEmpty else { return 1 }
        return known[unit]
    }

    /// Converts wind to km/h and precipitation to mm in place; throws for a unit it does not know.
    private static func normalizeOpenMeteoUnits(_ values: [String: Any]?, _ units: [String: Any]?) throws -> [String: Any]? {
        guard var out = values, let units else { return values }
        let speed: [String: Double] = ["km/h": 1, "kmh": 1, "m/s": 3.6, "ms": 3.6, "mp/h": 1.609344, "mph": 1.609344,
                                       "kn": 1.852, "kt": 1.852, "knots": 1.852]
        let depth: [String: Double] = ["mm": 1, "inch": 25.4, "in": 25.4]
        for (key, value) in out {
            let known: [String: Double]
            if key.hasPrefix("wind_speed") || key.hasPrefix("windspeed") || key.hasPrefix("wind_gusts") || key.hasPrefix("windgusts") {
                known = speed
            } else if key == "precipitation" {
                known = depth
            } else {
                continue
            }
            guard let factor = openMeteoFactor(units[key] as? String, known) else {
                throw parserError("Open-Meteo answer uses an unknown unit for \(key)")
            }
            if factor == 1 { continue }
            if let list = value as? [Any] {
                out[key] = list.map { finiteDouble($0).map { $0 * factor as Any } ?? NSNull() }
            } else if let v = finiteDouble(value) {
                out[key] = v * factor
            }
        }
        for (key, value) in out where key == "temperature_2m" {
            let unit = (units[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
            guard unit.hasSuffix("F") else { continue }
            func celsius(_ raw: Any) -> Any { finiteDouble(raw).map { ($0 - 32) / 1.8 as Any } ?? NSNull() }
            out[key] = (value as? [Any]).map { $0.map(celsius) as Any } ?? celsius(value)
        }
        return out
    }

    /// WMO code of Open-Meteo's `weather_code`; nil when the answer has none.
    private static func openMeteoSymbol(_ code: Double?) -> String? {
        guard let code else { return nil }
        switch code {
        case 45, 48: return "fog"
        case 95, 96, 99: return "thunderstorm"
        default: return String(format: "wmo_%.0f", code)
        }
    }

    /// Parses Open-Meteo `current` and/or `hourly` JSON into a `WeatherSnapshot`.
    public static func parseOpenMeteo(
        data: Data,
        latitude: Double,
        longitude: Double,
        providerName: String = "Custom Open-Meteo",
        attribution: String = "Weather data via custom Open-Meteo endpoint",
        now: Date = Date()
    ) throws -> WeatherSnapshot {
        guard latitude.isFinite, longitude.isFinite else {
            throw parserError("Invalid non-finite coordinates")
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw parserError("Open-Meteo JSON root is not an object")
        }

        let current = try normalizeOpenMeteoUnits(root["current"] as? [String: Any], root["current_units"] as? [String: Any])
        let hourly = try normalizeOpenMeteoUnits(root["hourly"] as? [String: Any], root["hourly_units"] as? [String: Any])
        guard current != nil || hourly != nil else {
            throw parserError("Open-Meteo JSON missing current and hourly objects")
        }

        let hour = openMeteoHourIndex(root: root, hourly: hourly, now: now)

        guard let wind10mKmh = openMeteoValue(
            primary: "wind_speed_10m",
            fallback: "windspeed_10m",
            current: current,
            hourly: hourly,
            hour: hour
        ), wind10mKmh >= 0 else {
            throw parserError("Open-Meteo JSON missing valid wind_speed_10m")
        }

        let native80 = openMeteoValue(
            primary: "wind_speed_80m",
            fallback: "windspeed_80m",
            current: current,
            hourly: hourly,
            hour: hour
        )
        let native120 = openMeteoValue(
            primary: "wind_speed_120m",
            fallback: "windspeed_120m",
            current: current,
            hourly: hourly,
            hour: hour
        )

        let upperWindEstimated = (native80 == nil || native120 == nil)
        let wind80mKmh = native80 ?? estimateWindAtAltitude(wind10mKmh: wind10mKmh, altitudeMeters: 80.0)
        let wind120mKmh = native120 ?? estimateWindAtAltitude(wind10mKmh: wind10mKmh, altitudeMeters: 120.0)

        let gustKmh = openMeteoValue(
            primary: "wind_gusts_10m",
            fallback: "windgusts_10m",
            current: current,
            hourly: hourly,
            hour: hour
        )
        let windDirectionDeg = openMeteoValue(
            primary: "wind_direction_10m",
            fallback: "winddirection_10m",
            current: current,
            hourly: hourly,
            hour: hour
        )
        let temperatureC = openMeteoValue(
            primary: "temperature_2m",
            fallback: nil,
            current: current,
            hourly: hourly,
            hour: hour
        )
        let cloudCoverPct = openMeteoValue(
            primary: "cloud_cover",
            fallback: "cloudcover",
            current: current,
            hourly: hourly,
            hour: hour
        )
        let precipMm1h = openMeteoValue(
            primary: "precipitation",
            fallback: nil,
            current: current,
            hourly: hourly,
            hour: hour
        )
        let rainProbabilityPct = openMeteoValue(
            primary: "precipitation_probability",
            fallback: nil,
            current: current,
            hourly: hourly,
            hour: hour
        )
        let pressureHpa = openMeteoValue(
            primary: "surface_pressure",
            fallback: nil,
            current: current,
            hourly: hourly,
            hour: hour
        )

        let checked: [(name: String, value: Double?, keys: [String])] = [
            ("80m wind", native80, ["wind_speed_80m", "windspeed_80m"]),
            ("120m wind", native120, ["wind_speed_120m", "windspeed_120m"]),
            ("Gust", gustKmh, ["wind_gusts_10m", "windgusts_10m"]),
            ("Precipitation", precipMm1h, ["precipitation"]),
            ("Rain probability", rainProbabilityPct, ["precipitation_probability"]),
        ]
        let uncovered = checked.filter { item in
            item.value == nil && item.keys.contains { hourly?[$0] != nil }
        }.map { $0.name }

        return WeatherSnapshot(
            fetchedAt: now,
            providerName: providerName,
            attribution: attribution,
            latitude: latitude,
            longitude: longitude,
            wind10mKmh: wind10mKmh,
            wind80mKmh: wind80mKmh,
            wind120mKmh: wind120mKmh,
            upperWindEstimated: upperWindEstimated,
            gustKmh: gustKmh,
            windDirectionDeg: windDirectionDeg,
            temperatureC: temperatureC,
            cloudCoverPct: cloudCoverPct,
            precipMm1h: precipMm1h,
            rainProbabilityPct: rainProbabilityPct,
            pressureHpa: pressureHpa,
            symbolCode: openMeteoSymbol(openMeteoValue(primary: "weather_code", fallback: "weathercode", current: current,
                                                       hourly: hourly, hour: hour)),
            expiresAt: nil,
            uncoveredValues: uncovered.isEmpty ? nil : uncovered
        )
    }

    /// Parses NOAA SWPC Kp JSON (both array-of-arrays with header and array-of-objects).
    public static func parseNOAAKp(data: Data, now: Date = Date()) throws -> KpSnapshot {
        let json = try JSONSerialization.jsonObject(with: data)
        let attribution = "Geomagnetic Kp from NOAA SWPC (Public Domain)"

        // Format (a): array of arrays with header row ["time_tag", "Kp", ...]
        if let rows = json as? [[Any]], let headerRaw = rows.first {
            let headers = headerRaw.map { ($0 as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            if let timeIdx = headers.firstIndex(of: "time_tag"),
               let kpIdx = headers.firstIndex(of: "kp") ?? headers.firstIndex(of: "kp_index") {
                var lastMatch: (tag: String, kp: Double)?
                for row in rows.dropFirst() {
                    guard row.count > timeIdx, row.count > kpIdx else { continue }
                    guard let tag = row[timeIdx] as? String, !tag.isEmpty else { continue }
                    guard let kp = finiteDouble(row[kpIdx]), kp >= 0 else { continue }
                    lastMatch = (tag, kp)
                }
                if let match = lastMatch {
                    return KpSnapshot(
                        fetchedAt: now,
                        kpIndex: match.kp,
                        observedTimeTag: match.tag,
                        attribution: attribution
                    )
                }
                throw parserError("NOAA Kp array-of-arrays contained no valid Kp row")
            }
        }

        // Format (b): array of objects [{"time_tag": "...", "Kp": 2.33, ...}]
        if let objects = json as? [[String: Any]] {
            var lastMatch: (tag: String, kp: Double)?
            for obj in objects {
                let tag = (obj["time_tag"] as? String) ?? (obj["timeTag"] as? String)
                guard let validTag = tag, !validTag.isEmpty else { continue }
                let rawKp = obj["Kp"] ?? obj["kp"] ?? obj["kp_index"]
                guard let kp = finiteDouble(rawKp), kp >= 0 else { continue }
                lastMatch = (validTag, kp)
            }
            if let match = lastMatch {
                return KpSnapshot(
                    fetchedAt: now,
                    kpIndex: match.kp,
                    observedTimeTag: match.tag,
                    attribution: attribution
                )
            }
            throw parserError("NOAA Kp array-of-objects contained no valid Kp entry")
        }

        throw parserError("Unrecognized NOAA Kp JSON format")
    }

    /// Which point the verdict is for.
    public enum VerdictSite: Equatable {
        /// A site the user picked in this session.
        case chosen(GeoPoint)
        case vehicle(GeoPoint)
        /// Remembered or fallback site, only when there is no vehicle position.
        case remembered(GeoPoint)
        case unavailable

        public var point: GeoPoint? {
            switch self {
            case .chosen(let p), .vehicle(let p), .remembered(let p): return p
            case .unavailable: return nil
            }
        }
    }

    /// A vehicle position beats any remembered site, so an old site never answers for where the drone is.
    public static func verdictSite(
        vehicle: GeoPoint?, active: GeoPoint?, userChoseActive: Bool, fallback: GeoPoint?
    ) -> VerdictSite {
        if userChoseActive, let active { return .chosen(active) }
        if let vehicle { return .vehicle(vehicle) }
        if let other = active ?? fallback { return .remembered(other) }
        return .unavailable
    }

    /// Older weather or Kp is not trusted: forecasts are hourly and Kp comes in 3 h bins, so anything beyond one bin
    /// may no longer describe the conditions.
    public static let maxDataAgeSeconds: TimeInterval = 3 * 3600
    /// Weather forecast for a point farther away than this does not describe the site.
    public static let maxWeatherDistanceMeters = 5000.0
    private static let kpBinSeconds: TimeInterval = 3 * 3600

    /// NOAA `time_tag` is UTC and marks the start of the 3 h bin.
    public static func kpObservedDate(_ tag: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: String(tag.replacingOccurrences(of: "T", with: " ").prefix(19)))
    }

    /// nil when the reading can be used.
    private static func kpProblem(_ kp: KpSnapshot?, now: Date) -> String? {
        guard let kp, kp.kpIndex.isFinite else { return "No Kp data" }
        guard let observed = kpObservedDate(kp.observedTimeTag) else { return "Kp observation time unreadable" }
        let fetchAge = now.timeIntervalSince(kp.fetchedAt)
        let binEndAge = now.timeIntervalSince(observed) - kpBinSeconds
        if fetchAge > maxDataAgeSeconds || binEndAge > maxDataAgeSeconds {
            return "Kp data is more than \(Int(maxDataAgeSeconds / 3600)) h old"
        }
        if fetchAge < -600 || binEndAge < -kpBinSeconds - 600 {
            return "Kp time is in the future (check the iPad clock)"
        }
        return nil
    }

    public static func isKpCurrent(_ kp: KpSnapshot?, now: Date) -> Bool {
        kpProblem(kp, now: now) == nil
    }

    /// nil when the forecast can be used for `site`.
    private static func weatherProblem(_ weather: WeatherSnapshot, site: GeoPoint?, now: Date) -> String? {
        if let site {
            let meters = AirspaceParser.distanceMeters(
                lat1: weather.latitude, lon1: weather.longitude, lat2: site.latitude, lon2: site.longitude)
            if !weather.latitude.isFinite || !weather.longitude.isFinite || meters > maxWeatherDistanceMeters {
                return "Weather is for a different location"
            }
        }
        let age = now.timeIntervalSince(weather.fetchedAt)
        if age > maxDataAgeSeconds { return "Weather is more than \(Int(maxDataAgeSeconds / 3600)) h old" }
        if age < -600 { return "Weather time is in the future (check the iPad clock)" }
        return nil
    }

    /// Evaluates weather, geomagnetic Kp and airspace into a verdict. A known NO-GO reason wins; otherwise any
    /// missing, old, or non-covering input gives `.unknown`.
    public static func evaluate(
        weather: WeatherSnapshot?,
        kp: KpSnapshot?,
        restrictedAirspaceCount: Int,
        cautionAirspaceCount: Int,
        airspace: AirspaceCoverage,
        site: GeoPoint?,
        now: Date,
        thresholds: WeatherThresholds = WeatherThresholds()
    ) -> (verdict: FlightVerdict, reasons: [String]) {
        var noGo: [String] = []
        var caution: [String] = []
        var unknown: [String] = []

        if restrictedAirspaceCount > 0 {
            noGo.append("Inside \(restrictedAirspaceCount) restricted airspace zone(s)")
        }
        if cautionAirspaceCount > 0 {
            caution.append("Inside \(cautionAirspaceCount) caution airspace zone(s)")
        }
        if site == nil {
            unknown.append("No site selected")
        }

        if let w = weather {
            if let problem = weatherProblem(w, site: site, now: now) {
                unknown.append(problem)
            } else {
                evaluateWind(w, thresholds: thresholds, noGo: &noGo, caution: &caution, unknown: &unknown)
                evaluateRain(w, thresholds: thresholds, noGo: &noGo, caution: &caution, unknown: &unknown)
                let symbol = (w.symbolCode ?? "").lowercased()
                if symbol.isEmpty { caution.append("Fog and thunderstorms not checked: the weather source does not report them") }
                if symbol.contains("thunder") { caution.append("Thunderstorms in the forecast") }
                if symbol.contains("fog") { caution.append("Fog in the forecast") }
            }
        } else {
            unknown.append("No weather data")
        }

        if let problem = kpProblem(kp, now: now) {
            unknown.append(problem)
        } else if let k = kp {
            if thresholds.kpNoGo.isFinite && k.kpIndex >= thresholds.kpNoGo {
                noGo.append(String(format: "Geomagnetic Kp %.1f >= %.1f limit", k.kpIndex, thresholds.kpNoGo))
            } else if thresholds.kpCaution.isFinite && k.kpIndex >= thresholds.kpCaution {
                caution.append(String(format: "Geomagnetic Kp %.1f >= %.1f caution", k.kpIndex, thresholds.kpCaution))
            }
        }

        if let why = airspace.unknownReason {
            unknown.append(why)
        }

        let reasons = noGo + caution + unknown
        if !noGo.isEmpty { return (.noGo, reasons) }
        if !unknown.isEmpty { return (.unknown, reasons) }
        if !caution.isEmpty { return (.caution, reasons) }
        return (.go, reasons)
    }

    /// Mean wind at 120 m and gusts share the wind limits. Without gusts the best result is a caution.
    private static func evaluateWind(
        _ w: WeatherSnapshot, thresholds: WeatherThresholds,
        noGo: inout [String], caution: inout [String], unknown: inout [String]
    ) {
        for name in w.uncoveredValues ?? [] {
            unknown.append("\(name) has no value for this hour")
        }
        var readings: [(label: String, kmh: Double)] = [("120m wind", w.wind120mKmh)]
        if let gust = w.gustKmh {
            readings.append(("Gusts", gust))
        } else if w.uncoveredValues?.contains("Gust") != true {
            caution.append("Gusts not checked: this weather source has none here")
        }
        for reading in readings {
            guard reading.kmh.isFinite else {
                unknown.append("\(reading.label) value is invalid")
                continue
            }
            if thresholds.windNoGoKmh.isFinite && reading.kmh >= thresholds.windNoGoKmh {
                noGo.append(String(format: "%@ %.1f km/h >= %.0f km/h limit",
                                   reading.label, reading.kmh, thresholds.windNoGoKmh))
            } else if thresholds.windCautionKmh.isFinite && reading.kmh >= thresholds.windCautionKmh {
                caution.append(String(format: "%@ %.1f km/h >= %.0f km/h caution",
                                      reading.label, reading.kmh, thresholds.windCautionKmh))
            }
        }
    }

    private static func evaluateRain(
        _ w: WeatherSnapshot, thresholds: WeatherThresholds,
        noGo: inout [String], caution: inout [String], unknown: inout [String]
    ) {
        let precip = w.precipMm1h.flatMap { $0.isFinite ? $0 : nil }
        let rainProb = w.rainProbabilityPct.flatMap { $0.isFinite ? $0 : nil }
        let invalid = (w.precipMm1h != nil && precip == nil) || (w.rainProbabilityPct != nil && rainProb == nil)
        if invalid || (precip == nil && rainProb == nil) {
            unknown.append("No valid rain data")
        }
        if let precip, precip >= 1.0 {
            noGo.append(String(format: "Precipitation %.1f mm/h >= 1.0 mm/h limit", precip))
        }
        if let rainProb {
            if thresholds.rainNoGoPct.isFinite && rainProb >= thresholds.rainNoGoPct {
                noGo.append(String(format: "Rain probability %.0f%% >= %.0f%% limit", rainProb, thresholds.rainNoGoPct))
            } else if rainProb >= 25.0 {
                caution.append(String(format: "Rain probability %.0f%% >= 25%% caution", rainProb))
            }
        }
    }

    // MARK: - Helpers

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

    /// Index of the hourly entry covering `now`, or nil. ISO times are local to the response's UTC offset;
    /// `unixtime` values are already UTC.
    private static func openMeteoHourIndex(root: [String: Any], hourly: [String: Any]?, now: Date) -> Int? {
        guard let times = hourly?["time"] as? [Any] else { return nil }
        var offset = finiteDouble(root["utc_offset_seconds"])
        if offset == nil {
            if let name = root["timezone"] as? String {
                offset = TimeZone(identifier: name).map { Double($0.secondsFromGMT(for: now)) }
            } else {
                offset = 0 // Open-Meteo's default is GMT
            }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return times.firstIndex { raw -> Bool in
            var start: Date?
            if let text = raw as? String {
                if let offset, let local = formatter.date(from: text) {
                    start = local.addingTimeInterval(-offset)
                }
            } else if let unix = finiteDouble(raw) {
                start = Date(timeIntervalSince1970: unix)
            }
            guard let start else { return false }
            let age = now.timeIntervalSince(start)
            return age >= 0 && age < 3600
        }
    }

    private static func openMeteoValue(
        primary: String,
        fallback: String?,
        current: [String: Any]?,
        hourly: [String: Any]?,
        hour: Int?
    ) -> Double? {
        if let current {
            if let v = finiteDouble(current[primary]) {
                return v
            }
            if let fallback, let v = finiteDouble(current[fallback]) {
                return v
            }
        }
        if let hourly, let hour {
            if let arr = hourly[primary] as? [Any], hour < arr.count, let v = finiteDouble(arr[hour]) {
                return v
            }
            if let fallback, let arr = hourly[fallback] as? [Any], hour < arr.count, let v = finiteDouble(arr[hour]) {
                return v
            }
        }
        return nil
    }
}
