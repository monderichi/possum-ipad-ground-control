// The top bar's status: link, Novice badge, mode and its grid, arm, pre-arm, GPS and battery. Clean-room implementation from docs/cleanroom/Screen-RootView.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

extension VehicleModel {
    /// BUG-001, BUG-012: the bar shows values only for a vehicle that is heard now, never old ones.
    var topBarLive: Bool { systemID != nil && heartbeatAlive }
}

struct RootLinkPill: View {
    @ObservedObject var link: LinkManager
    @ObservedObject var vehicle: VehicleModel
    let variant: RootBarVariant
    let action: () -> Void
    @Environment(\.gcsTheme) private var theme

    private var active: Bool { link.state.isActive }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle().fill(tint ?? theme.muted).frame(width: 8, height: 8)
                if active { backupSymbol }
                Text(text).fixedSize()
            }
            .gcsPill(tint: tint)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(active ? "Link" : "Connect")
        .accessibilityValue(spokenState)
        .accessibilityIdentifier("status.link")
    }

    private var tint: Color? {
        guard active else { return nil }
        if link.backupStatus == .inUse { return GCSAccent.amber }
        return vehicle.heartbeatAlive ? GCSAccent.green : GCSAccent.amber
    }

    private var text: String {
        guard active else { return variant == .full ? "Connect vehicle" : "Connect" }
        // The full state text would be cut off in the shorter bars.
        if variant != .full, link.backupStatus == .inUse, case .open = link.state { return "ExpressLRS" }
        let limit = variant == .full ? 34 : (variant == .compact ? 20 : 12)
        var out = Self.shortened(link.state.description, to: limit)
        // BUG-016: no quality figure for a dead link.
        if variant == .full, vehicle.heartbeatAlive, let quality = link.linkQualityPct, quality.isFinite {
            out += String(format: " \u{00B7} %.0f%%", quality)
        }
        return out
    }

    private static func shortened(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        let head = (limit - 1) / 2
        return String(text.prefix(head)) + "\u{2026}" + String(text.suffix(limit - 1 - head))
    }

    /// The whole state: the visible text can be shortened.
    private var spokenState: String {
        let state = link.state.description
        return link.backupStatus == .off ? state : "\(state). Backup: \(link.backupStatus.text)"
    }

    @ViewBuilder private var backupSymbol: some View {
        switch link.backupStatus {
        case .off:
            EmptyView()
        case .waiting:
            Image(systemName: "shield.slash.fill").foregroundColor(theme.amberText)
        case .ready:
            Image(systemName: "checkmark.shield.fill").foregroundColor(theme.greenText)
        case .unverified:
            Image(systemName: "checkmark.shield").foregroundColor(theme.amberText)
        case .inUse:
            Image(systemName: "arrow.left.arrow.right").foregroundColor(theme.amberText)
        }
    }
}

struct RootNoviceBadge: View {
    let variant: RootBarVariant
    @ObservedObject private var pilot = PilotSettings.shared

    var body: some View {
        if pilot.novice {
            HStack(spacing: 4) {
                Image(systemName: "checkmark.shield.fill")
                if variant != .tight { Text("Novice").fixedSize() }
            }
            .gcsPill(tint: GCSAccent.greenLight)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Novice safe mode active")
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier("topbar.novice")
        }
    }
}

struct RootModePill: View {
    let variant: RootBarVariant
    let action: () -> Void
    @EnvironmentObject var vehicle: VehicleModel

    var body: some View {
        let live = vehicle.topBarLive
        Button(action: action) {
            HStack(spacing: 4) {
                Text(text).fixedSize()
                if live { Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)) }
            }
            .gcsPill(tint: live ? GCSAccent.skyLight : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!live)
        .anchorPreference(key: ModePillAnchorKey.self, value: .bounds) { $0 }
        .accessibilityLabel("Flight mode")
        .accessibilityValue(live ? "\(vehicle.vehicleTypeName), \(vehicle.modeName)" : "No vehicle")
        .accessibilityIdentifier("topbar.mode")
    }

    /// The mode the vehicle reports, never the one asked for.
    private var text: String {
        guard vehicle.topBarLive else { return "\u{2014}" }
        guard variant == .full else { return vehicle.modeName }
        let family = vehicle.vehicleTypeName.replacingOccurrences(of: "Ardu", with: "")
        return "\(family) \u{00B7} \(vehicle.modeName)"
    }
}

/// One tap changes the mode: it must be fast in an emergency, so there is no confirmation.
struct RootModeGrid: View {
    let close: () -> Void
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var commands: CommandCenter
    @Environment(\.gcsTheme) private var theme

    private struct Mode: Identifiable {
        let id: UInt32
        let name: String
    }

    private var modes: [Mode] {
        ArduPilotModes.table(for: MAVType(rawValue: vehicle.vehicleType))
            .sorted { $0.key < $1.key }
            .map { Mode(id: $0.key, name: $0.value) }
    }

    var body: some View {
        let list = modes
        let height = min(480, CGFloat((list.count + 2) / 3) * 52 + 64)
        VStack(spacing: 8) {
            HStack {
                Text("Flight mode").font(.system(size: 14, weight: .heavy))
                Spacer()
                Button(action: close) { Image(systemName: "xmark") }
                    .buttonStyle(GCSButtonStyle())
                    .accessibilityLabel("Close")
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], spacing: 8) {
                    ForEach(list) { mode in
                        button(mode)
                    }
                }
            }
        }
        .padding(12)
        .frame(idealWidth: 400, maxWidth: .infinity, idealHeight: height, maxHeight: .infinity, alignment: .top)
        .foregroundColor(theme.text)
        .background(theme.panelSolid.ignoresSafeArea())
    }

    private func button(_ mode: Mode) -> some View {
        let current = mode.id == vehicle.customMode
        return Button {
            commands.setMode(mode.id, name: mode.name) // once; CommandCenter does retries and the result
            close()
        } label: {
            Text(mode.name)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 30)
        }
        .buttonStyle(GCSButtonStyle(current ? .primary : .normal))
        .disabled(!commands.isAttached) // demo and replay never send
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

/// Display only: arming is never possible from the bar.
struct RootArmPill: View {
    @EnvironmentObject var vehicle: VehicleModel

    var body: some View {
        let live = vehicle.topBarLive
        let armed = live && vehicle.armed
        HStack(spacing: 5) {
            if armed {
                RootPulsingDot()
            } else {
                Circle().frame(width: 8, height: 8)
            }
            Text(live ? (armed ? "ARMED" : "DISARMED") : "\u{2014}").fixedSize()
        }
        .gcsPill(tint: live ? (armed ? GCSAccent.red : GCSAccent.green) : nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(live ? (armed ? "ARMED" : "Disarmed") : "\u{2014}")
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("topbar.armed")
    }
}

/// Exists only while armed: an endless animation keeps the screen redrawing even when it is invisible.
private struct RootPulsingDot: View {
    @State private var dim = false

    var body: some View {
        Circle()
            .frame(width: 8, height: 8)
            .opacity(dim ? 0.25 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}

struct RootPreArmPill: View {
    let variant: RootBarVariant
    let action: () -> Void
    @EnvironmentObject var vehicle: VehicleModel

    /// MAV_SYS_STATUS_PREARM_CHECK.
    private static let prearmBit: UInt32 = 268_435_456

    private enum Check {
        case noVehicle, unknown, passed, failed
    }

    private var check: Check {
        guard vehicle.topBarLive else { return .noVehicle }
        // SIM-8: PX4 and older firmware do not report the bit at all; that is no warning.
        guard vehicle.sensorsPresent & Self.prearmBit != 0 else { return .unknown }
        return vehicle.sensorsHealthy & Self.prearmBit != 0 ? .passed : .failed
    }

    var body: some View {
        let state = check
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol(state))
                if variant != .tight { Text(text(state)).fixedSize() }
            }
            .gcsPill(tint: state == .passed ? GCSAccent.green : (state == .failed ? GCSAccent.amber : nil))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state == .passed ? "Pre-arm OK" : (state == .failed ? "Pre-arm" : "Pre-arm unknown"))
        .accessibilityIdentifier("topbar.prearm")
    }

    private func symbol(_ state: Check) -> String {
        switch state {
        case .noVehicle: return "minus.circle"
        case .unknown: return "questionmark.circle"
        case .passed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private func text(_ state: Check) -> String {
        if variant == .compact { return "Pre-arm" }
        switch state {
        case .noVehicle: return "Pre-arm \u{2014}"
        case .unknown: return "Pre-arm ?"
        case .passed: return "Pre-arm OK"
        case .failed: return "Pre-arm"
        }
    }
}

struct RootTelemetryStrip: View {
    let variant: RootBarVariant
    @EnvironmentObject var vehicle: VehicleModel
    @Environment(\.gcsTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            gps
            Rectangle().fill(theme.border).frame(width: 1, height: 20).accessibilityHidden(true)
            battery
        }
        .font(.system(size: 12, weight: .bold).monospacedDigit())
        .lineLimit(1)
        .foregroundColor(theme.text)
        .padding(.horizontal, 4)
    }

    private var fixName: String {
        switch vehicle.gpsFixType {
        case 0, 1: return "No fix"
        case 2: return "2D"
        case 3: return "3D"
        case 4: return "DGPS"
        case 5: return "RTK float"
        default: return "RTK"
        }
    }

    private var satellites: String {
        vehicle.satellites == 255 ? "\u{2014}" : "\(vehicle.satellites)"
    }

    private var gps: some View {
        let live = vehicle.topBarLive
        let hdop = String(format: "%.1f", vehicle.hdop)
        let weak = live && vehicle.gpsFixType < 3
        let shown: String
        if !live {
            shown = "\u{2014}"
        } else if variant == .full {
            shown = "\(fixName) \u{00B7} \(satellites) sat \u{00B7} HDOP \(hdop)"
        } else {
            shown = "\(satellites) sat"
        }
        return HStack(spacing: 4) {
            if variant == .full { Text("GPS").foregroundColor(theme.muted) }
            Text(shown).foregroundColor(weak ? theme.amberText : theme.text).fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("GPS")
        .accessibilityValue(live ? "\(fixName), \(satellites) satellites, HDOP \(hdop)" : "No vehicle")
    }

    /// BUG-008: a low battery shows in the bar.
    private var batteryColor: Color {
        let percent = vehicle.batteryRemaining
        if !vehicle.topBarLive || percent < 0 { return theme.text }
        if percent <= 10 { return theme.redText }
        return percent <= 20 ? theme.amberText : theme.greenText
    }

    private var battery: some View {
        let live = vehicle.topBarLive
        let volts = String(format: "%.1f", vehicle.batteryVoltage)
        let percent = vehicle.batteryRemaining
        var shown = live ? "\(volts) V" : "\u{2014}"
        var spoken = live ? "\(volts) volts" : "No vehicle"
        if live && percent >= 0 {
            if variant == .full { shown += " \u{00B7} \(percent)%" }
            spoken += ", \(percent) percent"
        }
        return HStack(spacing: 4) {
            if variant == .full { Text("BAT").foregroundColor(theme.muted) }
            Text(shown).foregroundColor(batteryColor).fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery")
        .accessibilityValue(spoken)
    }
}
