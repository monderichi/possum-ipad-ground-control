// Ground hazards (power lines, railways, main roads, schools, ...) for the Fly and Plan maps, from OpenStreetMap data
// through an Overpass server. Data © OpenStreetMap contributors, ODbL 1.0. Warnings only, nothing is blocked.
//
// There is no built-in server: the public ones do not allow commercial apps, so the user enters the address of a server
// they run or may use (Setup > Conditions & NFZ). Without one nothing is sent and nothing counts as checked.

import Foundation
import MAVLinkKit

@MainActor
final class GroundHazardService: ObservableObject {
    static let shared = GroundHazardService()

    static let attribution = "Hazards © OpenStreetMap contributors (ODbL)"
    static let disclaimer = "Made by volunteers: hazards can be missing or misplaced. Always look for yourself."
    /// One tap on the map loads this much around the map centre.
    static let searchRadiusKm = 5.0

    private enum Key {
        static let show = "map.showHazards"
        static let server = "hazards.server"
        static let lost = "hazards.savedLost"
    }

    private struct Stored: Codable {
        var live: GroundHazardArea?
        var areas: [GroundHazardArea]
    }

    @Published var showOnMap: Bool {
        didSet { UserDefaults.standard.set(showOnMap, forKey: Key.show) }
    }
    /// Address of the user's Overpass server; empty = not set up.
    @Published var server: String {
        didSet { UserDefaults.standard.set(server, forKey: Key.server) }
    }
    /// The last search together with all saved areas: what is drawn and checked.
    @Published private(set) var hazards: [GroundHazard] = []
    @Published private(set) var version = 0
    /// Loading or saving; one job at a time, so changes of the stored areas cannot race.
    @Published private(set) var isBusy = false
    @Published private(set) var savedAreas: [GroundHazardArea] = []
    /// Why the last search failed; shown on the map.
    @Published private(set) var searchError: String?
    /// Result of the last save of an offline area.
    @Published private(set) var areaMessage: String?

    /// The saved file was unreadable. Stays until hazards are saved again, so Plan does not fall silent meanwhile.
    @Published private(set) var savedHazardsLost = false {
        didSet { UserDefaults.standard.set(savedHazardsLost, forKey: Key.lost) }
    }

    private(set) var index = GroundHazardIndex(hazards: [])
    private var live: GroundHazardArea?
    private let fileURL = DocumentsStore.shared.airspace.appendingPathComponent("saved/hazards.json")

    private init() {
        let d = UserDefaults.standard
        showOnMap = d.bool(forKey: Key.show)
        server = d.string(forKey: Key.server) ?? ""
        if LaunchHook.bool("MPResetAirspace") { // UI tests start without earlier hazards
            try? FileManager.default.removeItem(at: fileURL)
            d.removeObject(forKey: Key.lost)
        }
        savedHazardsLost = d.bool(forKey: Key.lost)
        load()
    }

    /// The rules of this server exclude commercial apps (wiki.openstreetmap.org/wiki/Overpass_API), so the app never offers it.
    var serverExcludesPaidApps: Bool {
        guard let host = URL(string: server.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased() else { return false }
        return host == "overpass-api.de" || host.hasSuffix(".overpass-api.de")
    }

    var hasServer: Bool { !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Anything loaded or tried: only then does Plan say that a mission was not fully checked.
    var isInUse: Bool { showOnMap || live != nil || !savedAreas.isEmpty || savedHazardsLost }

    /// nil only when a complete, recent download covers the point.
    func unknownReason(at point: GeoPoint?) -> String? {
        GroundHazardArea.unknownReason(savedAreas + [live].compactMap { $0 }, at: point, now: Date())
    }

    // MARK: - Search and saved areas

    func search(center: GeoPoint) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        searchError = nil
        do {
            let area = try await fetch(name: "", center: center, radiusKm: Self.searchRadiusKm)
            live = area
            await rebuild()
            // Kept for the next start; the search itself worked even when this fails.
            try? await write(savedAreas)
        } catch {
            searchError = "Ground hazards not loaded: \(error.localizedDescription)"
        }
    }

    /// Saves the hazards around `center` with the offline area `name`. A failure keeps what was saved before.
    func saveArea(name: String, center: GeoPoint, radiusKm: Double) async {
        let notSaved = "Ground hazards not saved for \(name): "
        guard !isBusy else {
            areaMessage = notSaved + "another download is running. Try again."
            return
        }
        isBusy = true
        defer { isBusy = false }
        areaMessage = nil
        let radius = min(max(radiusKm.isFinite ? radiusKm : 5, 1), GroundHazardParser.maxRadiusKm)
        do {
            let area = try await fetch(name: name, center: center, radiusKm: radius)
            if area.incompleteReason != nil, let old = savedAreas.first(where: { $0.name == name }),
               old.incompleteReason == nil, old.latitude == area.latitude, old.longitude == area.longitude {
                areaMessage = notSaved + "\(area.incompleteReason ?? ""). The old hazards are kept."
                return
            }
            guard let list = GroundHazardArea.adding(area, to: savedAreas) else {
                areaMessage = notSaved + "too many hazards or areas are saved already. Delete an area or lower the radius."
                return
            }
            try await write(list)
            savedAreas = list
            savedHazardsLost = false
            await rebuild()
            showOnMap = true
            var text = "Saved \(area.hazards.count) ground hazard(s) for \(name), \(Int(radius)) km."
            if radius < radiusKm { text += " Hazards are limited to \(Int(radius)) km around the centre." }
            if let why = area.incompleteReason { text += " The data is incomplete: \(why)." }
            areaMessage = text
        } catch {
            areaMessage = notSaved + error.localizedDescription
        }
    }

    func removeArea(named name: String) async {
        guard savedAreas.contains(where: { $0.name == name }) else { return }
        guard !isBusy else {
            areaMessage = "Ground hazards of \(name) not deleted: a download is running. Try again."
            return
        }
        isBusy = true
        defer { isBusy = false }
        let list = savedAreas.filter { $0.name != name }
        do {
            try await write(list)
            savedAreas = list
            areaMessage = nil
            await rebuild()
        } catch {
            areaMessage = "Could not delete the ground hazards of \(name): \(error.localizedDescription)"
        }
    }

    // MARK: - Server

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private func fetch(name: String, center: GeoPoint, radiusKm: Double) async throws -> GroundHazardArea {
        guard center.latitude.isFinite, center.longitude.isFinite,
              abs(center.latitude) <= 85, abs(center.longitude) <= 180 else { throw Failure("invalid position.") }
        let typed = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else {
            throw Failure("no map data server is set. Enter one in Setup > Conditions & NFZ > Ground Hazards.")
        }
        guard let url = URL(string: typed), let host = url.host, !host.isEmpty,
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            throw Failure("the server address must start with https:// or http://.")
        }
        guard await LookupConsent.shared.ask() else { throw Failure(LookupConsent.refused) }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        request.setValue("PossumPilot/\(version) (iPadOS ground control station)", forHTTPHeaderField: "User-Agent")
        let query = GroundHazardParser.overpassQuery(center: center, radiusKm: radiusKm)
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        request.httpBody = Data("data=\(encoded)".utf8)
        var (data, response) = try await URLSession.shared.data(for: request)
        var status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // Overpass servers answer 502 to 504 when they are full; retry with growing pauses.
        for pause: UInt64 in [4, 8] where (502...504).contains(status) {
            try await Task.sleep(nanoseconds: pause * 1_000_000_000)
            (data, response) = try await URLSession.shared.data(for: request)
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
        }
        if status == 429 || (502...504).contains(status) { throw Failure("the map data server is busy. Try again in a minute.") }
        guard (200...299).contains(status) else { throw Failure("the map data server answered with error \(status).") }
        let answer = data
        return try await Task.detached(priority: .userInitiated) {
            guard let result = try? GroundHazardParser.parse(answer) else {
                throw Failure("the answer of the map data server could not be read.")
            }
            // Stopped before it sent anything: nothing was learned about this place.
            if result.hazards.isEmpty, let why = result.incompleteReason { throw Failure("\(why). Try a smaller radius.") }
            return GroundHazardArea(name: name, latitude: center.latitude, longitude: center.longitude,
                                    radiusKm: radiusKm, fetchedAt: Date(), incompleteReason: result.incompleteReason,
                                    hazards: result.hazards)
        }.value
    }

    // MARK: - Storage

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        guard let stored = try? JSONDecoder().decode(Stored.self, from: data) else {
            // Keep the unreadable file for support, and say so: silently losing hazards would look like "none here".
            let aside = fileURL.deletingLastPathComponent().appendingPathComponent("hazards.corrupt.json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: fileURL, to: aside)
            savedHazardsLost = true // Plan keeps saying "not checked" even with the layer off
            areaMessage = "Saved ground hazards could not be read; save those areas again."
            searchError = areaMessage
            return
        }
        live = stored.live
        savedAreas = stored.areas
        hazards = GroundHazardArea.merge(savedAreas + [live].compactMap { $0 })
        index = GroundHazardIndex(hazards: hazards)
        version = 1
    }

    private func write(_ areas: [GroundHazardArea]) async throws {
        let stored = Stored(live: live, areas: areas)
        let url = fileURL
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(stored).write(to: url, options: .atomic)
        }.value
    }

    private func rebuild() async {
        let areas = savedAreas + [live].compactMap { $0 }
        let built = await Task.detached(priority: .userInitiated) { () -> ([GroundHazard], GroundHazardIndex) in
            let all = GroundHazardArea.merge(areas)
            return (all, GroundHazardIndex(hazards: all))
        }.value
        hazards = built.0
        index = built.1
        version += 1
    }
}
