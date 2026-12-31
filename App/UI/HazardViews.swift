// Ground hazard views shared by the Fly and Plan maps: tap details, attribution, and the caution for a mission.

import MAVLinkKit
import SwiftUI

/// What was tapped on the map, with where the data comes from.
struct HazardCard: View {
    @Environment(\.gcsTheme) private var theme
    let hazards: [GroundHazard]
    let onClose: () -> Void

    /// A road or line is many map objects; the same text is shown once.
    private var labels: [String] {
        var out: [String] = []
        for h in hazards where !out.contains(h.label) { out.append(h.label) }
        return out
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(theme.amberText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(labels.prefix(5), id: \.self) { label in
                    Text(label)
                        .font(.system(size: 13, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if labels.count > 5 {
                    Text("and \(labels.count - 5) more").font(.system(size: 12, weight: .semibold))
                }
                Text(GroundHazardService.disclaimer)
                    .font(.system(size: 11))
                    .foregroundColor(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(action: onClose) { Image(systemName: "xmark.circle.fill") }
                .accessibilityLabel("Close hazard details")
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: 340)
        .gcsPanel(radius: 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map.hazardCard")
    }
}

/// Required credit while hazards are drawn (ODbL), and why a search failed.
struct HazardAttribution: View {
    @ObservedObject private var service = GroundHazardService.shared

    var body: some View {
        if service.showOnMap {
            if let error = service.searchError {
                label(error).accessibilityIdentifier("map.hazardError")
            }
            if !service.hazards.isEmpty {
                label(GroundHazardService.attribution).accessibilityIdentifier("map.hazardAttribution")
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundColor(Color(hex: 0xCBD5E1))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(hex: 0x0A101A, opacity: 0.72)))
            .allowsHitTesting(false)
    }
}

/// Plan: what the mission passes over or close to.
struct HazardPlanWarning: Equatable {
    var message: String?
    var unchecked = false

    @MainActor
    static func evaluate(mission: [MissionItem], home: GeoPoint?) -> HazardPlanWarning {
        let service = GroundHazardService.shared
        guard service.isInUse else { return HazardPlanWarning() }
        let path = AirspaceConflicts.missionPath(items: mission, home: home)
        guard !path.isEmpty else { return HazardPlanWarning() }
        return HazardPlanWarning(
            message: GroundHazardIndex.missionSummary(service.index.passed(by: path)),
            unchecked: AirspaceConflicts.samples(along: path).contains { service.unknownReason(at: $0) != nil })
    }
}

struct HazardPlanBanner: View {
    @Environment(\.gcsTheme) private var theme
    let warning: HazardPlanWarning

    var body: some View {
        if warning.message != nil || warning.unchecked {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "bolt.fill")
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("plan.hazardWarning")
                    // The map's own credit is hidden with the layer off, but this text still comes from the data.
                    if warning.message != nil {
                        Text(GroundHazardService.attribution).font(.system(size: 9)).foregroundColor(theme.muted)
                    }
                }
            }
            .font(.system(size: 12, weight: .bold))
            .foregroundColor(theme.amberText)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: 360, alignment: .leading)
            .gcsPanel(radius: 12)
        }
    }

    private var text: String {
        [warning.message, warning.unchecked ? "Ground hazards not fully checked for this mission" : nil]
            .compactMap { $0 }.joined(separator: "\n")
    }
}

/// Setup > Conditions & NFZ: which server answers.
struct HazardSettingsCard: View {
    @Environment(\.gcsTheme) private var theme
    @ObservedObject private var service = GroundHazardService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ground Hazards").gcsCaption()
            Toggle("Show ground hazards on Fly & Plan maps", isOn: $service.showOnMap)
                .font(.system(size: 13, weight: .semibold))
                .accessibilityIdentifier("setup.hazards.show")
            Text("Power lines, substations, railways, main roads, schools, hospitals and pedestrian areas from OpenStreetMap. \(GroundHazardService.disclaimer)")
                .font(.system(size: 12))
                .foregroundColor(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            TextField("https://your-server/api/interpreter", text: $service.server)
                .textFieldStyle(.plain)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.input))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(theme.border, lineWidth: 1))
                .accessibilityLabel("Ground hazard server address")
            if !service.hasServer {
                Label("No server set: hazards cannot be loaded.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(theme.amberText)
                    .accessibilityIdentifier("setup.hazards.noServer")
            } else if service.isPublicServer {
                Label("overpass-api.de is run by volunteers for light use. For regular use enter your own or another server.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(theme.amberText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("setup.hazards.serverRules")
            }
            Text("Enter the address of an Overpass server that you run or are allowed to use, and follow its rules. Use https; http works only in your local network. The app sends it the area you look up. \(GroundHazardService.attribution)")
                .font(.system(size: 11))
                .foregroundColor(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .gcsCard()
    }
}
