// The Fly screen's flight-display card, its collapsed form and the live data for the display. Clean-room implementation from docs/cleanroom/Screen-HUDCard.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

/// Observes no telemetry (BUG-037): every live value is read in a small leaf view.
struct HUDCard: View {
    @Environment(\.gcsTheme) private var theme
    @Environment(\.gcsWindow) private var window
    // FA-01: FlyScreen and FlightMapView read the same keys and defaults, among others for the lost-link banner.
    @AppStorage("fly.hudHidden") private var hiddenWide = false
    @AppStorage("fly.hudHiddenNarrow") private var hiddenNarrow = true

    private var hidden: Bool { window.isNarrow ? hiddenNarrow : hiddenWide }

    private func setHidden(_ value: Bool) {
        if window.isNarrow { hiddenNarrow = value } else { hiddenWide = value }
    }

    var body: some View {
        // Removing CameraHUD stops the video stream, so it exists only while the card is open.
        if hidden {
            collapsed
        } else {
            open
        }
    }

    private var open: some View {
        VStack(spacing: 0) {
            header
            // The same place in the stack in short and normal windows, so a resize does not restart the stream.
            CameraHUD()
                .frame(width: 348, height: window.isShort ? 150 : 206)
            if !window.isShort {
                HUDTileGrid()
            }
        }
        .frame(width: 348)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .gcsPanel()
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Primary flight display").gcsCaption()
                HUDIdentity()
            }
            Spacer(minLength: 0)
            Button { setHidden(true) } label: { Text("Hide") }
                .buttonStyle(GCSButtonStyle())
                .accessibilityIdentifier("hud.hide")
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
    }

    private var collapsed: some View {
        VStack(alignment: .leading, spacing: 3) {
            HUDIdentity().padding(.horizontal, 4)
            Button { setHidden(false) } label: {
                HUDSummary()
                    .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.card))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(theme.border, lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Expand flight display")
            .accessibilityIdentifier("hud.pill")
        }
        .padding(6)
        .frame(width: FlyMetrics.hudPillWidth)
        .gcsPanel(radius: 14)
    }
}

/// Which vehicle is connected. Plain text outside any button; the UI tests wait for it.
private struct HUDIdentity: View {
    @Environment(\.gcsTheme) private var theme
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var link: LinkManager

    private var line: String {
        if vehicle.heartbeatAlive, let system = vehicle.systemID {
            return "\(vehicle.vehicleTypeName) \u{00B7} sys \(system)"
        }
        return link.state.isActive ? "Waiting for heartbeat\u{2026}" : ""
    }

    var body: some View {
        Text(verbatim: line)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(theme.text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(height: 16) // also when blank, so the button below stays put
    }
}

/// The text of the collapsed button.
private struct HUDSummary: View {
    @Environment(\.gcsTheme) private var theme
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var fast: FastTelemetry

    private var height: String {
        let value = vehicle.isSub ? -vehicle.depth : fast.relativeAltitude
        return "\(vehicle.isSub ? "DEPTH" : "ALT") \(TelemetryText.number(value, decimals: 1))"
    }

    private var speed: String { "GS \(TelemetryText.number(fast.groundspeed, decimals: 1))" }

    private var course: String {
        guard fast.heading.isFinite else { return "HDG \u{2014}" }
        var h = fast.heading.truncatingRemainder(dividingBy: 360)
        if h < 0 { h += 360 }
        return String(format: "HDG %03d", Int(h.rounded()) % 360)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row([height, speed, course])
            row([height, speed])
        }
        .font(.system(size: 12, weight: .bold).monospacedDigit())
        .foregroundColor(theme.text)
        .padding(.horizontal, 6)
    }

    private func row(_ parts: [String]) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.up").foregroundColor(theme.skyText)
            ForEach(parts, id: \.self) { Text(verbatim: $0).lineLimit(1) }
        }
    }
}

private struct HUDTileGrid: View {
    @ObservedObject private var tiles = QuickTileStore.shared
    @EnvironmentObject private var vehicle: VehicleModel

    var body: some View {
        let ids = tiles.ids(isSub: vehicle.isSub)
        VStack(spacing: 6) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { column in
                        let index = row * 3 + column
                        QuickTile(index: index, ids: ids, large: false)
                            .accessibilityIdentifier("hud.tile.\(index)")
                    }
                }
            }
        }
        .padding(8)
    }
}

/// Binds live data to `HUDView`; `CameraHUD` puts the camera picture behind it. Sends nothing to the vehicle.
struct HUDCardBody: View {
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var fast: FastTelemetry
    var overVideo = false

    /// BUG-001: once a vehicle was seen, a lost heartbeat is shown whatever the transport says.
    private var alive: Bool { vehicle.heartbeatAlive || vehicle.systemID == nil }

    var body: some View {
        HUDView(roll: fast.roll, pitch: fast.pitch, heading: fast.heading, airspeed: fast.airspeed,
                groundspeed: fast.groundspeed, altitude: fast.relativeAltitude, climbRate: fast.climbRate,
                armed: vehicle.armed, mode: vehicle.modeName, linkAlive: alive,
                attitudeStale: vehicle.attitudeStale, isSub: vehicle.isSub, depth: vehicle.depth,
                leakDetected: vehicle.leakDetected, warning: vehicle.warning, warningCritical: vehicle.warningCritical,
                vehicleSeen: vehicle.systemID != nil, cornerRadius: 0, overVideo: overVideo)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Primary flight display")
            .accessibilityValue(spoken)
    }

    private var spoken: String {
        // BUG-003: never an Int from a raw Double.
        func whole(_ v: Double) -> String { TelemetryText.number(v, decimals: 0) }
        var heading = "\u{2014}"
        if fast.heading.isFinite {
            var h = fast.heading.truncatingRemainder(dividingBy: 360)
            if h < 0 { h += 360 }
            heading = String(Int(h.rounded()) % 360)
        }
        let height = vehicle.isSub
            ? "depth \(TelemetryText.number(vehicle.depth, decimals: 1)) metres"
            : "altitude \(TelemetryText.number(fast.relativeAltitude, decimals: 1)) metres"
        let state = vehicle.systemID == nil ? "no vehicle"
            : "\(vehicle.armed ? "armed" : "disarmed"), mode \(vehicle.modeName)\(alive ? "" : ", no heartbeat")"
        return "Pitch \(whole(fast.pitch)), roll \(whole(fast.roll)), heading \(heading), \(height), "
            + "ground speed \(TelemetryText.number(fast.groundspeed, decimals: 1)), \(state)"
    }
}
