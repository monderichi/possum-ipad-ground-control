// LIC-03: parameter descriptions are downloaded on request (App/Vehicle/ParamDocs.swift), never bundled.
// A strip for the Parameters screen, a section for Planner settings, and the attribution line shown wherever the
// downloaded descriptions appear.

import SwiftUI

/// "Descriptions © ArduPilot contributors, GPLv3, downloaded from autotest.ardupilot.org"
struct ParamDocsAttribution: View {
    var body: some View {
        Text(ParamDocsSource.attribution)
            .font(.caption2)
            .foregroundColor(.secondary)
            .accessibilityIdentifier("paramdocs.attribution")
    }
}

/// Parameters screen: offers the download when the connected firmware has no descriptions yet, otherwise shows
/// the attribution.
struct ParamDocsBar: View {
    let firmware: String?
    let hasDescriptions: Bool
    @ObservedObject private var docs = ParamDocsStore.shared

    var body: some View {
        if let firmware {
            HStack(spacing: 10) {
                if hasDescriptions {
                    Image(systemName: "text.book.closed").foregroundColor(.secondary)
                    ParamDocsAttribution()
                    Spacer()
                } else {
                    Image(systemName: "info.circle").foregroundColor(GCSAccent.sky)
                    Text("No parameter descriptions on this iPad: names and values only.")
                        .font(.callout)
                    Spacer()
                    if docs.downloading.contains(firmware) {
                        ProgressView().scaleEffect(0.8)
                    } else {
                        Button("Download parameter descriptions (from ArduPilot)") { docs.download(firmware) }
                            .buttonStyle(GCSButtonStyle(.primary))
                            .accessibilityIdentifier("paramdocs.download")
                    }
                }
                if let s = docs.status[firmware], !hasDescriptions || docs.downloading.contains(firmware) {
                    Text(s).font(.caption).foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 6)
        }
    }
}

/// Planner settings: download, update or remove the descriptions per firmware.
struct ParamDocsSettingsSection: View {
    @ObservedObject private var docs = ParamDocsStore.shared

    private static let names = ["ArduCopter": "Copter", "ArduPlane": "Plane", "ArduRover": "Rover / Boat",
                                "ArduSub": "Sub", "AntennaTracker": "Antenna tracker"]

    var body: some View {
        Section {
            ForEach(ParamDocsStore.firmwares, id: \.self) { fw in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.names[fw] ?? fw)
                        Text(detail(fw)).font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    if docs.downloading.contains(fw) {
                        ProgressView()
                    } else {
                        Button(docs.isDownloaded(fw) ? "Update" : "Download") { docs.download(fw) }
                        if docs.isDownloaded(fw) {
                            Button("Remove", role: .destructive) { docs.remove(fw) }
                        }
                    }
                }
                .buttonStyle(.borderless)
                .id("\(fw)-\(docs.revision)")
            }
        } header: {
            Text("Download parameter descriptions (from ArduPilot)")
        } footer: {
            Text("Parameter descriptions, ranges and option lists are not included in the app. They are downloaded only when you ask, from ArduPilot's public parameter documentation (latest release), and kept on this iPad. Without them the app shows parameter names and values only. \(ParamDocsSource.attribution).")
        }
    }

    private func detail(_ fw: String) -> String {
        if let s = docs.status[fw], docs.downloading.contains(fw) || s.hasPrefix("Download failed") { return s }
        guard docs.isDownloaded(fw) else { return "Not downloaded" }
        if let d = docs.downloadedDate(fw) {
            return "Downloaded \(d.formatted(date: .abbreviated, time: .shortened))"
        }
        return "Downloaded"
    }
}
