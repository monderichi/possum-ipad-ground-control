# Comparison of the rewritten files with their old versions (B-7, 2026-12-27)

Output of `tools/cleanroom_compare.py`. The longest identical blocks are printed below the table so that they can be judged: they are declarations of
properties, which other files of the app use, and short lists of standard names.

| File | Old lines | New lines | Identical long lines (>= 40 characters) | Longest identical block |
|---|---:|---:|---:|---:|
| `App/UI/HUDView.swift` | 155 | 263 | 0 of 135 (0%) | 17 |
| `App/UI/HUDCard.swift` | 163 | 116 | 8 of 47 (17%) | 5 |
| `App/UI/LeftSetpointOverlay.swift` | 284 | 291 | 10 of 148 (6%) | 4 |
| `App/UI/TelemetryViews.swift` | 119 | 234 | 0 of 111 (0%) | 2 |
| `App/UI/GraphView.swift` | 63 | 147 | 1 of 48 (2%) | 2 |
| `App/UI/RootView.swift` | 462 | 623 | 27 of 201 (13%) | 6 |
| `App/Map/MapCanvas.swift` | 621 | 859 | 22 of 381 (5%) | 10 |
| `App/UI/ActionsView.swift` | 168 | 288 | 7 of 129 (5%) | 6 |
| `App/UI/FlightDataTabs.swift` | 150 | 364 | 4 of 180 (2%) | 2 |
| `App/UI/GimbalView.swift` | 44 | 56 | 2 of 31 (6%) | 2 |
| `App/UI/JoystickView.swift` | 30 | 47 | 1 of 15 (6%) | 4 |
| `App/UI/InspectorView.swift` | 81 | 96 | 0 of 44 (0%) | 2 |
| `App/UI/LogReviewView.swift` | 231 | 240 | 5 of 101 (4%) | 4 |
| `App/Control/ControlView.swift` | 69 | 106 | 1 of 49 (2%) | 3 |
| `App/UI/SetupView.swift` | 847 | 1186 | 34 of 509 (6%) | 5 |
| `App/UI/SetupExtraPages.swift` | 170 | 136 | 7 of 54 (12%) | 3 |
| `App/UI/RoverSetupPage.swift` | 55 | 52 | 1 of 27 (3%) | 1 |
| `App/UI/SubSetupPage.swift` | 37 | 46 | 2 of 18 (11%) | 3 |
| `App/UI/SetupMotorDirPage.swift` | 117 | 135 | 3 of 69 (4%) | 2 |
| `App/UI/PlanView.swift` | 692 | 998 | 39 of 395 (9%) | 6 |
| `App/Map/TileCache.swift` | 204 | 282 | 15 of 136 (11%) | 7 |
| `App/UI/ParametersView.swift` | 304 | 395 | 19 of 137 (13%) | 3 |
| `App/UI/ParamEditViews.swift` | 194 | 258 | 9 of 116 (7%) | 9 |
| `App/UI/SetupBackupsPage.swift` | 117 | 167 | 3 of 77 (3%) | 2 |
| `Packages/MAVLinkKit/Sources/MAVLinkKit/InitialTune.swift` | 69 | 71 | 5 of 49 (10%) | 5 |

Longest block in App/UI/HUDView.swift (17 lines):
        struct HUDView: View {
        var roll: Double
        var pitch: Double
        var heading: Double
        var airspeed: Double
        var groundspeed: Double
        var altitude: Double
        var climbRate: Double
        var armed: Bool
        var mode: String
        var linkAlive: Bool
        var attitudeStale: Bool = false
        var isSub: Bool = false
        var depth: Double = 0
        var leakDetected: Bool = false
        var warning: String? = nil
        var warningCritical: Bool = false

Longest block in App/Map/MapCanvas.swift (10 lines):
        var measureStart: GeoPoint?
        var measureEnd: GeoPoint?
        var previewCenter: GeoPoint?
        var previewRadius: Double = 0
        var onTap: ((GeoPoint) -> Void)?
        var onMove: ((MapEditTarget, Int, GeoPoint) -> Void)?
        var onSelect: ((MapEditTarget, Int) -> Void)?
        var onLongPress: ((GeoPoint) -> Void)?
        var regionChanged: ((MKMapRect, Int) -> Void)?
        var attributionInsets: UIEdgeInsets = .zero

Longest block in App/UI/ParamEditViews.swift (9 lines):
        struct ParamFilePicker: View {
        let files: [URL]
        let onPick: (URL) -> Void
        let onBrowse: () -> Void
        var title = "Load parameters"
        var folderName = "params"
        var fileKind = ".param"
        var body: some View {
        NavigationStack {

Longest block in App/Map/TileCache.swift (7 lines):
        enum TileSource: String, CaseIterable, Identifiable {
        case appleHybrid = "Apple Satellite"
        case appleStandard = "Apple Map"
        case appleImagery = "Apple Satellite (no labels)"
        case custom = "Custom tile server"
        var id: String { rawValue }
        static var available: [TileSource] {

Longest block in App/UI/RootView.swift (6 lines):
        private var fixName: String {
        switch vehicle.gpsFixType {
        case 0, 1: return "No fix"
        case 2: return "2D"
        case 3: return "3D"
        case 4: return "DGPS"
