// Pre-flight Weather, Geomagnetic Kp & No-Fly Zone (NFZ) Airspace Check (gui.md §5.2 `conditions`).
// Uses MET Norway (CC BY 4.0) + NOAA SWPC Kp (Public Domain) + FAA Open Data (Public Domain) by default,
// with user-configurable Open-Meteo, OpenAIP, custom GeoJSON, and local GeoJSON/OpenAir providers.
// Never uses iPad GPS Location Services — queries only the selected site, search result, or vehicle/home coordinate.

import MapKit
import MAVLinkKit
import SwiftUI
import UniformTypeIdentifiers

struct SetupFlightConditionsPage: View {
    @EnvironmentObject var vehicle: VehicleModel
    @Environment(\.gcsTheme) private var theme
    @ObservedObject private var conditions = FlightConditionsService.shared
    @ObservedObject private var airspace = AirspaceService.shared
    @ObservedObject private var settings = PlannerSettings.shared

    @State private var searchQuery = ""
    @State private var isSearching = false
    @State private var searchNote: String?
    @ObservedObject private var consent = LookupConsent.shared
    /// A result of Apple's place search, only shown on an Apple map and never stored; the user picks the point there.
    @State private var foundPlace: String?
    @State private var pickRegion = MKCoordinateRegion()
    @State private var showSaveSiteField = false
    @State private var newSiteName = ""
    @State private var thresholdsExpanded = false
    @State private var showAirspaceImporter = false
    @State private var importNote: String?

    /// Point the page and verdict are about: a site chosen this session, else the vehicle, else a remembered one.
    private var verdictSite: FlightConditionsParser.VerdictSite {
        let saved = conditions.savedSites.first.map { GeoPoint(latitude: $0.latitude, longitude: $0.longitude) }
        return FlightConditionsParser.verdictSite(
            vehicle: vehicle.systemID != nil ? vehicle.position : nil,
            active: conditions.activeCoord,
            userChoseActive: conditions.userChoseSite,
            fallback: vehicle.home ?? saved
        )
    }

    private var targetCoord: GeoPoint? { verdictSite.point }

    private var targetLabel: String {
        let active = conditions.activeLabel
        switch verdictSite {
        case .chosen:
            let name = active.isEmpty ? "site" : active
            return vehicle.systemID != nil ? "Chosen site: \(name) (not the vehicle)" : name
        case .vehicle:
            return vehicle.heartbeatAlive && !vehicle.positionStale ? "Vehicle position" : "Last vehicle position"
        case .remembered:
            if conditions.activeCoord != nil && !active.isEmpty { return active }
            if vehicle.home != nil { return "Home position" }
            return conditions.savedSites.first?.name ?? "Site"
        case .unavailable:
            return "No site selected"
        }
    }

    private static let radiusChoicesKm: [Double] = [5, 15, 30, 50]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                locationCard
                TimelineView(.periodic(from: .now, by: 5)) { context in
                    verdictCard(now: context.date)
                }
                airspaceCard
                HazardSettingsCard()
                weatherProviderCard
            }
            .padding(18)
        }
        .background(theme.bg)
        .foregroundColor(theme.text)
        .onAppear {
            // `-MPSearchPlace "<text>"` (debug builds only) starts a search, to look at the question and the map without a tap.
            if let place = LaunchHook.string("MPSearchPlace"), searchQuery.isEmpty {
                searchQuery = place
                performSearch()
            }
        }
        .fileImporter(
            isPresented: $showAirspaceImporter,
            allowedContentTypes: [.json, .plainText, .data]
        ) { result in
            handleImportedAirspaceFile(result)
        }
    }

    // MARK: - 1. Location & Site Search Card

    private var locationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Location & Saved Sites")
                    .gcsCaption()
                Spacer()
                if isSearching || conditions.isLoading {
                    ProgressView()
                        .scaleEffect(0.8)
                }
            }

            HStack(spacing: 8) {
                TextField("City, airfield, or lat, lon", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.input))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(theme.border, lineWidth: 1))
                    .onSubmit { performSearch() }
                    .accessibilityIdentifier("setup.conditions.searchField")

                Button("Search") {
                    performSearch()
                }
                .buttonStyle(GCSButtonStyle(.primary))
                .disabled(isSearching || searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("Use Vehicle") {
                    useVehicleCoord()
                }
                .buttonStyle(GCSButtonStyle())
                .disabled(vehicle.position == nil && vehicle.home == nil)

                Button("Refresh") {
                    refreshActiveSite(force: true)
                }
                .buttonStyle(GCSButtonStyle())
                .disabled(conditions.isLoading || targetCoord == nil)
                .accessibilityIdentifier("setup.conditions.refresh")
            }

            if let searchNote {
                Text(searchNote)
                    .font(.system(size: 12))
                    .foregroundColor(theme.amberText)
            }

            if let foundPlace { pickMap(foundPlace) }

            if targetCoord == nil {
                Text("Search a city, airfield, or \"lat, lon\" coordinate, or connect a vehicle to check local weather and airspace.")
                    .font(.system(size: 12))
                    .foregroundColor(theme.muted)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(conditions.savedSites) { site in
                        savedSiteChip(site)
                    }

                    if !showSaveSiteField {
                        Button {
                            newSiteName = targetLabel
                            showSaveSiteField = true
                        } label: {
                            Label("Save Site", systemImage: "plus")
                        }
                        .buttonStyle(GCSButtonStyle())
                        .disabled(targetCoord == nil)
                    }
                }
                .padding(.vertical, 2)
            }

            if showSaveSiteField {
                HStack(spacing: 8) {
                    TextField("Flying site name", text: $newSiteName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.input))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(theme.border, lineWidth: 1))
                    Button("Save") {
                        saveCurrentSite()
                    }
                    .buttonStyle(GCSButtonStyle(.primary))
                    .disabled(targetCoord == nil || newSiteName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Cancel") {
                        showSaveSiteField = false
                        newSiteName = ""
                    }
                    .buttonStyle(GCSButtonStyle())
                }
            }
        }
        .padding(14)
        .gcsCard()
    }

    private func pickMap(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(name): move the map until the cross is on your flying place.")
                .font(.system(size: 12, weight: .semibold))
            Map(coordinateRegion: $pickRegion)
                .frame(height: 240)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(Image(systemName: "plus").font(.system(size: 26, weight: .bold)).foregroundColor(.red).allowsHitTesting(false))
                .accessibilityIdentifier("setup.conditions.pickMap")
            HStack(spacing: 8) {
                Button("Use this point") { usePickedPoint() }
                    .buttonStyle(GCSButtonStyle(.primary))
                    .accessibilityIdentifier("setup.conditions.pick")
                Button("Cancel") { foundPlace = nil }
                    .buttonStyle(GCSButtonStyle())
            }
        }
    }

    private func savedSiteChip(_ site: FlyingSite) -> some View {
        let isActive = conditions.activeCoord.map {
            abs($0.latitude - site.latitude) < 0.0005 && abs($0.longitude - site.longitude) < 0.0005
        } ?? false

        return HStack(spacing: 4) {
            Button {
                searchNote = nil
                conditions.userChoseSite = true
                Task {
                    await conditions.refresh(lat: site.latitude, lon: site.longitude, label: site.name)
                    if airspace.providerProblem == nil {
                        await airspace.search(
                            center: GeoPoint(latitude: site.latitude, longitude: site.longitude),
                            label: site.name
                        )
                    }
                }
            } label: {
                Text(site.name)
                    .font(.system(size: 12, weight: isActive ? .bold : .semibold))
                    .foregroundColor(isActive ? theme.skyText : theme.text)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                conditions.deleteSite(id: site.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(theme.muted)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete \(site.name)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(isActive ? GCSAccent.sky.opacity(0.18) : theme.chip))
        .overlay(Capsule().stroke(isActive ? GCSAccent.sky : theme.border, lineWidth: 1))
    }

    // MARK: - 2. GO / CAUTION / NO-GO Verdict Card

    private func verdictCard(now: Date) -> some View {
        let coord = targetCoord
        let containing = coord.map { airspace.zonesContaining($0) } ?? []
        let restrictedCount = containing.filter { $0.severity == .red }.count
        let cautionCount = containing.filter { $0.severity == .amber }.count
        let evaluation = conditions.evaluation(
            restrictedAirspaceCount: restrictedCount,
            cautionAirspaceCount: cautionCount,
            airspace: airspace.coverage(at: coord, now: now),
            site: coord,
            now: now
        )
        let verdictInk = verdictTextColor(evaluation.verdict)
        let verdictAccent = verdictAccentColor(evaluation.verdict)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Text(evaluation.verdict.rawValue)
                    .font(.system(size: 20, weight: .heavy))
                    .foregroundColor(verdictInk)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(verdictAccent.opacity(0.16)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(verdictAccent.opacity(0.55), lineWidth: 1.5))
                    .accessibilityIdentifier("setup.conditions.verdict")

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(targetLabel)
                            .font(.system(size: 15, weight: .bold))
                        if conditions.isUsingCache, let w = conditions.weather {
                            Text("Cached · \(w.fetchedAt.formatted(.relative(presentation: .named)))")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(theme.amberText)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(GCSAccent.amber.opacity(0.16)))
                        }
                    }
                    if let c = coord {
                        Text(String(format: "%.4f, %.4f", c.latitude, c.longitude))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(theme.muted)
                    }
                }
                Spacer()
            }

            if let err = conditions.errorMessage {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.amberText)
            }

            Text(weatherStatusText)
                .font(.system(size: 11))
                .foregroundColor(theme.muted)
                .accessibilityIdentifier("setup.conditions.dataStatus")

            if evaluation.reasons.isEmpty {
                Label("Wind, Kp & loaded airspace within thresholds", systemImage: "checkmark.shield.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.greenText)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(evaluation.reasons, id: \.self) { reason in
                        HStack(alignment: .top, spacing: 6) {
                            Text("•")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(verdictInk)
                            Text(reason)
                                .font(.system(size: 13))
                                .foregroundColor(theme.text)
                        }
                    }
                }
            }

            Text("Not checked: temporary flight restrictions (TFR / NOTAM), visibility and local rules.")
                .font(.system(size: 11))
                .foregroundColor(theme.muted)

            metricGrid

            DisclosureGroup("Alert Thresholds (Flight Check)", isExpanded: $thresholdsExpanded) {
                VStack(spacing: 10) {
                    thresholdRow(
                        title: "Wind caution (km/h)",
                        value: $conditions.thresholds.windCautionKmh,
                        range: 5...100,
                        step: 1,
                        digits: 0
                    )
                    thresholdRow(
                        title: "Wind NO-GO (km/h)",
                        value: $conditions.thresholds.windNoGoKmh,
                        range: 10...120,
                        step: 1,
                        digits: 0
                    )
                    thresholdRow(
                        title: "Kp caution",
                        value: $conditions.thresholds.kpCaution,
                        range: 1...9,
                        step: 0.5,
                        digits: 1
                    )
                    thresholdRow(
                        title: "Kp NO-GO",
                        value: $conditions.thresholds.kpNoGo,
                        range: 1...9,
                        step: 0.5,
                        digits: 1
                    )
                    thresholdRow(
                        title: "Rain NO-GO (%)",
                        value: $conditions.thresholds.rainNoGoPct,
                        range: 0...100,
                        step: 5,
                        digits: 0
                    )
                }
                .padding(.top, 8)
            }
            .font(.system(size: 13, weight: .semibold))
        }
        .padding(14)
        .gcsCard()
    }

    private var weatherStatusText: String {
        if conditions.isLoading { return "Weather loading…" }
        guard let w = conditions.weather else {
            if let err = conditions.errorMessage { return "Weather unavailable: \(err)" }
            return "Weather not loaded"
        }
        let fetched = w.fetchedAt.formatted(date: .abbreviated, time: .shortened)
        let kp = conditions.kp.map { "Kp observed \($0.observedTimeTag.prefix(16)) UTC" } ?? "Kp unavailable"
        return "Weather fetched \(fetched) · \(kp)"
    }

    private var metricGrid: some View {
        let w = conditions.weather
        let estSuffix = (w?.upperWindEstimated == true) ? " (est.)" : ""
        let wind10Text = w.map { settings.speed($0.wind10mKmh / 3.6) } ?? "—"
        let wind80Text = w.map { settings.speed($0.wind80mKmh / 3.6) } ?? "—"
        let wind120Text = w.map { settings.speed($0.wind120mKmh / 3.6) } ?? "—"
        let gustDirText: String = {
            guard let w else { return "—" }
            let gust = w.gustKmh.map { settings.speed($0 / 3.6) } ?? "—"
            let dir = w.windDirectionDeg.flatMap { d -> String? in
                guard let deg = finiteInt(Float(d)) else { return nil }
                return "\(deg)°"
            } ?? "—"
            return "\(gust) / \(dir)"
        }()
        let tempRainText: String = {
            guard let w else { return "—" }
            let temp = w.temperatureC.flatMap { $0.isFinite ? String(format: "%.1f °C", $0) : nil } ?? "—"
            let rain = w.rainProbabilityPct.flatMap { $0.isFinite ? String(format: "%.0f%%", $0) : nil }
                ?? w.precipMm1h.flatMap { $0.isFinite ? String(format: "%.1f mm", $0) : nil }
                ?? "—"
            return "\(temp) / \(rain)"
        }()
        let kpText = conditions.kp.map { String(format: "Kp %.1f", $0.kpIndex) } ?? "—"

        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10),
        ]

        return LazyVGrid(columns: columns, spacing: 10) {
            metricTile(title: "Wind 10m", value: wind10Text, tint: windTint(w?.wind10mKmh))
            metricTile(title: "Wind 80m\(estSuffix)", value: wind80Text, tint: windTint(w?.wind80mKmh))
            metricTile(title: "Wind 120m\(estSuffix)", value: wind120Text, tint: windTint(w?.wind120mKmh))
            metricTile(title: "Gusts / Dir", value: gustDirText, tint: theme.text)
            metricTile(title: "Temp / Rain", value: tempRainText, tint: theme.text)
            metricTile(title: "NOAA Kp Index", value: kpText, tint: kpTint(conditions.kp?.kpIndex))
        }
    }

    private func metricTile(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(theme.muted)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 15, weight: .heavy, design: .monospaced))
                .foregroundColor(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.panelSolid))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(theme.border, lineWidth: 1))
    }

    private func thresholdRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        digits: Int
    ) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(theme.text)
            Spacer()
            DecimalField(title, value: value, maxFractionDigits: digits)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .frame(width: 64)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(theme.input))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(theme.border, lineWidth: 1))
            Stepper("", value: value, in: range, step: step)
                .labelsHidden()
        }
    }

    // MARK: - 3. No-Fly Zones (NFZ) & Airspace Search Card

    private var airspaceCard: some View {
        let coord = targetCoord
        let containingIds = Set((coord.map { airspace.zonesContaining($0) } ?? []).map(\.id))
        let redCount = airspace.zones.filter { $0.severity == .red }.count
        let amberCount = airspace.zones.filter { $0.severity == .amber }.count
        let yellowCount = airspace.zones.filter { $0.severity == .yellow }.count

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("No-Fly Zones (NFZ) & Airspace")
                    .gcsCaption()
                Spacer()
                if airspace.isLoading {
                    ProgressView().scaleEffect(0.8)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Toggle("Show NFZ overlays on Fly & Plan maps", isOn: $airspace.showOnMap)
                    .font(.system(size: 13, weight: .semibold))

                if airspace.provider == .faaOpenData {
                    Text("Default source (FAA) covers US airspace only.")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(theme.muted)
                }
            }

            HStack(spacing: 10) {
                LabeledContent("Search radius") {
                    Steady(key: [airspace.radiusKm]) {
                        Picker("Search radius", selection: $airspace.radiusKm) {
                            ForEach(Self.radiusChoicesKm, id: \.self) { km in
                                Text("\(finiteInt(Float(km)) ?? 15) km").tag(km)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                    .equatable()
                }
                .font(.system(size: 13))

                Spacer()

                Button("Search NFZ here") {
                    guard let c = targetCoord ?? (airspace.provider == .localFile ? GeoPoint(latitude: 0, longitude: 0) : nil) else { return }
                    let lbl = targetCoord != nil ? targetLabel : airspace.selectedLocalFileName
                    Task { await airspace.search(center: c, label: lbl) }
                }
                .buttonStyle(GCSButtonStyle(.primary))
                .disabled(airspace.isLoading || airspace.providerProblem != nil || (targetCoord == nil && airspace.provider != .localFile))

                Button("Clear") {
                    airspace.clearZones()
                }
                .buttonStyle(GCSButtonStyle())
                .disabled(!airspace.hasLiveResult)
            }

            VStack(alignment: .leading, spacing: 10) {
                airspaceStatusLine

                if airspace.savedZonesLost { SavedZonesLostWarning() }

                if !airspace.savedAreas.isEmpty {
                    Text("Clear keeps the zones saved with offline areas; delete those in Map > Offline maps.")
                        .font(.system(size: 11))
                        .foregroundColor(theme.muted)
                }

                HStack(spacing: 10) {
                    Text("Loaded · Red: \(redCount) · Amber: \(amberCount) · Yellow: \(yellowCount)")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundColor(theme.text)
                    if airspace.isUsingCache {
                        Text("Cached")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(theme.amberText)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(GCSAccent.amber.opacity(0.16)))
                    }
                    if let updated = airspace.lastUpdated {
                        Text(updated.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 11))
                            .foregroundColor(theme.muted)
                    }
                    Spacer()
                }
            }

            if let err = airspace.errorMessage {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.amberText)
            }

            Text("Advisory only — verify official local NOTAMs / CAA airspace maps before flying.")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(theme.amberText)

            if !airspace.zones.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(airspace.zones.prefix(40))) { zone in
                        airspaceZoneRow(zone, atSite: containingIds.contains(zone.id))
                    }
                    if airspace.zones.count > 40 {
                        Text("Showing first 40 of \(airspace.zones.count) zones.")
                            .font(.system(size: 11))
                            .foregroundColor(theme.muted)
                    }
                }
            }

            Divider().overlay(theme.border)

            LabeledContent("Airspace provider") {
                Steady(key: [airspace.provider]) {
                    Picker("Airspace provider", selection: $airspace.provider) {
                        Text("US FAA Open Data (Free)").tag(AirspaceProvider.faaOpenData)
                        Text("OpenAIP (API Key)").tag(AirspaceProvider.openAIP)
                        Text("Custom GeoJSON Endpoint").tag(AirspaceProvider.customGeoJSON)
                        Text("Local GeoJSON / OpenAir File").tag(AirspaceProvider.localFile)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                .equatable()
                .accessibilityIdentifier("setup.conditions.nfzProvider")
            }
            .font(.system(size: 13, weight: .semibold))

            airspaceProviderDetails

            if let problem = airspace.providerProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.amberText)
            }
        }
        .padding(14)
        .gcsCard()
    }

    private var airspaceStatusLine: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let coverage = airspace.coverage(at: targetCoord, now: context.date)
            Text(coverage.statusText(zoneCount: airspace.zones.count))
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(coverage.unknownReason == nil ? theme.text : theme.amberText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("setup.conditions.airspaceStatus")
        }
    }

    private func airspaceZoneRow(_ zone: AirspaceZone, atSite: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Circle()
                .fill(severityColor(zone.severity))
                .frame(width: 9, height: 9)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(zone.name)
                        .font(.system(size: 12, weight: .bold))
                        .lineLimit(1)
                    if atSite {
                        Text("AT SITE")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(severityColor(zone.severity)))
                    }
                }
                Text("\(zone.category) · \(zoneAltitudeLimits(zone))")
                    .font(.system(size: 11))
                    .foregroundColor(theme.muted)
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(atSite ? severityColor(zone.severity).opacity(0.12) : theme.panelSolid)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(atSite ? severityColor(zone.severity).opacity(0.55) : theme.border, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var airspaceProviderDetails: some View {
        switch airspace.provider {
        case .faaOpenData:
            Text("Class and special use airspace of the USA from FAA Open Data (public domain). No key needed. The app sends the area you look up to FAA data servers run by Esri (USA).")
                .font(.system(size: 12))
                .foregroundColor(theme.muted)

        case .openAIP:
            VStack(alignment: .leading, spacing: 8) {
                SecureField("Your OpenAIP API key (x-openaip-api-key)", text: $airspace.openAIPKey)
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.input))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(theme.border, lineWidth: 1))

                Toggle("I confirm my use complies with OpenAIP license terms", isOn: $airspace.openAIPTermsAccepted)
                    .font(.system(size: 12))

                Text("The app loads the airspace of the country (or countries) around the place and keeps the zones near it. Close to a border, a neighbouring country can still be missed. OpenAIP data is licensed CC BY-NC 4.0: if you fly commercially, check with openaip.net first.")
                    .font(.system(size: 11))
                    .foregroundColor(theme.muted)
            }

        case .customGeoJSON:
            VStack(alignment: .leading, spacing: 8) {
                TextField(
                    "https://api.example.com/airspace?bbox={minLon},{minLat},{maxLon},{maxLat}&key={key}",
                    text: $airspace.customURLTemplate
                )
                .textFieldStyle(.plain)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.input))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(theme.border, lineWidth: 1))

                SecureField("API key (optional, replaces {key})", text: $airspace.customApiKey)
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.input))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(theme.border, lineWidth: 1))

                TextField("Attribution (e.g. Airspace © Provider)", text: $airspace.customAttribution)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.input))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(theme.border, lineWidth: 1))

                Text("Supports placeholders: {minLon} {minLat} {maxLon} {maxLat} {lat} {lon} {key}.")
                    .font(.system(size: 11))
                    .foregroundColor(theme.muted)
            }

        case .localFile:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Button("Import GeoJSON / OpenAir (.txt)...") {
                        showAirspaceImporter = true
                    }
                    .buttonStyle(GCSButtonStyle())
                    .disabled(airspace.isImporting)

                    let files = DocumentsStore.shared.airspaceFiles()
                    if !files.isEmpty {
                        LabeledContent("Saved file") {
                            Steady(key: [airspace.selectedLocalFileName, files]) {
                                Picker("Saved airspace file", selection: $airspace.selectedLocalFileName) {
                                    Text("Select…").tag("")
                                    ForEach(files, id: \.lastPathComponent) { url in
                                        Text(url.lastPathComponent).tag(url.lastPathComponent)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                            }
                            .equatable()
                        }
                        .font(.system(size: 12))
                    }
                }
                if let importNote {
                    Text(importNote)
                        .font(.system(size: 12))
                        .foregroundColor(theme.muted)
                }
            }
        }
    }

    // MARK: - 4. Weather Provider Card

    private var weatherProviderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Weather & Space Weather Provider")
                .gcsCaption()

            LabeledContent("Weather provider") {
                Steady(key: [conditions.provider]) {
                    Picker("Weather provider", selection: $conditions.provider) {
                        Text("MET Norway + NOAA SWPC (Free)").tag(WeatherProvider.metNorway)
                        Text("Custom Open-Meteo Endpoint").tag(WeatherProvider.customOpenMeteo)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                .equatable()
                .accessibilityIdentifier("setup.conditions.weatherProvider")
            }
            .font(.system(size: 13, weight: .semibold))

            switch conditions.provider {
            case .metNorway:
                Text("MET Norway Locationforecast 2.0 (CC BY 4.0) and the planetary Kp index of NOAA SWPC (public domain). No key needed. The app sends the place you look up, or the vehicle's position, rounded to about 1 km, to MET Norway, which keeps it with your IP address in its logs. Wind at 80 m and 120 m is the app's own estimate.")
                    .font(.system(size: 12))
                    .foregroundColor(theme.muted)

            case .customOpenMeteo:
                VStack(alignment: .leading, spacing: 8) {
                    TextField(
                        "https://your-host/v1/forecast?latitude={lat}&longitude={lon}&current=temperature_2m,wind_speed_10m,wind_direction_10m,wind_gusts_10m,precipitation,weather_code&hourly=wind_speed_80m,wind_speed_120m,precipitation_probability",
                        text: $conditions.customBaseURL
                    )
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.input))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(theme.border, lineWidth: 1))

                    SecureField("API key (optional, replaces {key})", text: $conditions.customApiKey)
                        .textFieldStyle(.plain)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.input))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(theme.border, lineWidth: 1))

                    TextField("Attribution (e.g. Weather © Open-Meteo)", text: $conditions.customAttribution)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.input))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(theme.border, lineWidth: 1))

                    Text("Note: Open-Meteo's hosted free API endpoint is for non-commercial use only. Use a paid Open-Meteo commercial plan or your own self-hosted Open-Meteo server for commercial operations.")
                        .font(.system(size: 11))
                        .foregroundColor(theme.muted)

                    if let problem = conditions.customProviderProblem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(theme.amberText)
                    }
                }
            }

            Toggle("Allow online lookups", isOn: $consent.granted)
                .font(.system(size: 13, weight: .semibold))
                .accessibilityIdentifier("setup.conditions.lookups")
            Text(LookupConsent.explanation)
                .font(.system(size: 11))
                .foregroundColor(theme.muted)
                .fixedSize(horizontal: false, vertical: true)

            Divider().overlay(theme.border)

            VStack(alignment: .leading, spacing: 3) {
                Text("Attribution: \(conditions.attributionText)")
                Text(airspace.attributionText)
            }
            .font(.system(size: 11))
            .foregroundColor(theme.muted)
        }
        .padding(14)
        .gcsCard()
    }

    // MARK: - Actions & Helpers

    private func performSearch() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        searchNote = nil
        foundPlace = nil
        isSearching = true
        Task {
            let found = await conditions.searchPlace(q)
            await MainActor.run { isSearching = false }
            guard let found else {
                await MainActor.run {
                    searchNote = consent.granted ? "No location found for \"\(q)\"." : LookupConsent.refused
                }
                return
            }
            if found.fromApple {
                pickRegion = MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: found.point.latitude, longitude: found.point.longitude),
                    latitudinalMeters: 4000, longitudinalMeters: 4000)
                foundPlace = found.name
            } else {
                await use(found.point, label: found.name)
            }
        }
    }

    private func usePickedPoint() {
        let c = pickRegion.center
        foundPlace = nil
        guard CLLocationCoordinate2DIsValid(c) else { return }
        Task {
            await use(GeoPoint(latitude: c.latitude, longitude: c.longitude), label: String(format: "%.4f, %.4f", c.latitude, c.longitude))
        }
    }

    private func use(_ point: GeoPoint, label: String) async {
        conditions.userChoseSite = true
        await conditions.refresh(lat: point.latitude, lon: point.longitude, label: label)
        if airspace.providerProblem == nil {
            await airspace.search(center: point, label: label)
        }
    }

    private func useVehicleCoord() {
        guard let coord = vehicle.position ?? vehicle.home else { return }
        let label = vehicle.position != nil ? "Vehicle position" : "Home position"
        searchNote = nil
        conditions.userChoseSite = false
        Task {
            await conditions.refresh(lat: coord.latitude, lon: coord.longitude, label: label)
            if airspace.providerProblem == nil {
                await airspace.search(center: coord, label: label)
            }
        }
    }

    private func refreshActiveSite(force: Bool) {
        guard let coord = targetCoord else { return }
        let label = targetLabel
        searchNote = nil
        Task {
            await conditions.refresh(lat: coord.latitude, lon: coord.longitude, label: label, force: force)
            if airspace.providerProblem == nil {
                await airspace.search(center: coord, label: label)
            }
        }
    }

    private func saveCurrentSite() {
        guard let coord = targetCoord else { return }
        let trimmed = newSiteName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        conditions.saveSite(name: trimmed, lat: coord.latitude, lon: coord.longitude)
        showSaveSiteField = false
        newSiteName = ""
    }

    private func handleImportedAirspaceFile(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            importNote = "Reading \(url.lastPathComponent)..."
            Task {
                do {
                    try await airspace.importFile(from: url)
                    importNote = "Imported \(url.lastPathComponent)."
                } catch {
                    importNote = "Import failed: \(error.localizedDescription)"
                }
            }
        case .failure(let error):
            importNote = "Import cancelled or failed: \(error.localizedDescription)"
        }
    }

    private func verdictTextColor(_ verdict: FlightVerdict) -> Color {
        switch verdict {
        case .go: return theme.greenText
        case .caution: return theme.amberText
        case .noGo: return theme.redText
        case .unknown: return theme.muted
        }
    }

    private func verdictAccentColor(_ verdict: FlightVerdict) -> Color {
        switch verdict {
        case .go: return GCSAccent.green
        case .caution: return GCSAccent.amber
        case .noGo: return GCSAccent.red
        case .unknown: return theme.muted
        }
    }

    private func windTint(_ windKmh: Double?) -> Color {
        guard let w = windKmh, w.isFinite else { return theme.muted }
        if w >= conditions.thresholds.windNoGoKmh { return theme.redText }
        if w >= conditions.thresholds.windCautionKmh { return theme.amberText }
        return theme.greenText
    }

    private func kpTint(_ kp: Double?) -> Color {
        guard let k = kp, k.isFinite else { return theme.muted }
        if k >= conditions.thresholds.kpNoGo { return theme.redText }
        if k >= conditions.thresholds.kpCaution { return theme.amberText }
        return theme.greenText
    }

    private func severityColor(_ severity: AirspaceSeverity) -> Color {
        switch severity {
        case .red: return GCSAccent.red
        case .amber: return GCSAccent.amber
        case .yellow: return Color(hex: 0xEAB308)
        case .green: return GCSAccent.green
        }
    }

    private func zoneAltitudeLimits(_ zone: AirspaceZone) -> String {
        let floor = (zone.lowerLimit?.isEmpty == false) ? (zone.lowerLimit ?? "SFC") : "SFC"
        let ceiling = (zone.upperLimit?.isEmpty == false) ? (zone.upperLimit ?? "UNL") : "UNL"
        return "\(floor) – \(ceiling)"
    }
}
