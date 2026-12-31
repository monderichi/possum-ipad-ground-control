// Offline map areas. At the field the
// iPad is on the ExpressLRS hotspot with no internet, so here you save a circle (default 10 km) around
// the map centre / vehicle / home, at home on Wi-Fi, and the map then runs from Documents/tiles.
// LIC-07 (2026-12-02): only the user's own custom tile server can be saved, and only after the user confirmed they
// have the right to cache its tiles (CustomTileServer.mayCache). Esri/OSM areas from earlier builds are dropped.

import Foundation
import MapKit
import MAVLinkKit
import UIKit

struct OfflineArea: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var latitude: Double
    var longitude: Double
    var radiusKm: Double
    var maxZoom: Int
    /// Extra zoom level(s) for the inner 2 km (sharp imagery around the take-off spot), nil = none.
    var detailZoom: Int?
    var tileCount: Int
    var date: Date
    var source: String
}

final class OfflineMapStore: ObservableObject {
    static let shared = OfflineMapStore()

    @Published private(set) var areas: [OfflineArea] = []
    @Published private(set) var progress: (done: Int, total: Int, failed: Int)?
    @Published var message: String?

    /// Average satellite imagery tile size, for estimates only.
    static let bytesPerTile = 18 * 1024
    /// Hard cap per download (keeps it polite to the provider and the iPad's storage sane).
    static let maxTiles = 40_000
    static let detailRadiusKm = 2.0

    private var cancelHandle: (() -> Void)?
    private var pendingArea: OfflineArea?
    private let key = "offline.areas"

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([OfflineArea].self, from: data) {
            // LIC-07: areas saved from the old built-in Esri/OSM layers (their tiles are deleted by TileCache).
            areas = list.filter { $0.source == TileSource.custom.rawValue }
            if areas.count != list.count { persist() }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(areas) { UserDefaults.standard.set(data, forKey: key) }
    }

    var isDownloading: Bool { progress != nil }

    // MARK: tile sets

    /// The area's circle and detail circle in TileMath units.
    private static func circle(_ center: CLLocationCoordinate2D, radiusKm: Double,
                               detail: Bool) -> (x: Double, y: Double, radius: Double, detailRadius: Double?) {
        let world = MKMapRect.world
        let c = MKMapPoint(center)
        let perKm = 1000 * MKMapPointsPerMeterAtLatitude(center.latitude) / world.size.width
        return ((c.x - world.minX) / world.size.width, (c.y - world.minY) / world.size.height,
                radiusKm * perKm, detail ? detailRadiusKm * perKm : nil)
    }

    static func plan(center: CLLocationCoordinate2D, radiusKm: Double, maxZoom: Int, detail: Bool) -> [TileCache.TileKey] {
        let c = circle(center, radiusKm: radiusKm, detail: detail)
        return TileMath.plan(x: c.x, y: c.y, radius: c.radius, detailRadius: c.detailRadius, maxZoom: maxZoom)
            .map { TileCache.TileKey(z: $0.z, x: $0.x, y: $0.y) }
    }

    static func tileCount(center: CLLocationCoordinate2D, radiusKm: Double, maxZoom: Int, detail: Bool) -> Int {
        let c = circle(center, radiusKm: radiusKm, detail: detail)
        return TileMath.count(x: c.x, y: c.y, radius: c.radius, detailRadius: c.detailRadius, maxZoom: maxZoom,
                              cap: maxTiles)
    }

    // MARK: downloads

    func downloadArea(name: String, center: CLLocationCoordinate2D, radiusKm: Double, maxZoom: Int, detail: Bool,
                      source: TileSource) {
        guard !isDownloading else { return }
        guard source.allowsAreaDownload else {
            message = "Saving areas needs your own tile server, and your confirmation that you may cache its tiles."
            return
        }
        let tiles = Self.plan(center: center, radiusKm: radiusKm, maxZoom: maxZoom, detail: detail)
        guard tiles.count <= Self.maxTiles else {
            message = "\(tiles.count) tiles is too many (max \(Self.maxTiles)). Lower the radius or the zoom."
            return
        }
        pendingArea = OfflineArea(name: name, latitude: center.latitude, longitude: center.longitude, radiusKm: radiusKm,
                                  maxZoom: maxZoom, detailZoom: detail ? maxZoom + 1 : nil, tileCount: tiles.count,
                                  date: Date(), source: source.rawValue)
        run(tiles, source: source)
    }

    func downloadTiles(_ tiles: [TileCache.TileKey], source: TileSource) {
        guard !isDownloading, source.allowsAreaDownload else { return }
        pendingArea = nil
        run(tiles, source: source)
    }

    private func run(_ tiles: [TileCache.TileKey], source: TileSource) {
        progress = (0, tiles.count, 0)
        message = nil
        UIApplication.shared.isIdleTimerDisabled = true // keep the screen on: iOS pauses downloads in the background
        cancelHandle = TileCache.shared.download(source, tiles: tiles, progress: { [weak self] done, total, failed in
            self?.progress = (done, total, failed)
        }, done: { [weak self] done, failed in
            guard let self else { return }
            UIApplication.shared.isIdleTimerDisabled = false
            self.progress = nil
            self.cancelHandle = nil
            if var area = self.pendingArea, failed < done {
                area.date = Date()
                self.areas.removeAll { $0.name == area.name }
                self.areas.insert(area, at: 0)
                self.persist()
            }
            self.pendingArea = nil
            self.message = failed > 0
                ? "Saved \(done - failed) of \(done) tiles. \(failed) failed: check the internet connection and tap Update to fill the gaps."
                : "Saved \(done) tiles. This area now works without internet."
        })
    }

    func cancel() {
        cancelHandle?()
        cancelHandle = nil
        UIApplication.shared.isIdleTimerDisabled = false
        progress = nil
        pendingArea = nil
        message = "Download stopped. Tiles saved so far are kept; Update resumes."
    }

    func update(_ area: OfflineArea) {
        downloadArea(name: area.name, center: CLLocationCoordinate2D(latitude: area.latitude, longitude: area.longitude),
                     radiusKm: area.radiusKm, maxZoom: area.maxZoom, detail: area.detailZoom != nil,
                     source: .custom)
    }

    /// Forgets the area in the list (tiles stay cached; other areas may share them).
    func remove(_ area: OfflineArea) {
        areas.removeAll { $0.id == area.id }
        persist()
    }

    func clearAll(_ source: TileSource) {
        TileCache.shared.clear(source)
        areas.removeAll { $0.source == source.rawValue }
        persist()
        message = "All offline tiles deleted"
    }
}
