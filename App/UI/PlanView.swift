// The Plan screen: mission, fence, rally, survey and circle on a map, exchanged with the vehicle. Clean-room implementation from docs/cleanroom/Screen-PlanView.md; see docs/CLEANROOM_LOG.md.

import MapKit
import MAVLinkKit
import SwiftUI
import UniformTypeIdentifiers

enum PlanMode: String, CaseIterable, Identifiable {
    case mission = "Mission", fence = "Fence", rally = "Rally", survey = "Survey", circle = "Circle"

    var id: String { rawValue }
    var hasList: Bool { self == .mission || self == .fence || self == .rally }

    /// The vehicle list that Read and Write act on; the generators append to the mission.
    var listType: MissionType {
        switch self {
        case .fence: return .fence
        case .rally: return .rally
        case .mission, .survey, .circle: return .mission
        }
    }

    var editTarget: MapEditTarget {
        switch self {
        case .mission: return .mission
        case .fence: return .fence
        case .rally: return .rally
        case .survey: return .survey
        case .circle: return .circle
        }
    }

    var tapHint: String {
        switch self {
        case .mission: return "Tap adds a waypoint"
        case .fence: return "Tap adds a fence corner"
        case .rally: return "Tap adds a rally point"
        case .survey: return "Tap adds a survey corner"
        case .circle: return "Tap sets the circle centre"
        }
    }
}

/// Item comparison for "is this still the same item". Bit patterns, because a vehicle may send NaN parameters and NaN != NaN.
/// The number is left out: it changes when items before this one come or go.
func planSameItem(_ a: MissionItem, _ b: MissionItem) -> Bool {
    a.command == b.command && a.frame == b.frame && a.x == b.x && a.y == b.y && a.z.bitPattern == b.z.bitPattern
        && a.param1.bitPattern == b.param1.bitPattern && a.param2.bitPattern == b.param2.bitPattern
        && a.param3.bitPattern == b.param3.bitPattern && a.param4.bitPattern == b.param4.bitPattern
}

/// The selected row. It remembers its item, so that it never silently points at another one (review GUI-2 item 12).
struct PlanSelection: Equatable {
    var type: MissionType
    var index: Int
    var list: [MissionItem]

    var item: MissionItem? { list.indices.contains(index) ? list[index] : nil }

    /// Where the selected item is in the changed list, or nil.
    func following(_ new: [MissionItem]) -> PlanSelection? {
        guard let old = item else { return nil }
        var next = PlanSelection(type: type, index: index, list: new)
        if new.indices.contains(index) {
            if planSameItem(new[index], old) { return next }
            // Edited in place: everything else is as before.
            if new.count == list.count && new.indices.allSatisfy({ $0 == index || planSameItem(new[$0], list[$0]) }) { return next }
        }
        let found = new.indices.filter { planSameItem(new[$0], old) }
        guard found.count == 1 else { return nil }
        next.index = found[0]
        return next
    }
}

/// What the circle generator and the map preview share. Not kept between launches.
struct PlanCircle: Equatable {
    var center: GeoPoint?
    var radius = 100.0
    var radiusValid = true
}

private struct PlanEditorTarget: Identifiable {
    let id = UUID()
    let type: MissionType
    let index: Int
    let item: MissionItem
}

private enum PlanQuestion {
    case read(MissionType)
    case load(URL)
    case clear(PlanMode)
    case writeRed(String)
    case writeUnchecked(String)
    case notice(title: String, text: String)

    var title: String {
        switch self {
        case .read: return "Replace with the vehicle's list?"
        case .load: return "Replace the mission?"
        case .clear(let mode): return "Clear the \(PlanQuestion.name(mode))?"
        case .writeRed: return "The mission touches a red no-fly zone"
        case .writeUnchecked: return "No-fly zones not checked yet"
        case .notice(let title, _): return title
        }
    }

    static func name(_ mode: PlanMode) -> String {
        switch mode {
        case .mission: return "mission"
        case .fence: return "fence"
        case .rally: return "rally points"
        case .survey: return "survey outline"
        case .circle: return "circle centre"
        }
    }
}

/// Everything the no-fly-zone and hazard checks depend on.
private struct PlanCheckKey: Equatable {
    let plan: Int
    let home: GeoPoint?
    let zones: Int
    let showZones: Bool
    let provider: AirspaceProvider
    let loading: Bool
    let search: String
    let failure: String?
    let lost: Bool
    let hazards: Int
    let showHazards: Bool
}

struct PlanView: View {
    // BUG-037: only the low-rate vehicle state is observed here; the map observes `vehicle.fast` itself.
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var mission: MissionStore
    @Environment(\.gcsTheme) private var theme
    @Environment(\.gcsWindow) private var window
    @ObservedObject private var airspace = AirspaceService.shared
    @ObservedObject private var hazards = GroundHazardService.shared
    /// Redraws the map when the user's tile server settings change.
    @ObservedObject private var tileServer = CustomTileServer.shared
    @AppStorage("map.source") private var sourceRaw = TileSource.appleHybrid.rawValue

    @State private var mode = PlanMode.mission
    @State private var addOnTap = true
    @State private var selection: PlanSelection?
    @State private var circle = PlanCircle()
    @State private var visible: (MKMapRect, Int)?
    @State private var hazardHits: [GroundHazard] = []
    @State private var zoneWarning = NFZPlanWarning()
    @State private var hazardWarning = HazardPlanWarning()
    /// The pilot's choice to show or hide the card; nil follows the window.
    @State private var cardChoice: Bool?
    @State private var editor: PlanEditorTarget?
    @State private var question: PlanQuestion?
    @State private var showFiles = false
    @State private var showImporter = false
    @State private var pickedFile: URL?
    @State private var wantsBrowse = false

    private static var launchReadDone = false

    private var source: TileSource { TileSource(rawValue: sourceRaw) ?? .appleHybrid }
    private var cardShown: Bool { !window.isCompact || (cardChoice ?? !window.isTight) }
    private var cardWidth: CGFloat { window.isCompact ? 320 : 344 }
    private var cardReserve: CGFloat { cardShown ? cardWidth + 24 : 0 }

    private var mapCenter: GeoPoint? {
        if let rect = visible?.0 {
            let c = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
            if CLLocationCoordinate2DIsValid(c) { return GeoPoint(latitude: c.latitude, longitude: c.longitude) }
        }
        return vehicle.position ?? vehicle.home
    }

    var body: some View {
        ZStack {
            map
                .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item]) { result in
                    if case .success(let url) = result { requestLoad(url) }
                }
            topLeft
                .sheet(item: $editor) { target in
                    PlanItemEditor(type: target.type, index: target.index, original: target.item,
                                   onDeleted: { selection = nil })
                        .environmentObject(vehicle)
                        .environmentObject(mission)
                        .environment(\.gcsTheme, theme)
                }
            attribution
            card
                .sheet(isPresented: $showFiles, onDismiss: afterFiles) {
                    ParamFilePicker(files: mission.savedFiles(),
                                    onPick: { pickedFile = $0; showFiles = false },
                                    onBrowse: { wantsBrowse = true; showFiles = false },
                                    title: "Load mission", folderName: "missions", fileKind: ".waypoints")
                        .environment(\.gcsTheme, theme)
                }
        }
        .alert(question?.title ?? "", isPresented: questionShown, presenting: question,
               actions: questionActions, message: questionMessage)
        .onAppear { evaluate() }
        .onChange(of: checkKey) { _ in evaluate() }
        .onChange(of: mode) { _ in selection = nil }
        .onChange(of: mission.version) { _ in followSelection() }
        // A finished Read replaces the list: the old selection means nothing then.
        .onChange(of: mission.busy) { busy in
            if busy == nil { selection = nil }
        }
        .task { await launchRead() }
    }

    // MARK: map

    private var map: some View {
        MapCanvas(vehicle: vehicle, fast: vehicle.fast, mission: mission, tileSource: source,
                  editTarget: addOnTap ? mode.editTarget : .none,
                  previewCenter: mode == .circle ? circle.center : nil,
                  previewRadius: mode == .circle && circle.radiusValid ? circle.radius : 0,
                  onTap: { tapped($0) },
                  onMove: { moved($0, $1, $2) },
                  onSelect: { picked($0, $1) },
                  regionChanged: { visible = ($0, $1) },
                  // Apple's logo and Legal link must stay clear of the card (SIM-3).
                  attributionInsets: UIEdgeInsets(top: 8, left: 8, bottom: 8, right: max(8, cardReserve)),
                  airspaceZones: airspace.zones,
                  airspaceVersion: airspace.version,
                  showAirspace: airspace.showOnMap,
                  hazards: hazards.hazards,
                  hazardVersion: hazards.version,
                  showHazards: hazards.showOnMap,
                  onInspect: { point, meters in
                      hazardHits = hazards.showOnMap ? hazards.index.near(point, meters: meters) : []
                  })
            .ignoresSafeArea(edges: .bottom)
    }

    private func tapped(_ p: GeoPoint) {
        switch mode {
        case .mission, .fence, .rally: mission.add(mode.listType, at: p)
        case .survey: mission.surveyPolygon.append(p)
        case .circle: circle.center = p
        }
    }

    private func moved(_ target: MapEditTarget, _ index: Int, _ p: GeoPoint) {
        switch target {
        case .mission: if index > 0 { mission.move(.mission, index: index, to: p) }
        case .fence: mission.move(.fence, index: index, to: p)
        case .rally: mission.move(.rally, index: index, to: p)
        case .survey: if mission.surveyPolygon.indices.contains(index) { mission.surveyPolygon[index] = p }
        case .circle, .none: break
        }
    }

    private func picked(_ target: MapEditTarget, _ index: Int) {
        guard mode.hasList else { return }
        let type: MissionType
        switch target {
        case .mission: type = .mission
        case .fence: type = .fence
        case .rally: type = .rally
        case .survey, .circle, .none: return
        }
        if type == .mission && index == 0 { return }
        // A marker of another list opens its own editor and selects nothing in the list on show.
        open(type, index, select: type == mode.listType)
    }

    private func open(_ type: MissionType, _ index: Int, select: Bool) {
        let list = mission.items(type)
        guard list.indices.contains(index) else { return }
        if select { selection = PlanSelection(type: type, index: index, list: list) }
        editor = PlanEditorTarget(type: type, index: index, item: list[index])
    }

    private func followSelection() {
        guard let old = selection else { return }
        let next = old.following(mission.items(old.type))
        if next != old { selection = next }
    }

    // MARK: overlays

    private var topLeft: some View {
        VStack(alignment: .leading, spacing: 8) {
            addSwitch
            HStack(alignment: .top, spacing: 8) {
                MapToolsMenu(sourceRaw: $sourceRaw, visible: visible, toolStyle: false, minHeight: 36)
                nfzButton
                hazardButton
            }
            NFZPlanBanner(warning: zoneWarning)
            HazardPlanBanner(warning: hazardWarning)
            if !addOnTap && hazards.showOnMap && !hazardHits.isEmpty {
                HazardCard(hazards: hazardHits) { hazardHits = [] }
            }
            if let text = mission.banner {
                // The only place for transfer results (CA-09, BUG-033): shown whole and as the store wrote it.
                Text(text)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .gcsPanel(radius: 11)
                    .contentShape(Rectangle())
                    .onTapGesture { mission.banner = nil }
            }
        }
        .frame(maxWidth: 380, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .padding(.trailing, cardReserve)
    }

    private var summary: String {
        let count = max(0, mission.mission.count - 1)
        let d = mission.missionDistance
        let length = d >= 1000 ? String(format: "%.2f km", d / 1000) : String(format: "%.0f m", d)
        return "\(count) in mission \u{00B7} \(length)"
    }

    private var addSwitch: some View {
        HStack(spacing: 10) {
            Toggle("Add on tap", isOn: $addOnTap)
                .toggleStyle(.switch)
                .font(.system(size: 12, weight: .bold))
                .fixedSize()
            VStack(alignment: .leading, spacing: 1) {
                Text(addOnTap ? mode.tapHint : "Pan freely; tap a marker to edit")
                    .font(.system(size: 11, weight: .semibold))
                Text(summary)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundColor(theme.muted)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .gcsPanel(radius: 11)
    }

    /// "?" rather than "ON" when nothing complete was loaded for the map centre: an empty map is not "checked".
    private var nfzTitle: String {
        guard airspace.showOnMap else { return "NFZ" }
        return airspace.coverage(at: mapCenter).unknownReason == nil ? "NFZ: ON" : "NFZ: ?"
    }

    private var hazardTitle: String {
        guard hazards.showOnMap else { return "Hazards" }
        return hazards.unknownReason(at: mapCenter) == nil ? "Hazards: ON" : "Hazards: ?"
    }

    private var nfzButton: some View {
        layerButton(nfzTitle, active: airspace.showOnMap, identifier: "plan.nfz") {
            airspace.showOnMap.toggle()
            if airspace.showOnMap, !airspace.hasLiveResult, !airspace.isRestoring, airspace.providerProblem == nil,
               let center = mapCenter, airspace.coverage(at: center).unknownReason != nil {
                Task { await airspace.search(center: center) }
            }
        }
    }

    private var hazardButton: some View {
        layerButton(hazardTitle, active: hazards.showOnMap, identifier: "plan.hazards") {
            hazards.showOnMap.toggle()
            hazardHits = []
            if hazards.showOnMap, let center = mapCenter, hazards.unknownReason(at: center) != nil {
                Task { await hazards.search(center: center) }
            }
        }
    }

    private func layerButton(_ title: String, active: Bool, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).lineLimit(1).fixedSize().padding(.horizontal, 12) // the style has no padding without a minimum width
        }
        .buttonStyle(GCSMapToolStyle(active: active, minWidth: 0, minHeight: 34))
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.panel))
        .accessibilityIdentifier(identifier)
    }

    /// LIC-08, LIC-17: data credits, above Apple's own logo and Legal link.
    private var attribution: some View {
        VStack(alignment: .leading, spacing: 4) {
            if airspace.showOnMap && !airspace.zones.isEmpty && !airspace.attributionText.isEmpty {
                Text(airspace.attributionText)
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: 0xCBD5E1))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(hex: 0x0A101A, opacity: 0.72)))
                    .accessibilityIdentifier("plan.nfzAttribution")
            }
            HazardAttribution()
            MapAttributionLabel(source: source)
        }
        .allowsHitTesting(false)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(.leading, 12)
        .padding(.trailing, max(12, cardReserve))
        .padding(.bottom, 34)
    }

    @ViewBuilder
    private var card: some View {
        if cardShown {
            PlanCard(mode: $mode, selection: $selection, circle: $circle,
                     flagged: zoneWarning.flagged,
                     onOpen: { open(mode.listType, $0, select: true) },
                     onRead: requestRead,
                     onWrite: requestWrite,
                     onClear: { question = .clear(mode) },
                     onSave: save,
                     onLoad: { showFiles = true },
                     onHide: window.isCompact ? { cardChoice = false } : nil)
                .frame(width: cardWidth)
                .gcsPanel()
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        } else {
            Button {
                cardChoice = true
            } label: {
                Label("Show plan card", systemImage: "sidebar.right")
            }
            .buttonStyle(GCSMapToolStyle())
            .accessibilityLabel("Show plan card")
            .accessibilityIdentifier("plan.showCard")
            .padding(12)
            .padding(.bottom, 34)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
    }

    // MARK: checks and transfers

    private var checkKey: PlanCheckKey {
        PlanCheckKey(plan: mission.version, home: vehicle.home, zones: airspace.version, showZones: airspace.showOnMap,
                     provider: airspace.provider, loading: airspace.isLoading,
                     search: String(describing: airspace.lastSearch), failure: airspace.lastFailure,
                     lost: airspace.savedZonesLost, hazards: hazards.version, showHazards: hazards.showOnMap)
    }

    @MainActor private func evaluate() {
        zoneWarning = NFZPlanWarning.evaluate(mission: mission.mission, home: vehicle.home)
        hazardWarning = HazardPlanWarning.evaluate(mission: mission.mission, home: vehicle.home)
    }

    private func requestRead() {
        let type = mode.listType
        if mission.hasUnsavedEdits(type) {
            question = .read(type)
        } else {
            read(type)
        }
    }

    private func read(_ type: MissionType) {
        selection = nil
        mission.read(type)
    }

    @MainActor private func requestWrite() {
        let type = mode.listType
        if type == .mission, let text = NFZChecks.stillLoading {
            question = .writeUnchecked(text)
        } else if type == .mission, let red = NFZPlanWarning.evaluate(mission: mission.mission, home: vehicle.home).redMessage {
            question = .writeRed(red)
        } else {
            mission.write(type)
        }
    }

    private func clear(_ what: PlanMode) {
        selection = nil
        switch what {
        case .mission, .fence, .rally: mission.clear(what.listType)
        case .survey: mission.surveyPolygon = []
        case .circle: circle.center = nil
        }
    }

    @MainActor private func launchRead() async {
        guard LaunchHook.bool("MPReadMission"), !PlanView.launchReadDone else { return }
        for _ in 0..<150 {
            if mission.isAttached {
                PlanView.launchReadDone = true
                mission.read(.mission)
                return
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
            if Task.isCancelled { return }
        }
    }

    // MARK: files

    private func save() {
        do {
            let url = try mission.save()
            question = .notice(title: "Saved to Files", text: "missions/\(url.lastPathComponent)")
        } catch {
            question = .notice(title: "Not saved", text: error.localizedDescription)
        }
    }

    private func afterFiles() {
        if let url = pickedFile {
            pickedFile = nil
            requestLoad(url)
        } else if wantsBrowse {
            wantsBrowse = false
            showImporter = true
        }
    }

    private func requestLoad(_ url: URL) {
        if mission.hasUnsavedEdits(.mission) {
            question = .load(url)
        } else {
            load(url)
        }
    }

    private func load(_ url: URL) {
        do {
            try mission.load(url)
            selection = nil
            mode = .mission
        } catch let error as WaypointFile.ParseError {
            let reason: String
            switch error {
            case .notWaypointFile: reason = "it is not a waypoint file"
            case .badLine(let line): reason = "line \(line) is bad"
            case .tooManyItems: reason = "it has more than \(WaypointFile.maxItems) items"
            }
            mission.banner = "\(url.lastPathComponent) not loaded: \(reason)."
        } catch {
            mission.banner = "\(url.lastPathComponent) not loaded: \(error.localizedDescription)"
        }
    }

    // MARK: questions

    private var questionShown: Binding<Bool> {
        Binding(get: { question != nil }, set: { if !$0 { question = nil } })
    }

    @ViewBuilder
    private func questionActions(_ q: PlanQuestion) -> some View {
        switch q {
        case .read(let type):
            Button("Replace", role: .destructive) { read(type) }
            Button("Cancel", role: .cancel) {}
        case .load(let url):
            Button("Replace", role: .destructive) { load(url) }
            Button("Cancel", role: .cancel) {}
        case .clear(let what):
            Button("Clear", role: .destructive) { clear(what) }
            Button("Cancel", role: .cancel) {}
        case .writeRed, .writeUnchecked:
            Button("Write anyway", role: .destructive) { mission.write(.mission) }
            Button("Cancel", role: .cancel) {}
        case .notice:
            Button("OK", role: .cancel) {}
        }
    }

    private func questionMessage(_ q: PlanQuestion) -> Text {
        switch q {
        case .read(let type):
            return Text("The \(type.label.lowercased()) on this iPad has changes that are not on the vehicle. Reading discards them.")
        case .load:
            return Text("The mission on this iPad has changes that are neither on the vehicle nor in a file. Loading discards them.")
        case .clear:
            return Text("This changes only the plan on the iPad. To change the vehicle, press Write afterwards.")
        case .writeRed(let text), .writeUnchecked(let text):
            return Text(text)
        case .notice(_, let text):
            return Text(text)
        }
    }
}
