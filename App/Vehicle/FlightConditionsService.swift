// Flight conditions service: fetches location forecast (MET Norway CC BY 4.0 or user-configured Open-Meteo endpoint)
// and NOAA SWPC geomagnetic Kp index, persists saved flying sites / thresholds, and caches last reading offline.

import Combine
import Foundation
import MapKit
import MAVLinkKit

enum WeatherProvider: String, CaseIterable, Identifiable, Codable {
    case metNorway = "MET Norway + NOAA Kp (Free)"
    case customOpenMeteo = "Custom Open-Meteo API"
    var id: String { rawValue }
}

struct FlyingSite: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var latitude: Double
    var longitude: Double
}

@MainActor
final class FlightConditionsService: ObservableObject {
    static let shared = FlightConditionsService()

    private enum Key {
        static let provider = "wx.provider"
        static let customBaseURL = "wx.customBaseURL"
        static let customApiKey = "wx.customApiKey"
        static let customAttribution = "wx.customAttribution"
        static let thresholds = "wx.thresholds"
        static let savedSites = "wx.savedSites"
        static let selectedSiteId = "wx.selectedSiteId"
    }

    private struct CachedConditions: Codable {
        var weather: WeatherSnapshot?
        var kp: KpSnapshot?
        var activeLabel: String
        var activeLatitude: Double?
        var activeLongitude: Double?
    }

    /// MET Norway asks for an app name and a way to reach its makers.
    private static let userAgent = "PossumPilot/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0") (https://github.com/monderichi/possum-ipad-ground-control)"
    private static let noaaKpURLString = "https://services.swpc.noaa.gov/products/noaa-planetary-k-index.json"
    private static let cacheCoordToleranceMeters = 1000.0

    @Published var provider: WeatherProvider {
        didSet { UserDefaults.standard.set(provider.rawValue, forKey: Key.provider) }
    }
    /// Never pre-populated with a third-party commercial host; the user supplies their own endpoint.
    @Published var customBaseURL: String {
        didSet { UserDefaults.standard.set(customBaseURL, forKey: Key.customBaseURL) }
    }
    @Published var customApiKey: String {
        didSet { SecretStore.saveKey(customApiKey, Key.customApiKey) }
    }
    @Published var customAttribution: String {
        didSet { UserDefaults.standard.set(customAttribution, forKey: Key.customAttribution) }
    }
    @Published var thresholds: WeatherThresholds {
        didSet { saveJSON(thresholds, forKey: Key.thresholds) }
    }
    @Published var savedSites: [FlyingSite] {
        didSet { saveJSON(savedSites, forKey: Key.savedSites) }
    }
    @Published var selectedSiteId: UUID? {
        didSet { UserDefaults.standard.set(selectedSiteId?.uuidString, forKey: Key.selectedSiteId) }
    }

    @Published var weather: WeatherSnapshot?
    @Published var kp: KpSnapshot?
    @Published var isLoading = false
    @Published var isUsingCache = false
    @Published var errorMessage: String?
    @Published var activeLabel: String = ""
    @Published var activeCoord: GeoPoint?
    /// Not persisted: after a restart the remembered site is no longer a deliberate choice.
    @Published var userChoseSite = false

    private let cacheURL = DocumentsStore.shared.cache.appendingPathComponent("weather_cache.json")

    private init() {
        let d = UserDefaults.standard
        provider = WeatherProvider(rawValue: d.string(forKey: Key.provider) ?? "") ?? .metNorway
        customBaseURL = d.string(forKey: Key.customBaseURL) ?? ""
        customApiKey = SecretStore.loadKey(Key.customApiKey)
        customAttribution = d.string(forKey: Key.customAttribution) ?? ""
        thresholds = Self.loadJSON(WeatherThresholds.self, forKey: Key.thresholds) ?? WeatherThresholds()
        savedSites = Self.loadJSON([FlyingSite].self, forKey: Key.savedSites) ?? []
        selectedSiteId = d.string(forKey: Key.selectedSiteId).flatMap(UUID.init(uuidString:))
        loadCache()
    }

    var attributionText: String {
        switch provider {
        case .metNorway:
            return "Weather: MET Norway (CC BY 4.0) · Kp: NOAA SWPC (Public Domain)"
        case .customOpenMeteo:
            let trimmed = customAttribution.trimmingCharacters(in: .whitespacesAndNewlines)
            let source = trimmed.isEmpty ? "Custom weather endpoint" : trimmed
            return "\(source) · Kp: NOAA SWPC (Public Domain)"
        }
    }

    var customProviderProblem: String? {
        guard provider == .customOpenMeteo else { return nil }
        let trimmed = customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "Enter your custom Open-Meteo endpoint URL."
        }
        let lower = trimmed.lowercased()
        guard lower.hasPrefix("https://") || lower.hasPrefix("http://"),
              let url = customURL(lat: 0, lon: 0),
              let host = url.host, !host.isEmpty else {
            return "Custom URL must start with https:// or http://."
        }
        return nil
    }

    func evaluation(
        restrictedAirspaceCount: Int,
        cautionAirspaceCount: Int,
        airspace: AirspaceCoverage,
        site: GeoPoint?,
        now: Date
    ) -> (verdict: FlightVerdict, reasons: [String]) {
        FlightConditionsParser.evaluate(
            weather: weather,
            kp: kp,
            restrictedAirspaceCount: restrictedAirspaceCount,
            cautionAirspaceCount: cautionAirspaceCount,
            airspace: airspace,
            site: site,
            now: now,
            thresholds: thresholds
        )
    }

    /// Asks the user once before a place leaves the iPad (`LookupConsent`, set at launch). Without it nothing is sent.
    var mayLookUp: () async -> Bool = { false }

    func refresh(lat: Double, lon: Double, label: String, force: Bool = false) async {
        guard lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else {
            errorMessage = "Invalid coordinates."
            return
        }

        let target = GeoPoint(latitude: lat, longitude: lon)
        activeCoord = target
        activeLabel = label
        keepMatchingCache(for: target) // never show another site's weather under the new name

        if !force, let cached = weather,
           (cached.expiresAt ?? cached.fetchedAt.addingTimeInterval(1800)) > Date(),
           isSameArea(lat1: cached.latitude, lon1: cached.longitude, target: target),
           FlightConditionsParser.isKpCurrent(kp, now: Date()) {
            isUsingCache = true
            errorMessage = nil
            return
        }

        if provider == .customOpenMeteo, let problem = customProviderProblem {
            keepMatchingCache(for: target)
            isUsingCache = (weather != nil)
            errorMessage = problem
            return
        }

        guard let weatherURL = weatherRequestURL(lat: lat, lon: lon),
              let kpURL = URL(string: Self.noaaKpURLString) else {
            keepMatchingCache(for: target)
            isUsingCache = (weather != nil)
            errorMessage = "Invalid weather service URL."
            return
        }

        guard await mayLookUp() else {
            isUsingCache = (weather != nil)
            errorMessage = "Online lookups are off. You can allow them in Setup > Conditions & NFZ."
            return
        }

        isLoading = true
        defer { isLoading = false }
        errorMessage = nil

        var wxReq = URLRequest(url: weatherURL)
        wxReq.timeoutInterval = 12
        wxReq.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

        var kpReq = URLRequest(url: kpURL)
        kpReq.timeoutInterval = 12
        kpReq.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

        let weatherRequest = wxReq, kpRequest = kpReq // constants: the two loads run at the same time
        async let wxResult = fetchData(weatherRequest)
        async let kpResult = fetchData(kpRequest)

        let (wxOutcome, kpOutcome) = await (wxResult, kpResult)

        var newKp: KpSnapshot?
        switch kpOutcome {
        case .success(let pair):
            if let parsed = try? FlightConditionsParser.parseNOAAKp(data: pair.data) {
                newKp = parsed
                kp = parsed
            }
        case .failure:
            break
        }

        switch wxOutcome {
        case .success(let pair):
            let expiresAt = parseHTTPExpires(pair.response.value(forHTTPHeaderField: "Expires"))
                ?? Date().addingTimeInterval(1800)
            var parsed: WeatherSnapshot?
            var problem = "Could not parse weather response."
            do {
                switch provider {
                case .metNorway:
                    parsed = try FlightConditionsParser.parseMETNorway(
                        data: pair.data, latitude: lat, longitude: lon, expiresAt: expiresAt
                    )
                case .customOpenMeteo:
                    let customAttrib = customAttribution.trimmingCharacters(in: .whitespacesAndNewlines)
                    parsed = try FlightConditionsParser.parseOpenMeteo(
                        data: pair.data,
                        latitude: lat,
                        longitude: lon,
                        attribution: customAttrib.isEmpty ? "Custom Open-Meteo endpoint" : customAttrib
                    )
                }
            } catch {
                problem = "Weather not usable: \(error.localizedDescription)"
            }

            if let parsed {
                weather = parsed
                isUsingCache = false
                errorMessage = nil
                saveCache()
            } else {
                keepMatchingCache(for: target)
                isUsingCache = (weather != nil)
                errorMessage = problem
                if newKp != nil { saveCache() }
            }

        case .failure(let error):
            keepMatchingCache(for: target)
            isUsingCache = (weather != nil)
            errorMessage = friendlyError(error)
            if newKp != nil { saveCache() }
        }
    }

    func saveSite(name: String, lat: Double, lon: Double) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { return }
        let site = FlyingSite(name: trimmed, latitude: lat, longitude: lon)
        savedSites.append(site)
        selectedSiteId = site.id
    }

    func deleteSite(id: UUID) {
        savedSites.removeAll { $0.id == id }
        if selectedSiteId == id {
            selectedSiteId = nil
        }
    }

    /// `fromApple`: a result of Apple's place search. It may only be shown together with an Apple map, and neither its name nor its position may
    /// be stored (Apple Developer Program License Agreement, Attachment 6, 2.4 and 2.5): the page lets the user pick the point on a map instead.
    func searchPlace(_ query: String) async -> (name: String, point: GeoPoint, fromApple: Bool)? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Direct "lat, lon" or "lat lon" coordinate entry
        let normalized = trimmed.replacingOccurrences(of: ",", with: " ")
        let parts = normalized.split(whereSeparator: { $0.isWhitespace })
        if parts.count == 2,
           let lat = Double(parts[0]), let lon = Double(parts[1]),
           lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 {
            let label = String(format: "%.4f, %.4f", lat, lon)
            return (label, GeoPoint(latitude: lat, longitude: lon), false)
        }

        guard await mayLookUp() else { return nil }
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = trimmed
        guard let response = try? await MKLocalSearch(request: req).start(),
              let item = response.mapItems.first else {
            return nil
        }
        let coord = item.placemark.coordinate
        guard coord.latitude.isFinite, coord.longitude.isFinite,
              CLLocationCoordinate2DIsValid(coord) else {
            return nil
        }
        let name = item.name ?? item.placemark.title ?? trimmed
        return (name, GeoPoint(latitude: coord.latitude, longitude: coord.longitude), true)
    }

    // MARK: - Helpers

    private func weatherRequestURL(lat: Double, lon: Double) -> URL? {
        switch provider {
        case .metNorway: // "complete" has gusts in the Nordic countries, "compact" nowhere
            // Two decimals (about 1 km) are enough for a forecast: MET Norway keeps the position with the IP address in its logs.
            return URL(string: String(
                format: "https://api.met.no/weatherapi/locationforecast/2.0/complete?lat=%.2f&lon=%.2f",
                lat, lon
            ))
        case .customOpenMeteo:
            return customURL(lat: lat, lon: lon)
        }
    }

    private func customURL(lat: Double, lon: Double) -> URL? {
        let template = customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !template.isEmpty else { return nil }
        let latStr = String(format: "%.4f", lat)
        let lonStr = String(format: "%.4f", lon)
        let keyStr = customApiKey
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let filled = template
            .replacingOccurrences(of: "{lat}", with: latStr)
            .replacingOccurrences(of: "{lon}", with: lonStr)
            .replacingOccurrences(of: "{key}", with: keyStr)
        return URL(string: filled)
    }

    private func fetchData(_ request: URLRequest) async -> Result<(data: Data, response: HTTPURLResponse), Error> {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(URLError(.badServerResponse))
            }
            guard (200...299).contains(http.statusCode) else {
                return .failure(NSError(
                    domain: "FlightConditionsService",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"]
                ))
            }
            return .success((data, http))
        } catch {
            return .failure(error)
        }
    }

    private func parseHTTPExpires(_ header: String?) -> Date? {
        guard let header = header?.trimmingCharacters(in: .whitespacesAndNewlines), !header.isEmpty else {
            return nil
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(abbreviation: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: header)
    }

    private func isSameArea(lat1: Double, lon1: Double, target: GeoPoint) -> Bool {
        guard lat1.isFinite, lon1.isFinite else { return false }
        let d = Geo.distance(GeoPoint(latitude: lat1, longitude: lon1), target)
        return d <= Self.cacheCoordToleranceMeters
    }

    private func keepMatchingCache(for target: GeoPoint) {
        if let existing = weather, !isSameArea(lat1: existing.latitude, lon1: existing.longitude, target: target) {
            weather = nil
        }
    }

    private func friendlyError(_ error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                return "Offline — showing last cached reading if available."
            case NSURLErrorTimedOut:
                return "Weather request timed out."
            default:
                return nsError.localizedDescription
            }
        }
        return nsError.localizedDescription
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let cached = try? JSONDecoder().decode(CachedConditions.self, from: data) else {
            return
        }
        weather = cached.weather
        kp = cached.kp
        activeLabel = cached.activeLabel
        if let lat = cached.activeLatitude, let lon = cached.activeLongitude,
           lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 {
            activeCoord = GeoPoint(latitude: lat, longitude: lon)
        }
        isUsingCache = (weather != nil || kp != nil)
    }

    private func saveCache() {
        let cached = CachedConditions(
            weather: weather,
            kp: kp,
            activeLabel: activeLabel,
            activeLatitude: activeCoord?.latitude,
            activeLongitude: activeCoord?.longitude
        )
        if let data = try? JSONEncoder().encode(cached) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }

    private func saveJSON<T: Encodable>(_ value: T, forKey key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func loadJSON<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
