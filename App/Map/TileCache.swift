// Map layers, the user's own tile server and the tiles kept on the iPad. Clean-room implementation from docs/cleanroom/Screen-TileCache.md; see docs/CLEANROOM_LOG.md.

import Foundation
import ImageIO
import MapKit
import UIKit

enum TileSource: String, CaseIterable, Identifiable {
    // Raw values are stored (map.source, offline.areas): do not change them.
    case appleHybrid = "Apple Satellite"
    case appleStandard = "Apple Map"
    case appleImagery = "Apple Satellite (no labels)"
    case custom = "Custom tile server"

    var id: String { rawValue }

    static var available: [TileSource] {
        let apple: [TileSource] = [.appleHybrid, .appleStandard, .appleImagery]
        return CustomTileServer.shared.snapshot.problem == nil ? apple + [.custom] : apple
    }

    /// The settings behind this layer while they are usable; nil for Apple layers.
    private var server: TileServerSettings? {
        guard self == .custom else { return nil }
        let settings = CustomTileServer.shared.snapshot
        return settings.problem == nil ? settings : nil
    }

    var template: String? { server?.template }
    /// LIC-07: only the user's own server, and only with their confirmation. MapKit gives no right to store Apple's tiles.
    var allowsCaching: Bool { server?.mayCache ?? false }
    var allowsAreaDownload: Bool { allowsCaching }
    var attribution: String? { server?.attribution }
}

/// One consistent copy of the server settings, safe to hand to any thread.
private struct TileServerSettings {
    var template = ""
    var attribution = ""
    var apiKey = ""
    var mayCache = false
    var maxZoom = 19

    var problem: String? {
        if template.isEmpty { return "Enter the tile address (URL template) of your provider." }
        guard let url = URL(string: sample), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              !(url.host ?? "").isEmpty else {
            return "This is not a valid address. It must start with https:// (http works only in your local network)."
        }
        if !["{z}", "{x}", "{y}"].allSatisfy({ template.contains($0) }) {
            return "The address must contain {z}, {x} and {y}."
        }
        if template.contains("{key}") && apiKey.isEmpty { return "The address contains {key}: enter your API key." }
        if attribution.isEmpty { return "Enter the credit line that your provider wants to see on the map." }
        return nil
    }

    /// The template with stand-in values, so that nothing derived from it can contain the key.
    private var sample: String { TileServerSettings.fill(template, z: 0, x: 0, y: 0, key: "key") }

    var host: String {
        guard let host = URL(string: sample)?.host, !host.isEmpty else { return "your tile server" }
        return host
    }

    private static func fill(_ template: String, z: Int, x: Int, y: Int, key: String) -> String {
        template.replacingOccurrences(of: "{z}", with: String(z))
            .replacingOccurrences(of: "{x}", with: String(x))
            .replacingOccurrences(of: "{y}", with: String(y))
            .replacingOccurrences(of: "{key}", with: key)
    }

    func url(z: Int, x: Int, y: Int) -> URL? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let key = apiKey.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return URL(string: TileServerSettings.fill(template, z: z, x: x, y: y, key: key))
    }

    /// One folder per template (with {key} unfilled). The name must never change, or saved areas are lost.
    var folder: URL {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in template.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return DocumentsStore.shared.tiles.appendingPathComponent("custom-" + String(hash, radix: 16), isDirectory: true)
    }

    func file(z: Int, x: Int, y: Int) -> URL {
        let found = URL(string: sample)?.pathExtension.lowercased() ?? ""
        let ext = ["png", "jpg", "jpeg", "webp"].contains(found) ? found : "tile"
        return folder.appendingPathComponent("\(z)/\(x)/\(y).\(ext)")
    }

    /// Whether tiles fetched with `self` may still be stored: the confirmation can be withdrawn at any moment.
    var mayStillStore: Bool {
        let now = CustomTileServer.shared.snapshot
        return now.mayCache && now.problem == nil && now.template == template
    }
}

final class CustomTileServer: ObservableObject {
    static let shared = CustomTileServer()

    private enum Key {
        static let template = "tiles.custom.template"
        static let attribution = "tiles.custom.attribution"
        static let apiKey = "tiles.custom.apiKey"
        static let mayCache = "tiles.custom.mayCache"
        static let maxZoom = "tiles.custom.maxZoom"
    }

    @Published var urlTemplate: String {
        didSet {
            // The confirmation was given for one provider. Withdrawn before the new address reaches the tile threads.
            if mayCache && CustomTileServer.authority(oldValue) != CustomTileServer.authority(urlTemplate) { mayCache = false }
            store(urlTemplate, Key.template)
        }
    }
    @Published var attribution: String {
        didSet { store(attribution, Key.attribution) }
    }
    @Published var apiKey: String {
        didSet {
            SecretStore.saveKey(apiKey, Key.apiKey) // the Keychain, like the other keys: website/privacy.html says so
            refresh()
        }
    }
    @Published var mayCache: Bool {
        didSet { store(mayCache, Key.mayCache) }
    }
    @Published var maxZoom: Int {
        didSet { store(maxZoom, Key.maxZoom) }
    }

    private let lock = NSLock()
    private var current = TileServerSettings()

    private init() {
        let d = UserDefaults.standard
        urlTemplate = d.string(forKey: Key.template) ?? ""
        attribution = d.string(forKey: Key.attribution) ?? ""
        apiKey = SecretStore.loadKey(Key.apiKey)
        mayCache = d.bool(forKey: Key.mayCache)
        let zoom = d.integer(forKey: Key.maxZoom)
        maxZoom = (1...22).contains(zoom) ? zoom : 19
        refresh()
    }

    var problem: String? { snapshot.problem }
    var host: String { snapshot.host }

    fileprivate var snapshot: TileServerSettings {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    private func store(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
        refresh()
    }

    private func refresh() {
        func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        let next = TileServerSettings(template: trimmed(urlTemplate), attribution: trimmed(attribution), apiKey: trimmed(apiKey),
                                      mayCache: mayCache, maxZoom: (1...22).contains(maxZoom) ? maxZoom : 19)
        lock.lock()
        current = next
        lock.unlock()
    }

    /// Host and port as typed; works on half-typed and unfilled templates too.
    private static func authority(_ template: String) -> String {
        let text = template.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let start = text.range(of: "://") else { return "" }
        return String(text[start.upperBound...].prefix { !"/?#".contains($0) })
    }
}

final class TileCache {
    static let shared = TileCache()

    struct TileKey: Hashable {
        let z: Int
        let x: Int
        let y: Int
    }

    /// Used with the right to cache: the app keeps its own copy, so the system keeps none.
    private let ownCopy: URLSession
    /// Used without it: the server's cache headers decide.
    private let protocolCache: URLSession

    private init() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        func configuration() -> URLSessionConfiguration {
            let c = URLSessionConfiguration.default
            c.httpMaximumConnectionsPerHost = 6
            c.timeoutIntervalForRequest = 15
            c.httpAdditionalHeaders = ["User-Agent": "PossumPilot/\(version) (iPadOS ground control station)"]
            return c
        }
        let own = configuration()
        own.urlCache = nil
        own.requestCachePolicy = .reloadIgnoringLocalCacheData
        ownCopy = URLSession(configuration: own)
        protocolCache = URLSession(configuration: configuration())

        // LIC-07/08: tiles of the removed built-in layers must not stay on the iPad.
        for old in ["esri_world_imagery", "osm"] {
            try? FileManager.default.removeItem(at: DocumentsStore.shared.tiles.appendingPathComponent(old, isDirectory: true))
        }
        excludeFromBackup()
    }

    /// Tiles can be downloaded again, so they do not belong in the iPad's backup.
    private func excludeFromBackup() {
        var url = DocumentsStore.shared.tiles
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// Fetches one tile. Only a readable image with status 200 counts: a hotspot's login page also answers 200.
    fileprivate func fetch(_ url: URL, keepingOwnCopy: Bool, priority: Float = URLSessionTask.defaultPriority,
                           completion: @escaping (Data?) -> Void) {
        let session = keepingOwnCopy ? ownCopy : protocolCache
        let task = session.dataTask(with: url) { data, response, _ in
            guard (response as? HTTPURLResponse)?.statusCode == 200, let data, TileCache.image(data) != nil else {
                completion(nil)
                return
            }
            completion(data)
        }
        task.priority = priority
        task.resume()
    }

    fileprivate static func image(_ data: Data) -> CGImage? {
        guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    @discardableResult
    fileprivate func write(_ data: Data, to file: URL) -> Bool {
        do {
            let folder = file.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                excludeFromBackup()
            }
            try data.write(to: file, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Area download. The returned closure cancels; after that neither callback is called.
    @discardableResult
    func download(_ source: TileSource, tiles: [TileKey], progress: @escaping (Int, Int, Int) -> Void,
                  done: @escaping (Int, Int) -> Void) -> () -> Void {
        guard source.allowsAreaDownload else {
            DispatchQueue.main.async { done(0, 0) }
            return {}
        }
        let job = TileDownload(cache: self, settings: CustomTileServer.shared.snapshot, tiles: tiles,
                               progress: progress, done: done)
        job.start()
        return { job.cancel() }
    }

    func size(_ source: TileSource) -> Int64 {
        let settings = CustomTileServer.shared.snapshot
        guard source == .custom, !settings.template.isEmpty,
              let files = FileManager.default.enumerator(at: settings.folder,
                                                         includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        else { return 0 }
        var total: Int64 = 0
        for case let url as URL in files {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += Int64(values?.fileSize ?? 0) }
        }
        return total
    }

    func clear(_ source: TileSource) {
        let settings = CustomTileServer.shared.snapshot
        guard source == .custom, !settings.template.isEmpty else { return }
        try? FileManager.default.removeItem(at: settings.folder)
    }
}

/// At most six requests at a time over a list that can hold 40 000 tiles. All state lives on `queue`.
private final class TileDownload {
    private let cache: TileCache
    private let settings: TileServerSettings
    private let tiles: [TileCache.TileKey]
    private let progress: (Int, Int, Int) -> Void
    private let done: (Int, Int) -> Void
    private let queue = DispatchQueue(label: "tiles.download", qos: .utility)

    private var next = 0
    private var running = 0
    private var finished = 0
    private var failed = 0
    private var reportedEnd = false

    private let lock = NSLock()
    private var cancelledFlag = false
    private var cancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelledFlag
    }

    init(cache: TileCache, settings: TileServerSettings, tiles: [TileCache.TileKey],
         progress: @escaping (Int, Int, Int) -> Void, done: @escaping (Int, Int) -> Void) {
        self.cache = cache
        self.settings = settings
        self.tiles = tiles
        self.progress = progress
        self.done = done
    }

    func start() { queue.async { self.pump() } }

    func cancel() {
        lock.lock()
        cancelledFlag = true
        lock.unlock()
    }

    private func pump() {
        while running < 6 && next < tiles.count && !cancelled {
            let tile = tiles[next]
            next += 1
            let file = settings.file(z: tile.z, x: tile.x, y: tile.y)
            guard settings.mayStillStore, let url = settings.url(z: tile.z, x: tile.x, y: tile.y) else {
                count(ok: false, report: finished % 25 == 0)
                continue
            }
            if FileManager.default.fileExists(atPath: file.path) {
                count(ok: true, report: finished % 25 == 0)
                continue
            }
            running += 1
            cache.fetch(url, keepingOwnCopy: true, priority: URLSessionTask.lowPriority) { data in
                self.queue.async {
                    // A tile that is not on the iPad must not count as saved (storage full, right withdrawn).
                    var ok = false
                    if let data, self.settings.mayStillStore { ok = self.cache.write(data, to: file) }
                    self.running -= 1
                    self.count(ok: ok, report: true)
                    self.pump()
                }
            }
        }
        if next >= tiles.count && running == 0 && !reportedEnd {
            reportedEnd = true
            let (total, bad) = (finished, failed)
            deliver { self.done(total, bad) }
        }
    }

    private func count(ok: Bool, report: Bool) {
        finished += 1
        if !ok { failed += 1 }
        guard report else { return }
        let (now, bad) = (finished, failed)
        deliver { self.progress(now, self.tiles.count, bad) }
    }

    /// Checked on the main queue, where `cancel` is called, so nothing arrives after a cancel.
    private func deliver(_ call: @escaping () -> Void) {
        DispatchQueue.main.async {
            if !self.cancelled { call() }
        }
    }
}

final class CachedTileOverlay: MKTileOverlay {
    init(source: TileSource) {
        super.init(urlTemplate: nil)
        canReplaceMapContent = true
        tileSize = CGSize(width: 256, height: 256)
        if source == .custom { maximumZ = CustomTileServer.shared.snapshot.maxZoom }
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let settings = CustomTileServer.shared.snapshot
        let unavailable = URLError(.resourceUnavailable)
        guard settings.problem == nil, let url = settings.url(z: path.z, x: path.x, y: path.y) else {
            result(nil, unavailable)
            return
        }
        let file = settings.file(z: path.z, x: path.x, y: path.y)
        if settings.mayCache, let data = try? Data(contentsOf: file), TileCache.image(data) != nil {
            result(data, nil)
            return
        }
        TileCache.shared.fetch(url, keepingOwnCopy: settings.mayCache) { data in
            if let data {
                if settings.mayCache && settings.mayStillStore { TileCache.shared.write(data, to: file) }
                result(data, nil)
            } else if settings.mayCache, settings.mayStillStore, let data = CachedTileOverlay.fromParent(path, settings) {
                result(data, nil)
            } else {
                result(nil, unavailable)
            }
        }
    }

    /// Offline, or not saved at this zoom: enlarge the matching part of a stored tile up to six levels up. Not stored.
    private static func fromParent(_ path: MKTileOverlayPath, _ settings: TileServerSettings) -> Data? {
        for up in 1...6 where path.z >= up {
            let file = settings.file(z: path.z - up, x: path.x >> up, y: path.y >> up)
            guard let data = try? Data(contentsOf: file), let parent = TileCache.image(data) else { continue }
            let parts = 1 << up
            let side: CGFloat = 256
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
            return renderer.pngData { _ in
                UIImage(cgImage: parent).draw(in: CGRect(x: -CGFloat(path.x % parts) * side, y: -CGFloat(path.y % parts) * side,
                                                         width: side * CGFloat(parts), height: side * CGFloat(parts)))
            }
        }
        return nil
    }
}
