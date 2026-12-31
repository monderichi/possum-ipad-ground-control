# B-7: App/Map/TileCache.swift

Target: map layers and the store of map tiles, whose old version was described as following Mission Planner's map cache. This text
describes results only. Items marked **(new)** were not so in the old build; they are repeated under "Open points".

## 1. Interface

All internal to the app module.

| Declaration | Used by |
|---|---|
| `enum TileSource: String, CaseIterable, Identifiable`, cases `appleHybrid`, `appleStandard`, `appleImagery`, `custom` | `MapCanvas`, `FlightMapView`, `PlanView`, `OfflineMaps`, `CustomTileServerViews` |
| `TileSource.available: [TileSource]` (static) | layer menu in `FlightMapView` |
| `template: String?` | `MapCanvas`: changes when the server settings change; nil = no custom layer |
| `allowsCaching: Bool` | `MapCanvas` |
| `allowsAreaDownload: Bool` | `OfflineMaps`, `FlightMapView` |
| `attribution: String?` | `MapAttributionLabel` |
| `final class CustomTileServer: ObservableObject`, `static let shared` | `CustomTileServerViews`, `FlightMapView` |
| its `@Published var urlTemplate: String`, `attribution: String`, `apiKey: String`, `mayCache: Bool`, `maxZoom: Int` | edited through bindings in `CustomTileServerSection` |
| its `problem: String?` (nil = usable) and `host: String` | `CustomTileServerSection`; offline maps sheet |
| `final class TileCache`, `static let shared` | `OfflineMaps`, `FlightMapView` |
| `TileCache.TileKey: Hashable`, `init(z: Int, x: Int, y: Int)` | `OfflineMaps` |
| `download(_ source: TileSource, tiles: [TileKey], progress: @escaping (Int, Int, Int) -> Void, done: @escaping (Int, Int) -> Void) -> () -> Void` | `OfflineMaps`; the result cancels |
| `size(_ source: TileSource) -> Int64` (bytes) | `FlightMapView`, from a background queue |
| `clear(_ source: TileSource)` | `OfflineMaps` |
| `final class CachedTileOverlay: MKTileOverlay`, `init(source: TileSource)` | `MapCanvas` |

Not used by any other file and free to drop: helper members for folder, file extension and "is Apple", single-tile load / store, and a function
that lists the tiles of a map rectangle (`TileMath` in MAVLinkKit does the area planning). `testing/` uses none of this file.
Uses `DocumentsStore.shared.tiles`.

## 2. Purpose and content
Offers the map layers, holds the user's own tile server settings, and stores that server's tiles on the iPad so the map works at the field,
where the ExpressLRS hotspot has no internet. It has no view of its own; `CustomTileServerSection` and the offline maps sheet are the user interface.

## 3. Behaviour

### 3.1 Layers
| Case | Raw value (shown in the menu and stored: exact) | Map |
|---|---|---|
| `appleHybrid` | `Apple Satellite` | satellite with labels; default and fallback everywhere |
| `appleStandard` | `Apple Map` | standard |
| `appleImagery` | `Apple Satellite (no labels)` | satellite only |
| `custom` | `Custom tile server` | the user's server |

- `available` gives the three Apple layers in this order, and `custom` last, only while its settings are usable.
- **LIC-07, LIC-08**: Apple MapKit is the only built-in map. No other provider's address may be in the code, as default, example or fallback:
  Esri World Imagery and OpenStreetMap tiles were removed because keyless use, bulk download and offline use have no licence.
- **LIC-17**: Apple tiles are never stored or downloaded by the app; MapKit gives no offline right. Its attribution is drawn by MapKit, so
  `attribution` is nil for Apple layers.
- For `custom`, `attribution` is the user's trimmed text. It must be on the map whenever the layer is. **(new)** nil while the settings are
  not usable, because Apple's map is then on screen.

### 3.2 The user's tile server
| UserDefaults key | Value | Default |
|---|---|---|
| `tiles.custom.template` | URL template | empty |
| `tiles.custom.attribution` | text the provider requires | empty |
| `tiles.custom.apiKey` | optional key | empty |
| `tiles.custom.mayCache` | "I have the right to cache these tiles" | **false** |
| `tiles.custom.maxZoom` | highest zoom the server has | 19; a stored value outside 1...22 counts as 19 |

Every change is stored at once and takes effect on the map without a restart. Surrounding white space is ignored in template, key and attribution.

Placeholders `{z}`, `{x}`, `{y}` (web-Mercator tile numbers, y counted from the north) and optionally `{key}`; each may occur more than once.

The settings are **usable** only when all of this holds. Otherwise `problem` says in plain words what to do, first problem first:
1. there is a template;
2. it is a valid URL with scheme https or http;
3. it contains all three of `{z}`, `{x}`, `{y}`;
4. if it contains `{key}`, a key is entered;
5. an attribution text is entered.

An unusable server is never contacted: no template, no tiles, no download. Recommend https in the text; the app's transport security allows http only
in the local network, so remote http fails (**RA-21**).

`host` is the server's host name for display, with a neutral text when there is none. The API key must not appear in `host`, attribution,
folder names, messages or logs. The key goes only into the request to the user's own server. It is stored in UserDefaults, not in the
Keychain (decision recorded for CA-16 / RA-20); keep that unless the lead decides otherwise.

### 3.3 The right to cache
**Storing tiles, reading stored tiles and saving areas are allowed only for `custom`, only with usable settings, and only while the user's
confirmation is on.** `allowsCaching` and `allowsAreaDownload` both say this. Without the confirmation tiles come from the network only, the
server's HTTP cache headers are obeyed, and the app writes no tile file.

The confirmation is checked for every tile, not only when a download starts. **(new)** If it is withdrawn during an area download, the rest
is not fetched and counts as failed. Turning it off does not delete files; it only stops their use.

### 3.4 Files
- `Documents/tiles/<folder>/<z>/<x>/<y>.<ext>`. In Documents so that tiles survive a re-signed install and can be seen in the Files app.
- `<folder>` is `custom-` followed by the 64-bit FNV-1a hash of the trimmed template's UTF-8 bytes in lower-case hexadecimal without leading
  zeros (offset basis cbf29ce484222325, prime 100000001b3). One folder per template, so tiles of two servers never mix. The template is
  hashed with `{key}` unfilled, so a new key keeps the tiles. Keep this exact, or saved areas are lost on update.
- `<ext>` is the lower-case extension of the URL's path if it is png, jpg, jpeg or webp, else `tile`.
- Written atomically, folders created as needed. Stored tiles do not expire and are not re-validated; only `clear` removes them.
- **Old folders** `esri_world_imagery` and `osm` in `Documents/tiles` are deleted when the cache is first used (**LIC-07/08**; users of older test
  builds lose those maps on purpose, **FA-09**). Nothing else there is touched.
- `size` is the sum of the file sizes in the current folder, 0 if there is none. `clear` deletes that folder. For Apple layers both have nothing to do.

### 3.5 Network rules
- At most 6 connections per host, 15 s request timeout.
- With caching allowed: look for the file first, then ask the network without the system's URL cache (the app keeps its own copy) and
  store the answer. Without: network with the normal protocol cache policy.
- User agent `PossumPilot/<version> (iPadOS ground control station)`, so a provider can recognise the app; no personal data, no contact address.
- Only HTTP status 200 with a non-empty body is a tile. Anything else is a failure and is never stored.
  **(new)** The body must also be a readable image: a hotspot's login page answers 200 and would otherwise stay on the map for good.
- A failed tile does not raise an alert; the map stays empty there. No automatic retry; MapKit asks again when needed.

### 3.6 Map overlay
- Replaces Apple's map (`canReplaceMapContent`), 256 pt tiles, highest zoom from the settings.
- With caching allowed and no tile available (offline, or not saved at this zoom), use the nearest stored parent tile, up to 6 zoom levels up:
  its matching part enlarged to 256 x 256 px. It is not stored as a tile. If there is none, report a resource-unavailable error.
- A damaged stored file must not crash and must not stop the search for a parent.

### 3.7 Area download
- If `allowsAreaDownload` is false: nothing is fetched, `done(0, 0)` arrives later on the main queue, and the cancel handle does nothing.
- At most 6 tiles at a time, in the order given, at low priority, off the main thread. A tile whose file exists is skipped without a
  request and counts as done, so an *Update* only fills gaps and a stopped download can be resumed.
- `progress(done, total, failed)` on the main queue, after each fetched tile; for skipped tiles about every 25 is enough. `done` counts
  failed ones too. At the end once `done(done, failed)` on the main queue.
- One failed tile does not stop the others. **(new)** A tile that could not be written (storage full) counts as failed: otherwise the pilot is
  told that an area works without internet when it does not.
- Cancel: no new requests start; up to 6 running ones may finish and are kept. **(new)** After cancelling, neither `progress` nor `done` is called:
  `OfflineMapStore.cancel()` has already cleaned up, and a late call would show "saved" after "stopped" or disturb the next download.
- **The cap is 40 000 tiles per area and belongs to `OfflineMapStore.maxTiles`**, with the radius (1...100 km) and zoom choice in the offline maps
  sheet. This file does not cap; it must cope with 40 000 keys without blocking the main thread or building 40 000 requests at once.

### 3.8 Concurrency
MapKit asks for tiles on background threads while the user edits the settings on the main thread. **(new)** For each tile, take URL, folder,
extension and the right to cache from **one** consistent snapshot of the settings: no data race, and no tile of one server in another's folder.
`size` and image work must be safe off the main thread. `CustomTileServer` changes its published values only on the main thread.

## 4. Fixed names
- Raw values of `TileSource`: stored under `map.source` (set by Fly and Plan) and in the saved areas (`offline.areas`); UI tests tap
  `Apple Map` and `Apple Satellite (no labels)` in the layer menu.
- The five `tiles.custom.*` UserDefaults keys. `CustomTileServerSection` sets three equal accessibility identifiers itself.
- Folder and file names of 3.4, including the two old folders.
- No launch hooks, MAVLink commands or ArduPilot parameters. No text of this file is looked for by a test.

## 5. Window sizes, theme, redraw
No views. `CustomTileServer` publishes only when the user edits it; the cache publishes nothing, so tiles never redraw a screen.

## 6. Sources
- Apple: `MKTileOverlay` (template, `canReplaceMapContent`, `loadTile`), `URLSessionConfiguration`, `NSAppTransportSecurity`; the MapKit terms in
  the Apple Developer Program License Agreement.
- Tile numbering: https://wiki.openstreetmap.org/wiki/Slippy_map_tilenames
- FNV-1a: https://datatracker.ietf.org/doc/html/draft-eastlake-fnv
- HTTP caching: https://www.rfc-editor.org/rfc/rfc9111

## 7. Free choices
Wording of the problems, the split into types, how waiting and counting are done, image scaling and quality, the version in the user agent.

### Open points (for the lead)
1. The **(new)** items: attribution while unusable (3.1), withdrawal during a download (3.3), image check (3.5), storage full and calls after
   cancel (3.7), settings snapshot (3.8). Written as requirements; strike what you do not want.
2. The caching confirmation stays on when the user enters another provider's template. It was given for the first one; asking again would fit
   LIC-07 better.
3. After a template change the old folder stays: not counted in "Space used" and not deletable in the app, only in the Files app.
4. Tiles in Documents go into the iPad's backup (an area can have several hundred MB). Apple asks to exclude data that can be downloaded again.
5. The offline download can ask for zoom levels above the server's highest zoom; those tiles fail. The limit would belong in the offline maps sheet.
