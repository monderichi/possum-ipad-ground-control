// User data lives in Documents/ so it survives Sideloadly's 7-day re-signs and reinstalls, and
// shows up in the Files app ("On My iPad › Possum Pilot") and Finder/iTunes file sharing
// (UIFileSharingEnabled + LSSupportsOpeningDocumentsInPlace in Info.plist).

import Foundation

final class DocumentsStore {
    static let shared = DocumentsStore()

    let root: URL
    let tlogs: URL
    let params: URL
    let missions: URL
    let tiles: URL
    let airspace: URL
    let cache: URL

    private static let airspaceExtensions: Set<String> = ["geojson", "json", "txt"]

    private init() {
        let fm = FileManager.default
        root = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        tlogs = root.appendingPathComponent("logs", isDirectory: true)
        params = root.appendingPathComponent("params", isDirectory: true)
        missions = root.appendingPathComponent("missions", isDirectory: true)
        tiles = root.appendingPathComponent("tiles", isDirectory: true)
        airspace = root.appendingPathComponent("airspace", isDirectory: true)
        cache = root.appendingPathComponent("cache", isDirectory: true)
        for dir in [tlogs, params, missions, tiles, airspace, cache] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    func tlogFiles() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: tlogs, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        return urls.filter { $0.pathExtension.lowercased() == "tlog" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// User-imported airspace files (.geojson, .json, .txt), excluding the service's internal cache file.
    func airspaceFiles() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: airspace, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return urls.filter {
            $0.lastPathComponent != "cached_airspace.json"
                && Self.airspaceExtensions.contains($0.pathExtension.lowercased())
        }
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}
