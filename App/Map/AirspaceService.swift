// Airspace / NFZ service: fetches FAA Open Data (Class & Special Use Airspace), user-keyed OpenAIP,
// custom GeoJSON/OpenAir URLs, or user-imported local GeoJSON/OpenAir files, and caches results offline.

import Combine
import CoreLocation
import Foundation
import MapKit
import MAVLinkKit

enum AirspaceProvider: String, CaseIterable, Identifiable, Codable {
    case faaOpenData = "FAA Open Data (US · Free)"
    case openAIP = "OpenAIP (Global · Own Key)"
    case customGeoJSON = "Custom GeoJSON / URL"
    case localFile = "Local File (GeoJSON / OpenAir)"
    var id: String { rawValue }
}

/// Reading, sorting and saving zones. A national file takes seconds, so none of this runs on the main thread.
private enum ZoneFiles {
    /// Larger than any national airspace file.
    static let maxBytes = 30_000_000
    static let cacheQueue = DispatchQueue(label: "airspace.cache", qos: .userInitiated)

    struct LocalZones: Sendable {
        var zones: [AirspaceZone]
        /// A local file is always partial; this says so, also when parts of its outlines could not be read.
        var reason: String
    }

    static func failure(_ code: Int, _ text: String) -> NSError {
        NSError(domain: "AirspaceService", code: code, userInfo: [NSLocalizedDescriptionKey: text])
    }

    static func tooLarge() -> NSError { failure(413, "The airspace file is larger than 30 MB.") }

    static func background<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated, operation: work).value
    }

    static func read(_ data: Data, source: String) -> LocalZones {
        let found = AirspaceParser.readFile(data, source: source)
        let extent = "the extent of this file is unknown"
        return LocalZones(zones: found.zones, reason: found.unreadable > 0
            ? "some zone outlines could not be read and may be too small; " + extent : extent)
    }

    /// Reads a file the user picked and, if it holds zones, keeps a copy of it at `copy`.
    static func importFile(_ url: URL, copy: URL) throws -> LocalZones {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxBytes { throw tooLarge() }
        let data = try Data(contentsOf: url)
        var found = read(data, source: url.lastPathComponent)
        guard !found.zones.isEmpty else {
            throw failure(422, "No airspace zones could be read from \(url.lastPathComponent).")
        }
        found.zones = AirspaceParser.deduplicateAndSort(found.zones)
        try data.write(to: copy, options: .atomic)
        return found
    }
}

@MainActor
final class AirspaceService: ObservableObject {
    static let shared = AirspaceService()

    private enum Key {
        static let provider = "nfz.provider"
        static let showOnMap = "map.showNFZ"
        static let radiusKm = "nfz.radiusKm"
        static let openAIPKey = "nfz.openAIPKey"
        static let openAIPTerms = "nfz.openAIPTerms"
        static let customURL = "nfz.customURL"
        static let customKey = "nfz.customKey"
        static let customAttrib = "nfz.customAttrib"
        static let localFile = "nfz.localFile"
        static let savedLost = "nfz.savedZonesLost"
    }

    private struct CachedAirspace: Codable, Sendable {
        var zones: [AirspaceZone]
        var lastUpdated: Date?
        var lastLatitude: Double?
        var lastLongitude: Double?
        var lastLabel: String
        var search: AirspaceSearchRecord?
    }

    private struct FetchOutcome: Sendable {
        var zones: [AirspaceZone]
        var incompleteReason: String?
    }

    /// Everything needed to fetch from one source: the selected one, or the one a saved area came from.
    private struct SourceConfig {
        var provider: AirspaceProvider
        var template = ""
        var apiKey = ""
        var attribution = ""
        var file = ""

        var key: String {
            switch provider {
            case .faaOpenData, .openAIP: return provider.rawValue
            case .customGeoJSON: return "\(provider.rawValue)|\(template)"
            case .localFile: return "\(provider.rawValue)|\(file)"
            }
        }

        /// Whether a smaller radius would return fewer zones.
        var radiusFilters: Bool {
            switch provider {
            case .faaOpenData, .openAIP: return true
            case .customGeoJSON:
                return ["{radiusKm}", "{minLon}", "{minLat}", "{maxLon}", "{maxLat}"].contains { template.contains($0) }
            case .localFile: return false
            }
        }
    }

    private struct LayerResult {
        var zones: [AirspaceZone] = []
        var pages = 0
        var error: Error?
        var truncated = false
        var unreadable = false
    }

    private static let faaPageSize = 150
    private static let openAIPPageSize = 1000
    /// What `parseOpenAIPReport` reads.
    private static let openAIPFields = "_id,name,type,icaoClass,geometry,lowerLimit,upperLimit"
    private static let maxPages = 10

    private static let faaClassEndpoint = "https://services6.arcgis.com/ssFJjBXIUyZDrSYZ/arcgis/rest/services/Class_Airspace/FeatureServer/0/query"
    private static let faaSUAEndpoint = "https://services6.arcgis.com/ssFJjBXIUyZDrSYZ/arcgis/rest/services/Special_Use_Airspace/FeatureServer/0/query"
    private static let openAIPEndpoint = "https://api.core.openaip.net/api/airspaces"

    @Published var provider: AirspaceProvider {
        didSet { UserDefaults.standard.set(provider.rawValue, forKey: Key.provider) }
    }
    @Published var showOnMap: Bool {
        didSet { UserDefaults.standard.set(showOnMap, forKey: Key.showOnMap) }
    }
    @Published var radiusKm: Double {
        didSet { UserDefaults.standard.set(radiusKm, forKey: Key.radiusKm) }
    }
    @Published var openAIPKey: String {
        didSet { SecretStore.saveKey(openAIPKey, Key.openAIPKey) }
    }
    @Published var openAIPTermsAccepted: Bool {
        didSet { UserDefaults.standard.set(openAIPTermsAccepted, forKey: Key.openAIPTerms) }
    }
    @Published var customURLTemplate: String {
        didSet { UserDefaults.standard.set(customURLTemplate, forKey: Key.customURL) }
    }
    @Published var customApiKey: String {
        didSet { SecretStore.saveKey(customApiKey, Key.customKey) }
    }
    @Published var customAttribution: String {
        didSet { UserDefaults.standard.set(customAttribution, forKey: Key.customAttrib) }
    }
    @Published var selectedLocalFileName: String {
        didSet { UserDefaults.standard.set(selectedLocalFileName, forKey: Key.localFile) }
    }

    /// The live search result merged with all saved areas, whatever their source: what is drawn and checked.
    @Published var zones: [AirspaceZone] = []
    @Published var version: Int = 0
    @Published var isLoading = false
    @Published var isUsingCache = false
    @Published var lastUpdated: Date?
    @Published var lastCenter: GeoPoint?
    @Published var lastLabel: String = ""
    @Published var errorMessage: String?
    @Published var lastSearch: AirspaceSearchRecord?
    @Published var lastFailure: String?
    /// No-fly zones saved with offline areas (OfflineMapSheet), newest first.
    @Published private(set) var savedAreas: [SavedAirspaceArea] = [] { didSet { revision += 1 } }
    @Published private(set) var isSavingArea = false
    /// Result of the last area save or update.
    @Published private(set) var areaMessage: String?
    /// Saved zones could not be read; stays (also across launches) until dismissed.
    @Published private(set) var savedZonesLost = false

    /// Answers "which zones are here" for `zones`; both change together.
    private(set) var index = AirspaceIndex(zones: [])
    /// The zones of the last session are still being read.
    @Published private(set) var isRestoring = false

    private var liveZones: [AirspaceZone] = [] { didSet { revision += 1 } }
    /// Changes with `liveZones` and `savedAreas`, so that a merge of older ones is done again.
    private var revision = 0
    /// Counts searches, imports and clears: a slow earlier one must not overwrite a later one.
    private var request = 0
    /// One file at a time: a second one that cannot be read would otherwise cancel the first.
    @Published private(set) var isImporting = false
    private var restoring: Task<Void, Never>?
    /// A subfolder, so the file is not offered as an imported airspace file.
    private let savedFile = SavedAreaFile(
        url: DocumentsStore.shared.airspace.appendingPathComponent("saved/areas.json"))

    /// The user switched the layer on or loaded zones before.
    var isInUse: Bool { showOnMap || lastSearch != nil || !zones.isEmpty || !savedAreas.isEmpty || savedZonesLost || isRestoring }

    /// Areas must not be saved, updated or deleted now: another save is running, or the list is not read yet.
    var isAreaListLocked: Bool { isSavingArea || isRestoring }

    var hasLiveResult: Bool { lastSearch != nil || !liveZones.isEmpty }

    private let cacheURL = DocumentsStore.shared.airspace.appendingPathComponent("cached_airspace.json")

    private init() {
        let d = UserDefaults.standard
        provider = AirspaceProvider(rawValue: d.string(forKey: Key.provider) ?? "") ?? .faaOpenData
        showOnMap = d.bool(forKey: Key.showOnMap)
        let storedRadius = d.object(forKey: Key.radiusKm) as? Double ?? 15.0
        radiusKm = (storedRadius.isFinite && storedRadius >= 1 && storedRadius <= 100) ? storedRadius : 15.0
        openAIPKey = SecretStore.loadKey(Key.openAIPKey)
        openAIPTermsAccepted = d.bool(forKey: Key.openAIPTerms)
        customURLTemplate = d.string(forKey: Key.customURL) ?? ""
        customApiKey = SecretStore.loadKey(Key.customKey)
        customAttribution = d.string(forKey: Key.customAttrib) ?? ""
        selectedLocalFileName = d.string(forKey: Key.localFile) ?? ""
        if LaunchHook.bool("MPResetAirspace") { // UI tests start without earlier zones
            try? FileManager.default.removeItem(at: cacheURL)
            try? FileManager.default.removeItem(at: savedFile.url)
            d.removeObject(forKey: Key.savedLost)
        }
        savedZonesLost = d.bool(forKey: Key.savedLost)
        restore()
    }

    /// Reads the zones of the last session. Everything else that changes zones waits for it.
    private func restore() {
        let file = savedFile
        let cache = cacheURL
        guard [file.url, cache].contains(where: { FileManager.default.fileExists(atPath: $0.path) }) else { return }
        let slow = LaunchHook.bool("MPSlowAirspace") // UI tests of the time until the zones are read
        isRestoring = true
        isLoading = true
        restoring = Task {
            if slow { try? await Task.sleep(nanoseconds: 45_000_000_000) }
            let read = await Task.detached(priority: .userInitiated) {
                () -> (areas: [SavedAirspaceArea], lost: Bool, cached: CachedAirspace?) in
                let saved = file.load()
                if saved.lost {
                    UserDefaults.standard.set(true, forKey: Key.savedLost)
                    try? file.write(saved.areas) // copies the original aside first, or leaves it alone
                }
                let cached = (try? Data(contentsOf: cache)).flatMap { try? JSONDecoder().decode(CachedAirspace.self, from: $0) }
                return (saved.areas, saved.lost, cached)
            }.value
            await commit(live: read.cached?.zones, areas: read.areas) {
                if read.lost { savedZonesLost = true }
                if let cached = read.cached { apply(cached) }
                isRestoring = false
            }
            isUsingCache = !zones.isEmpty
            isLoading = false
        }
    }

    var providerProblem: String? { problem(currentConfig) }

    private var currentConfig: SourceConfig {
        SourceConfig(provider: provider, template: customURLTemplate, apiKey: customApiKey,
                     attribution: customAttribution, file: selectedLocalFileName)
    }

    private func problem(_ config: SourceConfig) -> String? {
        switch config.provider {
        case .faaOpenData:
            return nil
        case .openAIP:
            if openAIPKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "Enter your OpenAIP API key."
            }
            if !openAIPTermsAccepted {
                return "Accept OpenAIP terms to query OpenAIP airspace."
            }
            return nil
        case .customGeoJSON:
            let trimmed = config.template.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                return "Enter a custom GeoJSON or OpenAir URL."
            }
            let lower = trimmed.lowercased()
            guard lower.hasPrefix("https://") || lower.hasPrefix("http://"),
                  let testURL = buildCustomURL(
                    config,
                    center: GeoPoint(latitude: 0, longitude: 0),
                    radiusKm: 15,
                    minLat: -0.1, minLon: -0.1, maxLat: 0.1, maxLon: 0.1
                  ),
                  let host = testURL.host, !host.isEmpty else {
                return "Custom URL must start with https:// or http://."
            }
            return nil
        case .localFile:
            let files = DocumentsStore.shared.airspaceFiles()
            if files.isEmpty {
                return "Import a GeoJSON or OpenAir (.txt) file first."
            }
            return nil
        }
    }

    /// Names every source whose zones are loaded; with none, the selected source.
    var attributionText: String {
        var labels: [String] = []
        var used: [(key: String, zoneSource: String?)] = []
        if !liveZones.isEmpty {
            used.append((key: lastSearch?.sourceKey ?? sourceKey, zoneSource: liveZones.first?.source))
        }
        for area in savedAreas where !area.zones.isEmpty {
            used.append((key: area.record.sourceKey, zoneSource: area.zones.first?.source))
        }
        if used.isEmpty { used.append((key: sourceKey, zoneSource: nil)) }
        for item in used {
            let label = attributionLabel(key: item.key, zoneSource: item.zoneSource)
            if !labels.contains(label) { labels.append(label) }
        }
        return "Airspace: " + labels.joined(separator: " · ")
    }

    private func attributionLabel(key: String, zoneSource: String?) -> String {
        let name = key.components(separatedBy: "|").first ?? ""
        switch AirspaceProvider(rawValue: name) ?? provider {
        case .faaOpenData:
            return "FAA Open Data (Public Domain)"
        case .openAIP:
            return "OpenAIP (CC BY-NC · Own Key)"
        case .customGeoJSON:
            let text = (zoneSource ?? customAttribution).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty || text == "Custom Source" ? "Custom source" : text
        case .localFile:
            let text = (zoneSource ?? selectedLocalFileName).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? "Local file" : text
        }
    }

    private var sourceKey: String { currentConfig.key }

    /// What the loaded zones can say about `point`. Views must not call an empty result "clear" unless `.complete`.
    func coverage(at point: GeoPoint?, now: Date = Date()) -> AirspaceCoverage {
        AirspaceCoverage.resolve(
            live: lastSearch,
            saved: savedAreas.map { $0.record },
            sourceKey: sourceKey,
            usOnlyKey: AirspaceProvider.faaOpenData.rawValue,
            point: point,
            isLoading: isLoading,
            failure: lastFailure,
            savedLost: savedZonesLost,
            now: now
        )
    }

    func search(center: GeoPoint, radiusKm: Double? = nil, label: String? = nil) async {
        guard center.latitude.isFinite, center.longitude.isFinite,
              abs(center.latitude) <= 90, abs(center.longitude) <= 180 else {
            errorMessage = "Invalid search coordinates."
            return
        }

        let requested = radiusKm ?? self.radiusKm
        let effectiveRadiusKm = min(max(requested.isFinite ? requested : 15.0, 1.0), 100.0)

        if let problem = providerProblem {
            errorMessage = problem
            isUsingCache = !zones.isEmpty
            return
        }

        if provider != .localFile, !(await LookupConsent.shared.ask()) {
            errorMessage = LookupConsent.refused
            lastFailure = LookupConsent.refused
            return
        }
        await restoring?.value
        let mine = beginRequest()
        defer { endRequest(mine) }
        errorMessage = nil
        lastFailure = nil
        let key = sourceKey
        let source = provider
        let config = currentConfig

        do {
            let outcome = try await fetch(config, center: center, radiusKm: effectiveRadiusKm)

            guard mine == request else { return }
            // A partial refresh must not erase restricted areas an earlier search of this source had loaded.
            let keep = outcome.incompleteReason != nil && (source == .faaOpenData || source == .openAIP)
                && lastSearch?.sourceKey == key ? liveZones : []
            let sorted = try await ZoneFiles.background { AirspaceParser.deduplicateAndSort(outcome.zones + keep) }
            let now = Date()
            let hasArea = source != .localFile
            let done = await commit(live: sorted, ifCurrent: mine) {
                lastUpdated = now
                lastCenter = center
                lastSearch = AirspaceSearchRecord(
                    sourceKey: key,
                    latitude: hasArea ? center.latitude : nil,
                    longitude: hasArea ? center.longitude : nil,
                    radiusKm: hasArea ? effectiveRadiusKm : nil,
                    fetchedAt: now,
                    incompleteReason: outcome.incompleteReason
                )
                if let label, !label.isEmpty {
                    lastLabel = label
                }
                isUsingCache = false
                errorMessage = nil
            }
            if done { saveCache() }
        } catch {
            guard mine == request else { return }
            errorMessage = error.localizedDescription
            lastFailure = error.localizedDescription
            isUsingCache = !zones.isEmpty
        }
    }

    private func beginRequest() -> Int {
        request += 1
        isLoading = true
        return request
    }

    private func endRequest(_ mine: Int) {
        if mine == request { isLoading = false }
    }

    private func fetch(_ config: SourceConfig, center: GeoPoint, radiusKm: Double) async throws -> FetchOutcome {
        let bbox = AirspaceParser.boundingBox(
            centerLat: center.latitude,
            centerLon: center.longitude,
            radiusKm: radiusKm
        )
        switch config.provider {
        case .faaOpenData:
            return try await fetchFAA(minLat: bbox.minLat, minLon: bbox.minLon, maxLat: bbox.maxLat, maxLon: bbox.maxLon)
        case .openAIP:
            return try await fetchOpenAIP(center: center, radiusKm: radiusKm)
        case .customGeoJSON:
            let fetched = try await fetchCustom(
                config,
                center: center,
                radiusKm: radiusKm,
                minLat: bbox.minLat, minLon: bbox.minLon, maxLat: bbox.maxLat, maxLon: bbox.maxLon
            )
            return FetchOutcome(zones: fetched, incompleteReason: "the coverage of a custom source cannot be verified")
        case .localFile:
            let loaded = try await loadLocalFile(named: config.file)
            return FetchOutcome(zones: loaded.zones, incompleteReason: loaded.reason)
        }
    }

    // MARK: - Saved areas

    /// Fetches the zones around `center` from the selected source and saves them as the area `name`.
    func saveArea(name: String, center: GeoPoint, radiusKm: Double) async {
        var config = currentConfig
        // Store the file actually read, so a later update reads the same one.
        if config.provider == .localFile {
            let files = DocumentsStore.shared.airspaceFiles().map { $0.lastPathComponent }
            if !files.contains(config.file) { config.file = files.first ?? "" }
        }
        await save(name: name, center: center, radiusKm: radiusKm, config: config)
    }

    /// Refreshes a saved area from the source it was saved from, whatever is selected now.
    func updateArea(_ area: SavedAirspaceArea) async {
        let notUpdated = "No-fly zones of \(area.name) not updated: "
        let parts = area.record.sourceKey.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            .map(String.init)
        guard let source = AirspaceProvider(rawValue: parts.first ?? "") else {
            areaMessage = notUpdated + "its source is not known. Save the area again."
            return
        }
        var config = SourceConfig(provider: source)
        let detail = parts.count > 1 ? parts[1] : ""
        if source == .customGeoJSON {
            config.template = detail
            // The API key belongs to the URL it was entered with; never send it elsewhere.
            if detail == customURLTemplate {
                config.apiKey = customApiKey
                config.attribution = customAttribution
            } else if detail.contains("{key}") {
                areaMessage = notUpdated + "its custom URL needs an API key. Set that URL up in Setup > Conditions & NFZ."
                return
            } else {
                config.attribution = area.zones.first?.source ?? ""
            }
        }
        if source == .localFile {
            config.file = detail
            if !DocumentsStore.shared.airspaceFiles().contains(where: { $0.lastPathComponent == detail }) {
                areaMessage = notUpdated + "its file \(detail) is no longer there. Import it again."
                return
            }
        }
        await save(name: area.name, center: GeoPoint(latitude: area.latitude, longitude: area.longitude),
                   radiusKm: area.radiusKm, config: config)
    }

    /// A failure keeps what was saved before. All changes of `savedAreas` hold `isSavingArea`, so they cannot race.
    private func save(name: String, center: GeoPoint, radiusKm: Double, config: SourceConfig) async {
        let notSaved = "No-fly zones not saved for \(name): "
        if config.provider != .localFile, !(await LookupConsent.shared.ask()) {
            areaMessage = notSaved + LookupConsent.refused
            return
        }
        await restoring?.value // writing the list before it is read would lose the areas on disk
        guard !isSavingArea else {
            areaMessage = notSaved + "another area is still being saved. Try again."
            return
        }
        guard center.latitude.isFinite, center.longitude.isFinite,
              abs(center.latitude) <= 90, abs(center.longitude) <= 180 else {
            areaMessage = notSaved + "invalid coordinates."
            return
        }
        if let problem = problem(config) {
            areaMessage = notSaved + problem
            return
        }
        let list = savedAreas
        let old = list.first { $0.name == name }
        if old == nil && list.count >= SavedAirspaceArea.maxAreas {
            areaMessage = notSaved + "\(SavedAirspaceArea.maxAreas) areas are already saved. Delete one first."
            return
        }
        let radius = min(max(radiusKm.isFinite ? radiusKm : 10.0, 1.0), 100.0)
        let source = config.provider
        let fewer = config.radiusFilters ? "Lower the radius." : "Use a source with fewer zones."
        isSavingArea = true
        defer { isSavingArea = false }
        areaMessage = nil
        do {
            let outcome = try await fetch(config, center: center, radiusKm: radius)
            if source == .faaOpenData && outcome.zones.isEmpty && !AirspaceCoverage.faaCovers(center) {
                areaMessage = notSaved + "FAA data covers the US only; this area is not covered."
                return
            }
            let hasArea = source != .localFile
            let record = AirspaceSearchRecord(
                sourceKey: config.key,
                latitude: hasArea ? center.latitude : nil,
                longitude: hasArea ? center.longitude : nil,
                radiusKm: hasArea ? radius : nil,
                fetchedAt: Date(),
                incompleteReason: outcome.incompleteReason
            )
            let new = SavedAirspaceArea(name: name, latitude: center.latitude, longitude: center.longitude,
                                        radiusKm: radius, record: record, zones: outcome.zones)
            let keepOld = source == .faaOpenData || source == .openAIP
            let prepared = await Task.detached(priority: .userInitiated) {
                SavedAirspaceArea.refreshed(old: old, new: new.deduplicated(), keepOldZones: keepOld)
            }.value
            guard let area = prepared else {
                areaMessage = notSaved + "\(outcome.incompleteReason ?? "no zones received"). The old zones are kept."
                return
            }
            let updated: [SavedAirspaceArea]
            switch SavedAirspaceArea.adding(area, to: list) {
            case .success(let result):
                updated = result
            case .failure(.tooManyAreas):
                areaMessage = notSaved + "\(SavedAirspaceArea.maxAreas) areas are already saved. Delete one first."
                return
            case .failure(.tooManyZones(let count)):
                areaMessage = notSaved + "too many zones (\(count), max \(SavedAirspaceArea.maxZones)). \(fewer)"
                return
            case .failure(.tooManyZonesInTotal(let count)):
                areaMessage = notSaved + "all areas together would hold \(count) zones (max "
                    + "\(SavedAirspaceArea.maxTotalZones)). Delete an area first."
                return
            }
            try await writeSavedAreas(updated)
            await commit(areas: updated)
            showOnMap = true
            var message = "Saved \(area.zones.count) no-fly zone(s) for \(name), \(Int(radius)) km."
            if let why = area.record.incompleteReason {
                message += " The data is incomplete: \(why)."
            }
            areaMessage = message
        } catch {
            let why = error.localizedDescription
            areaMessage = notSaved + why + (why.hasSuffix(".") ? "" : ".") + (old != nil ? " The old zones are kept." : "")
        }
    }

    func removeArea(named name: String) async {
        await restoring?.value
        guard savedAreas.contains(where: { $0.name == name }) else { return }
        guard !isSavingArea else {
            areaMessage = "\(name) not deleted: an area is still being saved. Try again."
            return
        }
        isSavingArea = true
        defer { isSavingArea = false }
        let list = SavedAirspaceArea.removing(name, from: savedAreas)
        do {
            try await writeSavedAreas(list)
            await commit(areas: list)
            areaMessage = nil
        } catch {
            areaMessage = "Could not delete the no-fly zones of \(name): \(error.localizedDescription)"
        }
    }

    func dismissSavedWarning() {
        UserDefaults.standard.removeObject(forKey: Key.savedLost)
        savedZonesLost = false
    }

    private func writeSavedAreas(_ list: [SavedAirspaceArea]) async throws {
        let file = savedFile
        try await Task.detached(priority: .userInitiated) { try file.write(list) }.value
    }

    /// Merges and sorts in the background, then changes the zones and what is known about them in one step: the old
    /// zones must never stand next to a new "checked here". Without arguments it follows `liveZones` and `savedAreas`.
    @discardableResult
    private func commit(live: [AirspaceZone]? = nil, areas: [SavedAirspaceArea]? = nil, ifCurrent mine: Int? = nil,
                        _ change: () -> Void = {}) async -> Bool {
        while true {
            let seen = revision
            let newLive = live ?? liveZones
            let newAreas = areas ?? savedAreas
            let merged = await Task.detached(priority: .userInitiated) {
                () -> (zones: [AirspaceZone], index: AirspaceIndex) in
                let all = SavedAirspaceArea.merge(live: newLive, areas: newAreas)
                return (all, AirspaceIndex(zones: all))
            }.value
            if let mine, mine != request { return false }
            guard seen == revision else { continue }
            if live != nil { liveZones = newLive }
            if areas != nil { savedAreas = newAreas }
            change()
            index = merged.index
            zones = merged.zones
            version += 1
            return true
        }
    }

    func importFile(from url: URL) async throws {
        guard !isImporting else { throw ZoneFiles.failure(409, "another file is still being read. Try again in a moment.") }
        isImporting = true
        defer { isImporting = false }
        await restoring?.value
        let fileName = url.lastPathComponent
        let copy = DocumentsStore.shared.airspace.appendingPathComponent(fileName)
        let seen = request
        let read = try await ZoneFiles.background { try ZoneFiles.importFile(url, copy: copy) }
        let overtaken = "a search or Clear came in between. The file is in the list."
        // Anything asked for while the file was read is newer and wins.
        guard seen == request else { throw ZoneFiles.failure(409, overtaken) }
        let mine = beginRequest() // only now: a file that cannot be read must not drop a running search
        defer { endRequest(mine) }
        let done = await commit(live: read.zones, ifCurrent: mine) {
            selectedLocalFileName = fileName
            provider = .localFile
            lastUpdated = Date()
            lastSearch = AirspaceSearchRecord(sourceKey: sourceKey, latitude: nil, longitude: nil, radiusKm: nil,
                                              fetchedAt: Date(), incompleteReason: read.reason)
            lastFailure = nil
            lastLabel = fileName
            isUsingCache = false
            errorMessage = nil
        }
        guard done else { throw ZoneFiles.failure(409, overtaken) }
        saveCache()
    }

    func zonesContaining(_ point: GeoPoint) -> [AirspaceZone] {
        guard point.latitude.isFinite, point.longitude.isFinite else { return [] }
        return zones.filter { AirspaceParser.contains(lat: point.latitude, lon: point.longitude, in: $0) }
    }

    /// Forgets the live search only; zones saved with offline areas are deleted with their area.
    func clearZones() {
        guard !isRestoring else {
            Task {
                await restoring?.value
                clearZones()
            }
            return
        }
        request += 1 // a search still running is dropped
        isLoading = false
        liveZones = []
        isUsingCache = false
        lastUpdated = nil
        lastCenter = nil
        lastLabel = ""
        errorMessage = nil
        lastSearch = nil
        lastFailure = nil
        Task { await commit() }
        let cache = cacheURL
        ZoneFiles.cacheQueue.async { try? FileManager.default.removeItem(at: cache) }
    }

    // MARK: - Provider Fetchers

    private func fetchFAA(minLat: Double, minLon: Double, maxLat: Double, maxLon: Double) async throws -> FetchOutcome {
        guard let classURL = faaURL(base: Self.faaClassEndpoint, minLat: minLat, minLon: minLon, maxLat: maxLat, maxLon: maxLon),
              let suaURL = faaURL(base: Self.faaSUAEndpoint, minLat: minLat, minLon: minLon, maxLat: maxLat, maxLon: maxLon) else {
            throw URLError(.badURL)
        }

        async let classResult = fetchFAALayer(classURL, source: "FAA Class Airspace")
        async let suaResult = fetchFAALayer(suaURL, source: "FAA Special Use Airspace")
        let layers = await [("Class airspace", classResult), ("Special-use (restricted/prohibited) airspace", suaResult)]

        if layers.allSatisfy({ $0.1.pages == 0 }), let error = layers[0].1.error ?? layers[1].1.error {
            throw error
        }
        let reason = AirspaceCoverage.incompleteReason(
            failed: layers.filter { $0.1.error != nil }.map { $0.0 },
            truncated: layers.filter { $0.1.truncated }.map { $0.0 },
            unreadable: layers.filter { $0.1.unreadable }.map { $0.0 }
        )
        return FetchOutcome(zones: layers[0].1.zones + layers[1].1.zones, incompleteReason: reason)
    }

    private func fetchFAALayer(_ url: URL, source: String) async -> LayerResult {
        var result = LayerResult()
        var offset = 0
        while result.pages < Self.maxPages {
            guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { break }
            comps.queryItems = (comps.queryItems ?? []) + [URLQueryItem(name: "resultOffset", value: "\(offset)")]
            guard let pageURL = comps.url else { break }
            do {
                let data = try await fetchData(URLRequest(url: pageURL, timeoutInterval: 15))
                let page = try await ZoneFiles.background {
                    () -> (zones: [AirspaceZone], unreadable: Int, count: Int, more: Bool) in
                    let (parsed, unreadable) = try AirspaceParser.parseGeoJSONReport(data: data, source: source)
                    let info = AirspaceParser.geoJSONPageInfo(data: data)
                    return (parsed, unreadable, info.featureCount, info.exceededTransferLimit)
                }
                result.pages += 1
                result.zones += page.zones
                if page.unreadable > 0 || page.zones.count < page.count { result.unreadable = true }
                offset += page.count
                if !page.more && page.count < Self.faaPageSize { return result }
                if page.count == 0 { break }
            } catch {
                result.error = error
                return result
            }
        }
        result.truncated = true
        return result
    }

    private func faaURL(base: String, minLat: Double, minLon: Double, maxLat: Double, maxLon: Double) -> URL? {
        var comps = URLComponents(string: base)
        let envelope = String(format: "%.6f,%.6f,%.6f,%.6f", minLon, minLat, maxLon, maxLat)
        comps?.queryItems = [
            URLQueryItem(name: "where", value: "1=1"),
            URLQueryItem(name: "geometry", value: envelope),
            URLQueryItem(name: "geometryType", value: "esriGeometryEnvelope"),
            URLQueryItem(name: "inSR", value: "4326"),
            URLQueryItem(name: "spatialRel", value: "esriSpatialRelIntersects"),
            URLQueryItem(name: "outFields", value: "*"),
            URLQueryItem(name: "outSR", value: "4326"),
            URLQueryItem(name: "resultRecordCount", value: "\(Self.faaPageSize)"),
            URLQueryItem(name: "f", value: "geojson")
        ]
        return comps?.url
    }

    private func fetchOpenAIP(center: GeoPoint, radiusKm: Double) async throws -> FetchOutcome {
        let key = openAIPKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, openAIPTermsAccepted else {
            throw NSError(
                domain: "AirspaceService",
                code: 401,
                userInfo: [NSLocalizedDescriptionKey: "OpenAIP API key and terms acceptance are required."]
            )
        }
        // openAIP refuses searches by position (403), so whole countries are loaded and cut to the area here.
        let places = try await countries(center: center, radiusKm: radiusKm)
        var zones: [AirspaceZone] = []
        var loaded = false
        var firstError: Error?
        var failed: [String] = []
        var truncated: [String] = []
        var unreadable = false
        for country in places.codes {
            let result = await fetchOpenAIPCountry(country, key: key, center: center, radiusKm: radiusKm)
            zones += result.zones
            if result.pages > 0 { loaded = true }
            if result.unreadable { unreadable = true }
            if result.truncated { truncated.append("OpenAIP for \(country)") }
            if let error = result.error {
                firstError = firstError ?? error
                failed.append("OpenAIP for \(country)")
            }
        }
        if !loaded, let firstError { throw firstError }
        var reason = AirspaceCoverage.incompleteReason(
            failed: failed, truncated: truncated, unreadable: unreadable ? ["OpenAIP"] : [])
        if places.missing {
            reason = [reason, "a neighbouring country may be missing"].compactMap { $0 }.joined(separator: "; ")
        }
        return FetchOutcome(zones: zones, incompleteReason: reason)
    }

    /// The countries of the points of `AirspaceParser.samplePoints`. `missing`: a point got no answer.
    private func countries(center: GeoPoint, radiusKm: Double) async throws -> (codes: [String], missing: Bool) {
        let points = AirspaceParser.samplePoints(center: center, radiusKm: radiusKm)
        let geocoder = CLGeocoder()
        var codes: [String] = []
        var missing = false
        for point in points { // one at a time: the service refuses parallel requests
            do {
                let places = try await geocoder.reverseGeocodeLocation(
                    CLLocation(latitude: point.latitude, longitude: point.longitude))
                if let code = places.first?.isoCountryCode, !codes.contains(code) { codes.append(code) }
            } catch let error as CLError where error.code == .geocodeFoundNoResult {
                continue // an answer: no country there
            } catch {
                missing = true
            }
        }
        if codes.isEmpty {
            throw ZoneFiles.failure(404, missing
                ? "the country of this place could not be found (Apple's place service did not answer)"
                : "OpenAIP can only be searched by country, and no country was found at this place.")
        }
        return (codes, missing)
    }

    /// All pages of one country, cut to the search area.
    private func fetchOpenAIPCountry(_ country: String, key: String,
                                     center: GeoPoint, radiusKm: Double) async -> LayerResult {
        var result = LayerResult()
        var hasMore = true
        while hasMore && result.pages < Self.maxPages {
            let page = result.pages + 1
            var comps = URLComponents(string: Self.openAIPEndpoint)
            comps?.queryItems = [
                URLQueryItem(name: "country", value: country),
                URLQueryItem(name: "fields", value: Self.openAIPFields),
                URLQueryItem(name: "limit", value: "\(Self.openAIPPageSize)"),
                URLQueryItem(name: "page", value: "\(page)")
            ]
            do {
                guard let url = comps?.url else { throw URLError(.badURL) }
                var req = URLRequest(url: url, timeoutInterval: 30)
                req.setValue(key, forHTTPHeaderField: "x-openaip-api-key")
                let data = try await fetchData(req)
                let limit = Self.openAIPPageSize
                let (lat, lon) = (center.latitude, center.longitude)
                let read = try await ZoneFiles.background {
                    () -> (zones: [AirspaceZone], dropped: Bool, count: Int, more: Bool) in
                    let (parsed, unreadable) = try AirspaceParser.parseOpenAIPReport(data: data, source: "OpenAIP")
                    let info = AirspaceParser.openAIPPageInfo(data: data, page: page, limit: limit)
                    let near = AirspaceParser.zones(parsed, near: GeoPoint(latitude: lat, longitude: lon), radiusKm: radiusKm)
                    return (near, unreadable > 0 || parsed.count < info.itemCount, info.itemCount, info.hasMore)
                }
                result.pages = page
                result.zones += read.zones
                if read.dropped { result.unreadable = true }
                hasMore = read.more && read.count > 0
            } catch {
                result.error = Self.openAIPError(error)
                return result
            }
        }
        result.truncated = hasMore
        return result
    }

    private static func openAIPError(_ error: Error) -> Error {
        let failure = error as NSError
        guard failure.domain == "AirspaceService" else { return error }
        switch failure.code {
        case 401, 403:
            return ZoneFiles.failure(failure.code,
                                     "OpenAIP refused the request (HTTP \(failure.code)). Check the API key.")
        case 404:
            return ZoneFiles.failure(404,
                                     "OpenAIP does not know this API key. Copy it again from openaip.net > API Clients.")
        case 429:
            return ZoneFiles.failure(429, "OpenAIP allows no more requests right now. Try again later.")
        default:
            return error
        }
    }

    private func fetchCustom(
        _ config: SourceConfig,
        center: GeoPoint,
        radiusKm: Double,
        minLat: Double, minLon: Double, maxLat: Double, maxLon: Double
    ) async throws -> [AirspaceZone] {
        guard let url = buildCustomURL(
            config, center: center, radiusKm: radiusKm,
            minLat: minLat, minLon: minLon, maxLat: maxLat, maxLon: maxLon
        ) else {
            throw URLError(.badURL)
        }
        let data = try await fetchData(URLRequest(url: url, timeoutInterval: 15))
        let trimmedAttrib = config.attribution.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = trimmedAttrib.isEmpty ? "Custom Source" : trimmedAttrib
        return try await ZoneFiles.background { ZoneFiles.read(data, source: source).zones }
    }

    private func loadLocalFile(named name: String) async throws -> ZoneFiles.LocalZones {
        let files = DocumentsStore.shared.airspaceFiles()
        let chosen: URL?
        if !name.isEmpty,
           let match = files.first(where: { $0.lastPathComponent == name }) {
            chosen = match
        } else {
            chosen = files.first
        }
        guard let fileURL = chosen else {
            throw NSError(
                domain: "AirspaceService",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "No local airspace file found."]
            )
        }
        return try await ZoneFiles.background {
            ZoneFiles.read(try Data(contentsOf: fileURL), source: fileURL.lastPathComponent)
        }
    }

    private func buildCustomURL(
        _ config: SourceConfig,
        center: GeoPoint,
        radiusKm: Double,
        minLat: Double, minLon: Double, maxLat: Double, maxLon: Double
    ) -> URL? {
        let template = config.template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !template.isEmpty else { return nil }
        let keyStr = config.apiKey
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let filled = template
            .replacingOccurrences(of: "{minLon}", with: String(format: "%.6f", minLon))
            .replacingOccurrences(of: "{minLat}", with: String(format: "%.6f", minLat))
            .replacingOccurrences(of: "{maxLon}", with: String(format: "%.6f", maxLon))
            .replacingOccurrences(of: "{maxLat}", with: String(format: "%.6f", maxLat))
            .replacingOccurrences(of: "{lat}", with: String(format: "%.6f", center.latitude))
            .replacingOccurrences(of: "{lon}", with: String(format: "%.6f", center.longitude))
            .replacingOccurrences(of: "{radiusKm}", with: String(format: "%.1f", radiusKm))
            .replacingOccurrences(of: "{key}", with: keyStr)
        return URL(string: filled)
    }

    private func fetchResult(_ request: URLRequest) async -> Result<Data, Error> {
        do {
            return .success(try await fetchData(request))
        } catch {
            return .failure(error)
        }
    }

    private func fetchData(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard data.count <= ZoneFiles.maxBytes else { throw ZoneFiles.tooLarge() }
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200...299).contains(http.statusCode) else {
            throw NSError(
                domain: "AirspaceService",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"]
            )
        }
        return data
    }

    private func apply(_ cached: CachedAirspace) {
        lastUpdated = cached.lastUpdated
        if let lat = cached.lastLatitude, let lon = cached.lastLongitude,
           lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 {
            lastCenter = GeoPoint(latitude: lat, longitude: lon)
        }
        lastLabel = cached.lastLabel
        lastSearch = cached.search
    }

    private func saveCache() {
        let cached = CachedAirspace(
            zones: liveZones,
            lastUpdated: lastUpdated,
            lastLatitude: lastCenter?.latitude,
            lastLongitude: lastCenter?.longitude,
            lastLabel: lastLabel,
            search: lastSearch
        )
        let file = cacheURL
        ZoneFiles.cacheQueue.async { // in order, so that a later clear is not undone
            if let data = try? JSONEncoder().encode(cached) {
                try? data.write(to: file, options: .atomic)
            }
        }
    }
}
