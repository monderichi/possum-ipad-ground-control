// Design source: gui.md §3.4 (AutoTune banner). ArduCopter AUTOTUNE is custom mode 15; ArduPilot reports progress
// only through STATUSTEXT ("AutoTune: ..."), never as a percentage, so none is shown.
// ArduPilot rule: the tuned gains are kept only if the vehicle is landed and disarmed while still in AutoTune.

import MAVLinkKit
import SwiftUI

struct AutoTuneBanner: View {
    @EnvironmentObject var vehicle: VehicleModel
    var onOpenAutoTune: () -> Void = {}

    private var isActive: Bool {
        MAVType(rawValue: vehicle.vehicleType)?.firmware == .copter && vehicle.customMode == 15 && vehicle.heartbeatAlive
    }

    var body: some View {
        if isActive { AutoTuneBannerBody(onOpenAutoTune: onOpenAutoTune) }
    }
}

private struct AutoTuneBannerBody: View {
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var commands: CommandCenter
    @Environment(\.gcsTheme) private var theme
    let onOpenAutoTune: () -> Void
    // NT-07: was −30 s, so re-entering AutoTune within 30 s showed the previous session's "Tuning finished". The banner
    // appears with the mode change; 3 s of look-back still catches a "AutoTune: …" line sent just before the heartbeat.
    @State private var since = Date().addingTimeInterval(-3)

    private var lines: [String] {
        var out: [String] = []
        for m in vehicle.messages where m.date >= since && m.text.lowercased().contains("autotune") {
            out.append(m.text)
            if out.count == 3 { break }
        }
        return out
    }

    /// Only states ArduPilot really prints; otherwise a neutral "Tuning...".
    private var state: String {
        guard let latest = lines.first?.lowercased() else { return "Tuning…" }
        if latest.contains("success") { return "Tuning finished" }
        if latest.contains("failed") { return "Tuning failed" }
        if latest.contains("stopped") { return "Tuning stopped" }
        return "Tuning…"
    }

    // prototype `#autotune-banner`: `.panel.fly-banner` with a green border, max width 760, buttons `.btn-amber`.
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "dial.medium").foregroundColor(theme.greenText)
                Text("AutoTune: \(state)").font(.system(size: 12, weight: .bold))
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(theme.amberText)
                    Text("Land & Disarm in AUTOTUNE to save PIDs")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(theme.amberText)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(GCSAccent.amber.opacity(theme.isDark ? 0.14 : 0.12)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(theme.amberText.opacity(0.45), lineWidth: 1))
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { item in
                Text(item.element).font(.system(size: 11)).foregroundColor(theme.muted).lineLimit(2)
            }
            Text("Leaving AUTOTUNE before landing and disarming restores the old gains.")
                .font(.system(size: 10)).foregroundColor(theme.muted)
            HStack(spacing: 8) {
                Button {
                    commands.setMode(5, name: "Loiter")
                } label: {
                    Label("Switch to LOITER (Discard PIDs)", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(GCSButtonStyle(.amber))
                .disabled(!commands.isAttached)
                .accessibilityIdentifier("autotune.discard")

                Button {
                    onOpenAutoTune()
                } label: {
                    Label("AutoTune Report", systemImage: "doc.text.magnifyingglass")
                        .foregroundColor(theme.skyText)
                }
                .buttonStyle(GCSButtonStyle())
                .accessibilityIdentifier("autotune.report")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(maxWidth: 760, alignment: .leading)
        .gcsPanel(radius: 12)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(GCSAccent.green.opacity(0.55), lineWidth: 1))
        .accessibilityIdentifier("autotune.banner")
    }
}
