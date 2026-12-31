# B-6/B2: App/Vehicle/ParamMetadata.swift

Role: the in-memory model of parameter descriptions (display name, description, units, range, increment, value list, bitmask, reboot flag, read-only, advanced) and the repository that stores/loads the downloaded
descriptions per firmware. **Nothing is bundled (LIC-03)**: descriptions are ArduPilot's own documentation, downloaded only when the user asks (`ParamDocs.swift`, ArduPilot's `apm.pdef.json`), written to Application Support and converted at load time by
`ParamDocsConverter.convert(_ data: Data) throws -> [String: ParamMeta]` (a separate file, not part of this spec; it is the only producer of `ParamMeta` values and the only caller of the memberwise initialiser). Without a file the app shows names and values only.

## 1. Public interface

```
struct ParamMeta: Decodable {                                  // App (ParamEditViews, ParametersView, ParameterStore, ParamDocs), harness
    struct Option: Decodable, Hashable, Identifiable {
        let code: Double
        let label: String
        var id: Double { get }                                 // code
        init(code: Double, label: String)
        init(from decoder: Decoder) throws                     // decodes a two-element array [code, label]
    }
    let n: String?  let d: String?  let u: String?             // display name, description, units
    let r: [Double]?                                           // [low, high]
    let i: Double?                                             // increment
    let v: [Option]?  let b: [Option]?                         // value list, bitmask list
    let rb: Int?  let ro: Int?  let a: Int?                    // reboot required, read only, advanced (1 = true)
    init(n: String? = nil, d: String? = nil, u: String? = nil, r: [Double]? = nil, i: Double? = nil,
         v: [Option]? = nil, b: [Option]? = nil, rb: Int? = nil, ro: Int? = nil, a: Int? = nil)
    var displayName: String { get }                            // n ?? ""
    var summary: String { get }                                // d ?? ""
    var units: String? { get }                                 // u
    var range: ClosedRange<Double>? { get }
    var increment: Double? { get }                             // i
    var values: [Option] { get }                               // v ?? []
    var bits: [Option] { get }                                 // b ?? []
    var rebootRequired: Bool { get }                           // rb == 1
    var readOnly: Bool { get }                                 // ro == 1
    var advanced: Bool { get }                                 // a == 1
    func label(for value: Float) -> String?
}

enum ParamMetadataRepository {                                 // App (ParameterStore, ParamDocs); harness
    static let didChange: Notification.Name                    // "ParamMetadataRepository.didChange"; object = firmware name String
    static var directoryOverride: URL?                         // harness only; nil by default
    static var directory: URL { get }
    static func fileURL(firmware: String) -> URL
    static func firmwareName(vehicleType: UInt8) -> String?
    static func load(firmware: String) -> [String: ParamMeta]
    @discardableResult static func install(firmware: String, data: Data) throws -> Int
    static func remove(firmware: String)
    static func isDownloaded(firmware: String) -> Bool
}
```

## 2. Behaviour

### 2.1 `ParamMeta`
- Short keys `n d u r i v b rb ro a` are also the JSON keys (the struct is `Decodable`; missing keys are nil). `Option` decodes from a two-element JSON array, number then string; any other shape fails to decode.
- `range`: non-nil only when `r` has exactly two elements and r[0] <= r[1] (also nil for NaN, which fails the comparison); the closed range r[0]...r[1].
- `label(for: value)`: the label of the first entry of `values` whose `code` equals `Double(value)` exactly, else nil.
- All derived properties are pure; `Option.id` = `code` (so duplicate codes would not be unique in a list; the converter dedupes).

### 2.2 Storage
- `directory`: `directoryOverride` if set, otherwise `<Application Support>/ParamDocs`, created if missing (errors ignored). `fileURL(firmware:)` = `<directory>/<firmware>.pdef.json`. The stored file is the **downloaded bytes unchanged**.
- `firmwareName(vehicleType:)`: from `MAVType.firmware`: copter "ArduCopter", plane "ArduPlane", rover "ArduRover", sub "ArduSub", tracker "AntennaTracker"; other or unknown type nil.
- `load(firmware:)`: serialised by a lock (callable from any thread). Returns the in-memory cached dictionary if present; else reads `fileURL`, converts with `ParamDocsConverter.convert`, caches and returns it; a missing/unreadable file or a conversion error returns `[:]` and
  is **not** cached (so a later install is seen).
- `install(firmware:data:)`: converts first; on conversion failure throws and **leaves the stored file and cache untouched** (a bad download must not destroy good descriptions). On success writes the bytes atomically to `fileURL`, replaces the cache entry,
  posts `didChange` (object = firmware, via the default NotificationCenter) and returns the number of parameters converted.
- `remove(firmware:)`: deletes the file (ignoring errors), clears the cache entry, posts `didChange`.
- `isDownloaded(firmware:)`: the file exists.
- Posting happens on the calling thread; observers (`ParameterStore`) reload metadata on notification and hop to the main thread themselves.

## 3. Tests that pin it

- Harness (NewCodeScenarios): `probe:nc_param_docs_convert` (nothing downloaded -> empty; install stores and returns the count 5; load after install finds `FRAME_CLASS` with its display name; installing JSON without parameters throws and keeps the 5 existing entries;
  remove clears file and cache; uses `directoryOverride`), plus the metadata-dependent checks in `nc_param_nan_setup`, `nc_param_huge_setup`, `params`.
- Catalyst UI: `test_C4_paramEditorListsAndBitmask` (value lists and bitmask editors built from `values`/`bits`).
