// Flight Data map: vehicle, home, trail, the current mission/fence/rally, with map tools.

import MapKit
import MAVLinkKit
import SwiftUI

struct FlightMapView: View {
    // BUG-037 (round 3): observes only the low-rate vehicle state; the map gets `vehicle.fast` and observes it itself.
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var mission: MissionStore
    @EnvironmentObject var commands: CommandCenter
    @Environment(\.gcsTheme) private var theme
    @ObservedObject private var airspace = AirspaceService.shared
    @ObservedObject private var hazards = GroundHazardService.shared
    /// Hazards under the last tap.
    @State private var bottomCardHeight: CGFloat = 0
    @State private var hazardHits: [GroundHazard] = []
    var onOpenNovice: () -> Void = {}
    var onOpenAutoTune: (() -> Void)? = nil
    @AppStorage("map.source") private var sourceRaw = TileSource.appleHybrid.rawValue
    /// SIM-3: same key as HUDCard; decides where the Apple Maps attribution can sit.
    @AppStorage("fly.hudHidden") private var hudHiddenWide = false
    /// FA-01: narrow windows (< 1000 pt) have their own remembered choice, default = pill (same keys as HUDCard).
    @AppStorage("fly.hudHiddenNarrow") private var hudHiddenNarrow = true
    @Environment(\.gcsWindow) private var window
    private var hudHidden: Bool { window.isNarrow ? hudHiddenNarrow : hudHiddenWide }
    private var dockReserve: CGFloat { window.isNarrow ? FlyMetrics.dockReserveNarrow : FlyMetrics.dockReserveWide }
    @State private var follow = true
    @State private var mapCommandSeq = 0
    @State private var zoomCommand: (id: Int, delta: Double)?
    @State private var centerTarget: (id: Int, point: GeoPoint)?
    @State private var flyTarget: GeoPoint?
    @State private var flyAlt: Double = 20
    @State private var flyAltValid = true // false while the card's altitude text is empty / invalid
    @State private var visible: (MKMapRect, Int)?
    /// Long-press menu target, and the distance tool's two points.
    @State private var menuPoint: GeoPoint?
    @State private var measureStart: GeoPoint?
    @State private var measureEnd: GeoPoint?
    /// Measure tool armed from the map-tools column: the next long-press is the first point (no menu).
    @State private var measuring = false
    /// "Fly here" into or across a red zone, waiting for confirmation.
    @State private var nfzFlyHere: NFZFlyHereRequest?

    private struct NFZFlyHereRequest {
        let point: GeoPoint
        var title = "Red no-fly zone"
        let message: String
    }

    /// SIM-3: HUD card is 348 pt wide at 12 pt margin, so the attribution starts to its right; it sits above the
    /// bottom Fly pill row (about 56 pt) rather than under it. With the HUD collapsed to a pill it only clears the pill.
    private var attributionInsets: UIEdgeInsets {
        if hudHidden {
            return UIEdgeInsets(top: 8, left: 12, bottom: 84, right: 8)
        }
        return UIEdgeInsets(top: 8, left: 372, bottom: 72, right: 8)
    }

    private var source: TileSource { TileSource(rawValue: sourceRaw) ?? .appleHybrid }

    private var isCopter: Bool { MAVType(rawValue: vehicle.vehicleType)?.firmware == .copter }

    /// The attributions must stay readable (ODbL), so they move above the card at the bottom.
    private var bottomCardProbe: some View {
        GeometryReader { geo in
            Color.clear
                .onAppear { bottomCardHeight = geo.size.height }
                .onChange(of: geo.size.height) { bottomCardHeight = $0 }
        }
    }

    private var measureText: String? {
        guard let a = measureStart, let b = measureEnd else { return nil }
        let d = Geo.distance(a, b)
        let ds = d >= 1000 ? String(format: "%.2f km", d / 1000) : String(format: "%.0f m", d)
        return "\(ds) · bearing \(Int(Geo.bearing(a, b).rounded()))°"
    }

    private func measureButton(iconOnly: Bool, height: CGFloat) -> some View {
        let on = measuring || measureStart != nil
        return Button {
            measuring = !on
            if on {
                measureStart = nil
                measureEnd = nil
            }
        } label: {
            if iconOnly { Image(systemName: "ruler").frame(maxWidth: .infinity) } else { Text("Measure") }
        }
        .buttonStyle(GCSMapToolStyle(active: on, minWidth: iconOnly ? 0 : 102, minHeight: height))
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.panel)) // SIM-2
        .accessibilityLabel("Measure")
        .accessibilityIdentifier("map.measure")
    }

    private func clearTrailButton(iconOnly: Bool, height: CGFloat) -> some View {
        Button {
            vehicle.clearTrail()
        } label: {
            if iconOnly { Image(systemName: "eraser").frame(maxWidth: .infinity) } else { Text("Clear Trail") }
        }
        .buttonStyle(GCSMapToolStyle(minWidth: iconOnly ? 0 : 102, minHeight: height))
        .accessibilityLabel("Clear Trail")
        .accessibilityIdentifier("map.clearTrail")
    }

    /// Distance chip (`.panel`), shown while the Measure tool is active.
    private var measureChip: some View {
        HStack(spacing: 8) {
            Image(systemName: "ruler")
            Text(measureText ?? (measureStart == nil ? "Long-press the first point" : "Long-press the second point"))
                .font(.system(size: 12, weight: .semibold)).monospacedDigit()
            Button {
                measuring = false
                measureStart = nil
                measureEnd = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .accessibilityLabel("Clear measurement")
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .gcsPanel(radius: 11)
    }

    var body: some View {
        GeometryReader { geo in
            let veryShort = geo.size.height < 720
            let compactTools = geo.size.height < 820
            let toolH: CGFloat = veryShort ? 26 : (compactTools ? 31 : 38)
            let toolGap: CGFloat = veryShort ? 4 : (compactTools ? 5 : 7)
            let setpointMaxBody: CGFloat = min(360, max(100, geo.size.height - (window.isShort ? 350 : 505)))
            ZStack {
                MapCanvas(vehicle: vehicle, fast: vehicle.fast, mission: mission, tileSource: source, follow: follow,
                      measureStart: measureStart, measureEnd: measureEnd,
                      onLongPress: { p in
                          if measuring || (measureStart != nil && measureEnd == nil) {
                              // distance tool: first point, then second point; a third press starts over
                              if measureStart == nil || measureEnd != nil {
                                  measureStart = p
                                  measureEnd = nil
                              } else {
                                  measureEnd = p
                              }
                          } else {
                              openMapMenu(at: p)
                          }
                      },
                      regionChanged: { rect, zoom in visible = (rect, zoom) },
                      attributionInsets: attributionInsets,
                      onUserPan: { if follow { follow = false } },
                      zoomCommand: zoomCommand,
                      centerTarget: centerTarget,
                      airspaceZones: airspace.zones,
                      airspaceVersion: airspace.version,
                      showAirspace: airspace.showOnMap,
                      hazards: hazards.hazards,
                      hazardVersion: hazards.version,
                      showHazards: hazards.showOnMap,
                      onInspect: { p, meters in
                          hazardHits = hazards.showOnMap ? hazards.index.near(p, meters: meters) : []
                      })
                .ignoresSafeArea(edges: .bottom)

            // `.top-left-badges`: map layer + zoom (+ water / depth for ArduSub), then the distance chip.
            HStack(alignment: .top, spacing: 8) {
                FlyMapBadges(source: source, zoom: visible?.1)
                if measuring || measureStart != nil { measureChip }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(12)

            // gui.md §3.2/§3.4/§3.6: non-blocking overlays. Fast values are read only inside these subviews (BUG-037).
            // Left setpoint card: prototype top 56 / left 12.
            LeftSetpointOverlay(maxBodyHeight: setpointMaxBody)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.leading, 12)
                .padding(.top, 56)

            // `.fly-banner` / `.leak-banner`: top centre, top 12.
            FlyBanners()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 12)
                .padding(.leading, window.isNarrow ? 210 : 262) // FA-01: clear the map badges / the map tools only
                .padding(.trailing, window.isNarrow ? 140 : 262)

            // `.coach-bar` (top 56, max width = screen - 520) and the AutoTune banner below it.
            VStack(spacing: 8) {
                NFZFlyBanner()
                NoviceCoachBar(onOpenNovice: onOpenNovice)
                AutoTuneBanner(onOpenAutoTune: onOpenAutoTune ?? onOpenNovice)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 56)
            .padding(.leading, window.isNarrow ? 210 : 262) // FA-01: keep coach/AutoTune clear when narrow
            .padding(.trailing, window.isNarrow ? 140 : 262)

            // `.map-tools`: top 12 / right 12 (compact height + paired NFZ/search row on 820 pt / 744 pt iPads).
            VStack(alignment: .trailing, spacing: toolGap) {
                MapToolsMenu(sourceRaw: $sourceRaw, visible: visible, toolStyle: true, minHeight: toolH)
                HStack(spacing: 5) {
                    Button {
                        zoomBy(1)
                    } label: {
                        Text("+")
                            .font(.system(size: 16, weight: .heavy))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(GCSMapToolStyle(minWidth: 0, minHeight: toolH))
                    .accessibilityLabel("Zoom in")
                    .accessibilityIdentifier("map.zoomIn")
                    Button {
                        zoomBy(-1)
                    } label: {
                        Text("\u{2212}")
                            .font(.system(size: 16, weight: .heavy))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(GCSMapToolStyle(minWidth: 0, minHeight: toolH))
                    .accessibilityLabel("Zoom out")
                    .accessibilityIdentifier("map.zoomOut")
                }
                .frame(width: 102)
                Button {
                    follow.toggle()
                } label: {
                    Text(follow ? "Follow: ON" : "Follow: OFF")
                }
                .buttonStyle(GCSMapToolStyle(active: follow, minHeight: toolH))
                // SIM-2: opaque base behind the translucent active tint (GCSMapToolStyle lives in Theme.swift).
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.panel))
                .accessibilityIdentifier("map.follow")
                Button {
                    centerHome()
                } label: {
                    Text("Center Home")
                }
                .buttonStyle(GCSMapToolStyle(minHeight: toolH))
                .disabled(vehicle.home == nil)
                .accessibilityIdentifier("map.centerHome")
                if veryShort {
                    // FA-01: the smallest windows need this row for the dock below (ARM met "Hazards" at 700 x 600).
                    HStack(spacing: 5) {
                        measureButton(iconOnly: true, height: toolH)
                        clearTrailButton(iconOnly: true, height: toolH)
                    }
                    .frame(width: 102)
                } else {
                    measureButton(iconOnly: false, height: toolH)
                    clearTrailButton(iconOnly: false, height: toolH)
                }

                if airspace.showOnMap {
                    HStack(spacing: 5) {
                        Button {
                            airspace.showOnMap.toggle()
                        } label: {
                            Text(airspace.coverage(at: currentMapCenter).unknownReason == nil ? "NFZ: ON" : "NFZ: ?")
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(GCSMapToolStyle(active: true, minWidth: 0, minHeight: toolH))
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.panel))
                        .accessibilityIdentifier("map.nfz")

                        Button {
                            if let center = currentMapCenter {
                                Task { await airspace.search(center: center) }
                            }
                        } label: {
                            Image(systemName: airspace.isLoading ? "hourglass" : "magnifyingglass")
                                .font(.system(size: 13, weight: .bold))
                                .frame(width: 32)
                        }
                        .buttonStyle(GCSMapToolStyle(minWidth: 0, minHeight: toolH))
                        .disabled(airspace.isLoading || airspace.providerProblem != nil || currentMapCenter == nil)
                        .accessibilityLabel("Search NFZ here")
                        .accessibilityIdentifier("map.nfzSearch")
                    }
                    .frame(width: 102)
                } else {
                    Button {
                        airspace.showOnMap = true
                        if !airspace.hasLiveResult && !airspace.isRestoring && airspace.providerProblem == nil,
                           let center = currentMapCenter, airspace.coverage(at: center).unknownReason != nil {
                            Task { await airspace.search(center: center) }
                        }
                    } label: {
                        Text("NFZ")
                    }
                    .buttonStyle(GCSMapToolStyle(active: false, minHeight: toolH))
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.panel))
                    .accessibilityIdentifier("map.nfz")
                }
                HStack(spacing: 5) {
                    Button {
                        hazards.showOnMap.toggle()
                        hazardHits = []
                        if hazards.showOnMap, let center = currentMapCenter, hazards.unknownReason(at: center) != nil {
                            Task { await hazards.search(center: center) }
                        }
                    } label: {
                        Text(hazardTitle)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(GCSMapToolStyle(active: hazards.showOnMap, minWidth: 0, minHeight: toolH))
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.panel))
                    .accessibilityIdentifier("map.hazards")
                    if hazards.showOnMap {
                        Button {
                            if let center = currentMapCenter { Task { await hazards.search(center: center) } }
                        } label: {
                            Image(systemName: hazards.isBusy ? "hourglass" : "magnifyingglass")
                                .font(.system(size: 13, weight: .bold))
                                .frame(width: 32)
                        }
                        .buttonStyle(GCSMapToolStyle(minWidth: 0, minHeight: toolH))
                        .disabled(hazards.isBusy || currentMapCenter == nil)
                        .accessibilityLabel("Search ground hazards here")
                        .accessibilityIdentifier("map.hazardSearch")
                    }
                }
                .frame(width: 102)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(12)

            if source.attribution != nil || hazards.showOnMap
                || (airspace.showOnMap && !airspace.zones.isEmpty && !airspace.attributionText.isEmpty) {
                // `.map-attrib`: kept clear of the pill row (bottom centre) and the dock (right edge). LIC-17.
                VStack(alignment: .trailing, spacing: 4) {
                    if source.attribution != nil {
                        MapAttributionLabel(source: source)
                    }
                    HazardAttribution()
                    if airspace.showOnMap && !airspace.zones.isEmpty && !airspace.attributionText.isEmpty {
                        Text(airspace.attributionText)
                            .font(.system(size: 11))
                            .foregroundColor(Color(hex: 0xCBD5E1))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(hex: 0x0A101A, opacity: 0.72)))
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("map.nfzAttribution")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, dockReserve)
                .padding(.bottom, 68 + (menuPoint != nil || !hazardHits.isEmpty ? bottomCardHeight + 6 : 0)) // above the card
            }

            // gui.md §1.2 & §3.1: non-blocking floating card for long-pressed map point (no modal dialogs over the map).
            if let p = menuPoint {
                mapPointCard(p)
                    .background(bottomCardProbe)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.leading, hudHidden ? 12 : FlyMetrics.hudCardReserve)
                    .padding(.trailing, dockReserve)
                    .padding(.bottom, 68)
            } else if !hazardHits.isEmpty {
                HazardCard(hazards: hazardHits) { hazardHits = [] }
                    .background(bottomCardProbe)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.leading, hudHidden ? 12 : FlyMetrics.hudCardReserve)
                    .padding(.trailing, dockReserve)
                    .padding(.bottom, 68)
            }
            }
        }
        .alert(nfzFlyHere?.title ?? "", isPresented: nfzFlyHereShown, presenting: nfzFlyHere) { request in
            Button("Fly here anyway", role: .destructive) { startFlyHere(request.point) }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            Text(request.message)
        }
    }

    /// "?" rather than "ON" when nothing complete was loaded for the map centre.
    private var hazardTitle: String {
        guard hazards.showOnMap else { return "Hazards" }
        return hazards.unknownReason(at: currentMapCenter) == nil ? "Hazards: ON" : "Hazards: ?"
    }

    private var nfzFlyHereShown: Binding<Bool> {
        Binding(get: { nfzFlyHere != nil }, set: { if !$0 { nfzFlyHere = nil } })
    }

    @MainActor private func requestFlyHere(_ p: GeoPoint) {
        let from = vehicle.positionStale ? nil : vehicle.position
        if let text = NFZChecks.stillLoading {
            nfzFlyHere = NFZFlyHereRequest(point: p, title: "No-fly zones not checked yet", message: text)
        } else if let message = NFZChecks.flyHereWarning(from: from, to: p) {
            nfzFlyHere = NFZFlyHereRequest(point: p, message: message)
        } else {
            startFlyHere(p)
        }
    }

    private func startFlyHere(_ p: GeoPoint) {
        flyTarget = p
        menuPoint = nil
        flyHere(to: p)
    }

    private func openMapMenu(at p: GeoPoint) {
        let rel = vehicle.relativeAltitude.isFinite ? vehicle.relativeAltitude : 0
        var suggested = max(10, (rel / 5).rounded() * 5)
        if PilotSettings.shared.capActive && isCopter {
            suggested = min(suggested, PilotSettings.capAltitude)
        }
        flyAlt = suggested
        flyAltValid = true
        menuPoint = p
    }

    @ViewBuilder
    private func mapPointCard(_ p: GeoPoint) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Map point")
                        .font(.system(size: 13, weight: .heavy))
                    Text(String(format: "%.6f, %.6f", p.latitude, p.longitude))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(theme.muted)
                }
                Spacer()
                Button("Cancel") {
                    menuPoint = nil
                }
                .buttonStyle(GCSButtonStyle())
            }

            let nfzHits = airspace.zonesContaining(p).filter { $0.severity == .red || $0.severity == .amber }
            if !nfzHits.isEmpty {
                let hasRed = nfzHits.contains { $0.severity == .red }
                Label("NFZ warning: \(nfzHits[0].name) (\(nfzHits[0].category))", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(hasRed ? theme.redText : theme.amberText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let why = airspace.coverage(at: p).unknownReason {
                Label(why, systemImage: "questionmark.circle.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(theme.amberText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if hazards.showOnMap, let near = hazards.index.near(p, meters: 30).first {
                Label("Ground hazard here: \(near.label)", systemImage: "bolt.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(theme.amberText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if hazards.showOnMap, let why = hazards.unknownReason(at: p) {
                Label(why, systemImage: "bolt.trianglebadge.exclamationmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(theme.amberText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Text("Alt (m)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(theme.muted)
                DecimalField("Altitude (m above home)", value: $flyAlt, isValid: $flyAltValid)
                    // A new point gets a new field, so old typed text never stays over the new suggestion.
                    .id("\(p.latitude),\(p.longitude)")
                    .keyboardType(.numbersAndPunctuation)
                    .font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.input))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(theme.border, lineWidth: 1))
                    .accessibilityLabel("Altitude (m above home)")
                Button("Fly here") {
                    requestFlyHere(p)
                }
                .buttonStyle(GCSButtonStyle(.primary))
                .disabled(!mission.isAttached || !flyAltValid)
            }

            Text(vehicle.armed
                 ? "Fly here switches to GUIDED at this altitude (above home)."
                 : "Not armed — arm & take off in GUIDED first before Fly here.")
                .font(.system(size: 11))
                .foregroundColor(theme.muted)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button {
                    // MAV_CMD_DO_SET_ROI_LOCATION: lat/lon travel as COMMAND_LONG floats, which only keep
                    // about 1 m of precision; fine for pointing a camera.
                    commands.command(195, params: [0, 0, 0, 0, Float(p.latitude), Float(p.longitude), 0],
                                     label: "Point camera at map position")
                    menuPoint = nil
                } label: {
                    Text("Point camera here (ROI)")
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .buttonStyle(GCSButtonStyle())
                .disabled(!mission.isAttached)

                Button {
                    measuring = true
                    measureStart = p
                    measureEnd = nil
                    menuPoint = nil
                } label: {
                    Text("Measure from here")
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .buttonStyle(GCSButtonStyle())
                .accessibilityIdentifier("Measure distance from here")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: 340)
        .gcsPanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map.pointCard")
    }

    private func flyHere(to target: GeoPoint? = nil) {
        guard let p = target ?? flyTarget else { return }
        flyTarget = nil
        // BUG-006/-011: refuse altitudes that fly into the ground or out of sight (−5 m used to be sent).
        guard ActionLimits.flyHere.ok(flyAlt) else {
            mission.banner = "Fly here: altitude must be 2–500 m above home"
            return
        }
        // SAFETY (gui.md 3.6): the beginner cap also limits the typed fly-here altitude (Copter only).
        if PilotSettings.shared.capActive && isCopter && flyAlt > PilotSettings.capAltitude {
            mission.banner = "Fly here: beginner cap limits altitude to \(Int(PilotSettings.capAltitude)) m"
            return
        }
        // Before the mode change: the vehicle would stop and hover in Guided, without a target.
        guard mission.busy == nil else {
            mission.banner = MissionStore.busyText
            return
        }
        let alt = Float(flyAlt)
        guard let g = ArduPilotModes.guided(for: vehicle.vehicleType) else {
            mission.guidedGoTo(p, altitude: alt)
            return
        }
        if vehicle.customMode != g { commands.setMode(g, name: "Guided") }
        // BUG-011: send the target only once the vehicle reports GUIDED (up to 5 s on slow links), else say why not.
        waitForGuided(g, deadline: Date().addingTimeInterval(5)) { ok in
            if ok { mission.guidedGoTo(p, altitude: alt) } else { mission.banner = "Fly here cancelled: the vehicle did not switch to Guided" }
        }
    }

    private func waitForGuided(_ g: UInt32, deadline: Date, done: @escaping (Bool) -> Void) {
        if vehicle.customMode == g { return done(true) }
        if Date() > deadline { return done(false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { waitForGuided(g, deadline: deadline, done: done) }
    }

    private func zoomBy(_ delta: Double) {
        mapCommandSeq += 1
        zoomCommand = (id: mapCommandSeq, delta: delta)
    }

    private var currentMapCenter: GeoPoint? {
        if let rect = visible?.0 {
            let coord = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
            if CLLocationCoordinate2DIsValid(coord) {
                return GeoPoint(latitude: coord.latitude, longitude: coord.longitude)
            }
        }
        return vehicle.position ?? vehicle.home
    }

    private func centerHome() {
        guard let home = vehicle.home else { return }
        follow = false
        mapCommandSeq += 1
        centerTarget = (id: mapCommandSeq, point: home)
    }
}

/// Map source picker + offline maps, shared by Flight Data and Plan.
/// `toolStyle` (Fly): the prototype `.map-tool-btn` look ("Layer: Apple Sat"); Plan keeps the compact material label.
struct MapToolsMenu: View {
    @Environment(\.gcsTheme) private var theme
    @Binding var sourceRaw: String
    var visible: (MKMapRect, Int)?
    var toolStyle: Bool = false
    var minHeight: CGFloat = 38
    @ObservedObject private var offline = OfflineMapStore.shared
    @State private var showOffline = false

    private var source: TileSource { TileSource(rawValue: sourceRaw) ?? .appleHybrid }

    /// Not inside `body`: a switch with returns inside a @ViewBuilder would be parsed as view building.
    private var shortName: String {
        switch source {
        case .appleHybrid: return "Apple Sat"
        case .appleStandard: return "Apple"
        case .appleImagery: return "Apple Sat (plain)"
        case .custom: return "Custom"
        }
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Steady(key: [sourceRaw, TileSource.available.count, toolStyle, minHeight, theme.isDark]) {
                Menu {
                    Picker("Map", selection: $sourceRaw) {
                        ForEach(TileSource.available) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    Button {
                        showOffline = true
                    } label: {
                        Label("Offline maps…", systemImage: "square.and.arrow.down.on.square")
                    }
                } label: {
                    menuLabel
                }
            }
            .equatable()
            .accessibilityLabel("Map source and offline maps") // BUG-035
            .accessibilityIdentifier("map.menu") // TEST-031
            if let d = offline.progress {
                HStack {
                    ProgressView(value: Double(d.done), total: Double(max(d.total, 1))).frame(width: 120)
                    Text("\(d.done)/\(d.total)").font(.caption).monospacedDigit()
                    Button("Stop") { offline.cancel() }
                }
                .padding(8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
            }
            if let m = offline.message, !showOffline {
                Text(m).font(.caption).padding(6).frame(maxWidth: 320, alignment: .trailing)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .onTapGesture { offline.message = nil }
            }
        }
        .sheet(isPresented: $showOffline) {
            OfflineMapSheet(sourceRaw: $sourceRaw, visible: visible)
        }
    }

    @ViewBuilder
    private var menuLabel: some View {
        if toolStyle {
            // `.map-tool-btn`: 38 pt high, min width 102, radius 11 (same look as GCSMapToolStyle).
            Text("Layer: \(shortName)")
                .font(.system(size: minHeight < 36 ? 11 : 12, weight: .bold))
                .padding(.horizontal, 12)
                .frame(minWidth: 102, minHeight: minHeight)
                .foregroundColor(theme.text)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.panel))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(theme.border, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.25), radius: 10, x: 0, y: 4)
        } else {
            // Plan: same look as the NFZ and Hazards buttons beside it.
            Label("Map", systemImage: "map")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(theme.text)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .gcsPanel(radius: 10)
        }
    }
}

// MARK: - Fly overlays (prototype .top-left-badges, .fly-banner, .leak-banner)

/// `.top-left-badges`: "Apple Satellite • Z17" ("Offline Ready" only for a cached custom server), and for ArduSub "Water 14.5 °C • Depth -3.41 m".
struct FlyMapBadges: View {
    @Environment(\.gcsTheme) private var theme
    @EnvironmentObject var vehicle: VehicleModel
    @ObservedObject private var offline = OfflineMapStore.shared
    let source: TileSource
    let zoom: Int?

    private var offlineReady: Bool { source.allowsAreaDownload && !offline.areas.isEmpty }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            HStack(spacing: 8) {
                Text(source.rawValue)
                Text("\u{2022}").opacity(0.4)
                Text(zoom.map { "Z\($0)" } ?? "Z\u{2013}").monospacedDigit()
                    .foregroundColor(offlineReady ? theme.greenText : theme.muted)
                if offlineReady {
                    Text("Offline Ready").foregroundColor(theme.greenText)
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .gcsPanel(radius: 11)
            .accessibilityIdentifier("map.badge")
            if vehicle.isSub { FlySubBadge() }
        }
    }
}

/// ArduSub badge: water temperature and depth (depth follows 10 Hz data, so this is its own leaf).
private struct FlySubBadge: View {
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var fast: FastTelemetry

    var body: some View {
        let water = vehicle.waterTemperature.map { String(format: "%.1f \u{00B0}C", $0) } ?? "\u{2014}"
        Text("Water \(water) \u{2022} Depth \(String(format: "%.2f", -vehicle.depth)) m")
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .padding(.horizontal, 12).padding(.vertical, 7)
            .gcsPanel(radius: 11)
    }
}

/// Top-centre banners: `.leak-banner` (red, with Clear), the lost-link banner (only while the HUD card is collapsed,
/// because the HUD draws its own NO HEARTBEAT) and the mission/fly-here status text (`.fly-banner`, tap to dismiss).
struct FlyBanners: View {
    @Environment(\.gcsTheme) private var theme
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var mission: MissionStore
    // FA-01: must match HUDCard, or a narrow window (HUD pill by default) would show no lost-link banner at all.
    @AppStorage("fly.hudHidden") private var hudHiddenWide = false
    @AppStorage("fly.hudHiddenNarrow") private var hudHiddenNarrow = true
    @Environment(\.gcsWindow) private var window
    private var hudHidden: Bool { window.isNarrow ? hudHiddenNarrow : hudHiddenWide }

    private var linkLost: Bool { vehicle.systemID != nil && !vehicle.heartbeatAlive }

    var body: some View {
        VStack(spacing: 8) {
            if vehicle.leakDetected {
                HStack(spacing: 12) {
                    Text("LEAK DETECTED \u{2014} HULL SENSOR").font(.system(size: 12, weight: .heavy))
                    Button { vehicle.clearLeak() } label: {
                        Text("Clear").font(.system(size: 12, weight: .bold))
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.22)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("banner.leak.clear")
                }
                .foregroundColor(.white)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(GCSAccent.redDeep))
                .shadow(color: GCSAccent.redDeep.opacity(0.4), radius: 12, x: 0, y: 8)
                .accessibilityIdentifier("banner.leak")
            }
            if linkLost && hudHidden {
                Text("NO HEARTBEAT")
                    .font(.system(size: 12, weight: .heavy)).foregroundColor(theme.redText)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .gcsPanel(radius: 12)
                    .accessibilityIdentifier("banner.link.lost")
            }
            if let b = mission.banner {
                HStack(spacing: 10) {
                    Text(b).font(.system(size: 12, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                    Button { mission.banner = nil } label: { Text("\u{2715}").font(.system(size: 12, weight: .bold)) }
                        .buttonStyle(GCSButtonStyle())
                        .accessibilityLabel("Dismiss")
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .gcsPanel(radius: 12)
                .accessibilityIdentifier("fly.banner")
            }
        }
    }
}

/// Shown until dismissed after saved zones could not be read (offline sheet and Conditions page).
struct SavedZonesLostWarning: View {
    @ObservedObject private var airspace = AirspaceService.shared

    var body: some View {
        HStack(alignment: .top) {
            Label("Some saved no-fly zones could not be read; save those areas again",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundColor(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Dismiss") { airspace.dismissSavedWarning() }
                .buttonStyle(.borderless)
        }
    }
}

/// Save a circle of map tiles and its no-fly zones for use without internet.
struct OfflineMapSheet: View {
    @EnvironmentObject var vehicle: VehicleModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var offline = OfflineMapStore.shared
    @ObservedObject private var airspace = AirspaceService.shared
    @ObservedObject private var hazards = GroundHazardService.shared
    @Binding var sourceRaw: String
    var visible: (MKMapRect, Int)?

    /// Map tiles and no-fly zones saved under one name are one area.
    private struct AreaRow: Identifiable {
        let id: String
        let tiles: OfflineArea?
        let zones: SavedAirspaceArea?
        let hazards: GroundHazardArea?

        var place: (center: GeoPoint, radiusKm: Double)? {
            if let t = tiles { return (GeoPoint(latitude: t.latitude, longitude: t.longitude), t.radiusKm) }
            if let z = zones { return (GeoPoint(latitude: z.latitude, longitude: z.longitude), z.radiusKm) }
            return hazards.map { (GeoPoint(latitude: $0.latitude, longitude: $0.longitude), $0.radiusKm) }
        }
    }

    private struct EstimateInput: Equatable {
        let latitude: Double?
        let longitude: Double?
        let radiusKm: Double
        let maxZoom: Int
        let detail: Bool
    }

    private enum SaveKind { case tiles, zones, hazards }

    /// Replacing an area of the same name elsewhere, or deleting one, asks first.
    private struct Confirmation {
        enum Action {
            case save(name: String, center: CLLocationCoordinate2D, what: SaveKind)
            case delete(AreaRow)
        }
        let title: String
        let message: String
        let button: String
        let action: Action
    }

    enum Center: String, CaseIterable, Identifiable {
        case map = "Map centre", vehicle = "Drone", home = "Home"
        var id: String { rawValue }
    }

    @AppStorage("offline.radiusKm") private var radiusKm = 10.0
    @AppStorage("offline.maxZoom") private var maxZoom = 17
    @AppStorage("offline.detail") private var detail = true
    @AppStorage("offline.includeNFZ") private var includeNFZ = true
    @AppStorage("offline.includeHazards") private var includeHazards = true
    /// Recomputed only when an input changes: large areas make this expensive.
    @State private var estimate = 0
    @State private var confirm: Confirmation?
    @State private var center = Center.map
    @State private var name = ""
    @State private var confirmClear = false
    @State private var spaceUsed: Int64 = 0

    /// LIC-07: only the user's own licensed server can be saved (and only with caching confirmed).
    private var source: TileSource { .custom }
    @ObservedObject private var server = CustomTileServer.shared

    private var centerCoordinate: CLLocationCoordinate2D? {
        switch center {
        case .map:
            guard let v = visible else { return nil }
            return MKMapPoint(x: v.0.midX, y: v.0.midY).coordinate
        case .vehicle:
            return vehicle.position.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        case .home:
            return vehicle.home.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        }
    }

    private var estimateInput: EstimateInput {
        let c = centerCoordinate
        return EstimateInput(latitude: c?.latitude, longitude: c?.longitude, radiusKm: radiusKm, maxZoom: maxZoom,
                             detail: detail)
    }

    private func refreshEstimate(_ input: EstimateInput) {
        guard let lat = input.latitude, let lon = input.longitude else {
            estimate = 0
            return
        }
        estimate = OfflineMapStore.tileCount(center: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                                             radiusKm: input.radiusKm, maxZoom: input.maxZoom, detail: input.detail)
    }

    private var areaName: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { return n }
        guard let c = centerCoordinate else { return "" }
        return String(format: "%.3f, %.3f", c.latitude, c.longitude)
    }

    private var rows: [AreaRow] {
        var out = offline.areas.map { a in
            AreaRow(id: a.name, tiles: a, zones: airspace.savedAreas.first { $0.name == a.name },
                    hazards: hazards.savedAreas.first { $0.name == a.name })
        }
        for z in airspace.savedAreas where !out.contains(where: { $0.id == z.name }) {
            out.append(AreaRow(id: z.name, tiles: nil, zones: z,
                               hazards: hazards.savedAreas.first { $0.name == z.name }))
        }
        for h in hazards.savedAreas where !out.contains(where: { $0.id == h.name }) {
            out.append(AreaRow(id: h.name, tiles: nil, zones: nil, hazards: h))
        }
        return out
    }

    /// `.tiles`: the map download, plus zones and hazards if included; `.zones` and `.hazards`: only those.
    private func requestSave(_ what: SaveKind) {
        guard let c = centerCoordinate else { return }
        let n = areaName
        // Map, zones and hazards of one name can lie at different places: ask when any of them would move.
        let old: [GeoPoint] = airspace.savedAreas.filter { $0.name == n }.map { GeoPoint(latitude: $0.latitude, longitude: $0.longitude) }
            + offline.areas.filter { $0.name == n }.map { GeoPoint(latitude: $0.latitude, longitude: $0.longitude) }
            + hazards.savedAreas.filter { $0.name == n }.map { GeoPoint(latitude: $0.latitude, longitude: $0.longitude) }
        let moves = old.contains {
            AirspaceParser.distanceMeters(lat1: $0.latitude, lon1: $0.longitude, lat2: c.latitude, lon2: c.longitude) > 100
        }
        if moves {
            confirm = Confirmation(title: "Replace \(n)?",
                                   message: "An area with this name is saved at another place. It will be replaced.",
                                   button: "Replace", action: .save(name: n, center: c, what: what))
        } else {
            performSave(name: n, center: c, what: what)
        }
    }

    private func performSave(name n: String, center c: CLLocationCoordinate2D, what: SaveKind) {
        if what == .tiles {
            offline.downloadArea(name: n, center: c, radiusKm: radiusKm, maxZoom: maxZoom, detail: detail,
                                 source: source)
            sourceRaw = TileSource.custom.rawValue
        }
        let point = GeoPoint(latitude: c.latitude, longitude: c.longitude)
        let km = radiusKm
        if what == .zones || (what == .tiles && includeNFZ) {
            Task { await airspace.saveArea(name: n, center: point, radiusKm: km) }
        }
        if what == .hazards || (what == .tiles && includeHazards) {
            Task { await hazards.saveArea(name: n, center: point, radiusKm: km) }
        }
    }

    private func update(_ row: AreaRow) {
        if let t = row.tiles, source.allowsAreaDownload { offline.update(t) }
        if let z = row.zones {
            Task { await airspace.updateArea(z) }
        } else if includeNFZ, let t = row.tiles {
            let point = GeoPoint(latitude: t.latitude, longitude: t.longitude)
            Task { await airspace.saveArea(name: t.name, center: point, radiusKm: t.radiusKm) }
        }
        if row.hazards != nil || includeHazards, let place = row.place {
            Task { await hazards.saveArea(name: row.id, center: place.center, radiusKm: place.radiusKm) }
        }
    }

    private func requestDelete(_ row: AreaRow) {
        confirm = Confirmation(title: "Delete \(row.id)?",
                               message: "Its saved no-fly zones and ground hazards are removed and no longer warn.",
                               button: "Delete", action: .delete(row))
    }

    private func perform(_ request: Confirmation) {
        switch request.action {
        case .save(let n, let c, let what):
            performSave(name: n, center: c, what: what)
        case .delete(let row):
            if let t = row.tiles { offline.remove(t) }
            Task { await airspace.removeArea(named: row.id) }
            Task { await hazards.removeArea(named: row.id) }
        }
    }

    private var confirmShown: Binding<Bool> {
        Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })
    }

    var body: some View {
        NavigationStack {
            Form {
                if !source.allowsAreaDownload {
                    Section {
                        Text("Apple Maps can't be saved for offline use, so without internet the map stays blank. To save areas, set up a tile server you have a licence for, and confirm that the licence allows caching.")
                            .font(.callout)
                    }
                    CustomTileServerSection()
                } else if sourceRaw != TileSource.custom.rawValue {
                    Section {
                        Button {
                            sourceRaw = TileSource.custom.rawValue
                        } label: {
                            Label("Switch the map to your tile server", systemImage: "globe.europe.africa")
                        }
                    } footer: {
                        Text("Saved areas use your custom tile server (\(server.host)).")
                    }
                }
                Section {
                    Picker("Centre", selection: $center) {
                        ForEach(Center.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if let c = centerCoordinate {
                        Text(String(format: "%.5f, %.5f", c.latitude, c.longitude)).font(.caption).foregroundColor(.secondary)
                    } else {
                        Text(center == .map ? "Move the map first" : "Not known yet (connect to the drone)")
                            .font(.caption).foregroundColor(.orange)
                    }
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Radius")
                            Spacer()
                            Text("\(Int(radiusKm)) km").monospacedDigit()
                        }
                        Slider(value: $radiusKm, in: 1...100, step: 1)
                            .accessibilityIdentifier("offline.radius")
                    }
                    Picker("Detail", selection: $maxZoom) {
                        Text("Normal (zoom 16)").tag(16)
                        Text("High (zoom 17)").tag(17)
                        Text("Very high (zoom 18)").tag(18)
                    }
                    Toggle("Extra detail within 2 km of the centre", isOn: $detail)
                    TextField("Name (e.g. flying field)", text: $name)
                } header: {
                    Text("Area to save")
                }
                nfzSection
                hazardSection
                Section {
                    LabeledContent("Tiles", value: "\(estimate)")
                    LabeledContent("About", value: ByteCountFormatter.string(fromByteCount: Int64(estimate * OfflineMapStore.bytesPerTile), countStyle: .file))
                    if let p = offline.progress {
                        ProgressView(value: Double(p.done), total: Double(max(p.total, 1)))
                        Text("\(p.done) / \(p.total)\(p.failed > 0 ? " · \(p.failed) failed" : "")").font(.caption).monospacedDigit()
                        Button("Stop", role: .destructive) { offline.cancel() }
                    } else {
                        Button {
                            requestSave(.tiles)
                        } label: {
                            Label("Download for offline use", systemImage: "arrow.down.circle.fill")
                        }
                        .disabled(!source.allowsAreaDownload || centerCoordinate == nil || estimate == 0
                                  || estimate > OfflineMapStore.maxTiles || airspace.isAreaListLocked || hazards.isBusy)
                    }
                    if estimate > OfflineMapStore.maxTiles {
                        Text("Too many tiles to save (max \(OfflineMapStore.maxTiles)). Lower the radius or the zoom. No-fly zones can still be saved.")
                            .font(.callout).foregroundColor(.orange)
                    }
                    if let m = offline.message { Text(m).font(.callout) }
                } footer: {
                    Text("Do this at home on internet Wi-Fi, before going to the field (the ExpressLRS hotspot has no internet). Keep the app open until it finishes; the screen stays on. Already-saved tiles are skipped, so Update only fetches what's missing.")
                }
                Section("Saved areas") {
                    if airspace.isRestoring {
                        Text("Loading the saved no-fly zones...").foregroundColor(.secondary)
                    } else if rows.isEmpty {
                        Text("None yet").foregroundColor(.secondary)
                    }
                    ForEach(rows) { row in
                        areaRow(row)
                    }
                    if let m = airspace.areaMessage { Text(m).font(.callout) }
                    LabeledContent("Space used", value: ByteCountFormatter.string(fromByteCount: spaceUsed, countStyle: .file))
                    Button("Delete all offline map tiles", role: .destructive) { confirmClear = true }
                        .disabled(offline.isDownloading)
                }
            }
            .navigationTitle("Offline maps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear {
                if visible == nil { center = vehicle.position != nil ? .vehicle : .home }
                refreshEstimate(estimateInput)
                refreshSpace()
            }
            .onChange(of: estimateInput) { refreshEstimate($0) }
            .alert(confirm?.title ?? "", isPresented: confirmShown, presenting: confirm) { request in
                Button(request.button, role: .destructive) { perform(request) }
                Button("Cancel", role: .cancel) {}
            } message: { request in
                Text(request.message)
            }
            .onChange(of: offline.isDownloading) { _ in refreshSpace() }
            .confirmationDialog("Delete all offline tiles?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { offline.clearAll(source); refreshSpace() }
            } message: {
                Text("The map will need internet again until you re-download an area.")
            }
        }
    }

    private var hazardSection: some View {
        Section {
            Toggle("Include ground hazards", isOn: $includeHazards)
                .accessibilityIdentifier("offline.includeHazards")
            Button {
                requestSave(.hazards)
            } label: {
                Label(hazards.isBusy ? "Loading ground hazards..." : "Save ground hazards only",
                      systemImage: "bolt.fill")
            }
            .disabled(airspace.isRestoring || hazards.isBusy || centerCoordinate == nil)
            .accessibilityIdentifier("offline.saveHazards")
            if let m = hazards.areaMessage {
                Text(m).font(.callout).accessibilityIdentifier("offline.hazardMessage")
            }
        } header: {
            Text("Ground hazards")
        } footer: {
            Text("Power lines, railways, main roads, schools and more, up to \(Int(GroundHazardParser.maxRadiusKm)) km around the centre. \(GroundHazardService.attribution). \(GroundHazardService.disclaimer)")
        }
    }

    private var nfzSection: some View {
        Section {
            if airspace.savedZonesLost { SavedZonesLostWarning() }
            Toggle("Include no-fly zones", isOn: $includeNFZ)
                .accessibilityIdentifier("offline.includeNFZ")
            LabeledContent("Source", value: airspace.provider.rawValue)
            if airspace.provider == .faaOpenData {
                Text("FAA data covers the US only.").font(.callout).foregroundColor(.orange)
            }
            if let problem = airspace.providerProblem {
                Text("\(problem) (Setup > Conditions & NFZ)").font(.callout).foregroundColor(.orange)
            }
            Button {
                requestSave(.zones)
            } label: {
                Label(airspace.isSavingArea ? "Saving no-fly zones..." : "Save no-fly zones only",
                      systemImage: "shield.lefthalf.filled")
            }
            .disabled(airspace.isAreaListLocked || centerCoordinate == nil)
            .accessibilityIdentifier("offline.saveNFZ")
            if let m = airspace.areaMessage {
                Text(m).font(.callout).accessibilityIdentifier("offline.nfzMessage")
            }
        } header: {
            Text("No-fly zones")
        } footer: {
            Text("\(airspace.attributionText). Advisory only: verify official NOTAMs and CAA maps before flying. Saved zones older than 24 h still warn, but the area then counts as not checked.")
        }
    }

    private func areaRow(_ row: AreaRow) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(row.id)
                if let a = row.tiles {
                    Text("\(Int(a.radiusKm)) km · zoom \(a.maxZoom)\(a.detailZoom.map { "+\($0) centre" } ?? "") · \(a.tileCount) tiles · \(a.date.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundColor(.secondary)
                }
                if let z = row.zones {
                    Text("\(Int(z.radiusKm)) km · \(z.zones.count) no-fly zone(s) · \(z.record.sourceKey.components(separatedBy: "|").first ?? "") · saved \(z.record.fetchedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundColor(.secondary)
                    if let why = z.record.incompleteReason {
                        Text("Zones incomplete: \(why)").font(.caption).foregroundColor(.orange)
                    }
                    if z.isStale(now: Date()) {
                        Text("Zones STALE: more than 24 h old").font(.caption.bold()).foregroundColor(.orange)
                    }
                } else {
                    Text("No zones saved").font(.caption).foregroundColor(.orange)
                }
                if let h = row.hazards {
                    Text("\(Int(h.radiusKm)) km · \(h.hazards.count) ground hazard(s) · saved \(h.fetchedAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundColor(.secondary)
                    if let why = h.incompleteReason {
                        Text("Hazards incomplete: \(why)").font(.caption).foregroundColor(.orange)
                    }
                    if h.isStale(now: Date()) {
                        Text("Hazards more than 90 days old").font(.caption.bold()).foregroundColor(.orange)
                    }
                }
            }
            Spacer()
            Button("Update") { update(row) }
                .buttonStyle(.borderless)
                .disabled(offline.isDownloading || airspace.isAreaListLocked || hazards.isBusy
                          || (row.zones == nil && !includeNFZ && row.hazards == nil && !includeHazards
                              && !source.allowsAreaDownload))
            Button(role: .destructive) { requestDelete(row) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .disabled(offline.isDownloading || airspace.isAreaListLocked || hazards.isBusy)
                .accessibilityLabel("Delete area \(row.id)")
        }
        .swipeActions {
            Button("Remove") { requestDelete(row) }
                .tint(.red)
                .disabled(offline.isDownloading || airspace.isAreaListLocked || hazards.isBusy)
        }
    }

    private func refreshSpace() {
        let s = source
        DispatchQueue.global(qos: .utility).async {
            let bytes = TileCache.shared.size(s)
            DispatchQueue.main.async { spaceUsed = bytes }
        }
    }
}