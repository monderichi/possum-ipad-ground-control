// The Quick, Status and Messages drawer pages, and the value tiles shared with the flight card. Clean-room implementation from docs/cleanroom/Screen-TelemetryViews.md; see docs/CLEANROOM_LOG.md.

import Combine
import MAVLinkKit
import SwiftUI

/// Number text for displays: "." as decimal mark, no grouping (BUG-036), a dash instead of nan or inf.
enum TelemetryText {
    static func number(_ v: Double, decimals: Int, signed: Bool = false) -> String {
        guard v.isFinite, abs(v) < 10_000_000 else { return "\u{2014}" }
        // Values that round to zero must not come out as "-0.0".
        let value = abs(v) < 0.5 * pow(10, -Double(decimals)) ? 0 : v
        return String(format: signed ? "%+.\(decimals)f" : "%.\(decimals)f", value)
    }

    static func value(_ id: String, _ vehicle: VehicleModel) -> String {
        guard let def = TelemetryCatalogue.def(id) else { return "\u{2014}" }
        if id == "wtemp" && vehicle.waterTemperature == nil { return "\u{2014}" }
        let v = def.value(vehicle)
        switch id {
        case "batv": return number(v, decimals: 2)
        case "climb": return number(v, decimals: 1, signed: true)
        case "yaw", "wpdist", "thr", "sats": return number(v, decimals: 0)
        default:
            let counts = id.hasPrefix("rc") || id.hasPrefix("sv") || id.hasPrefix("esc")
            return number(v, decimals: counts ? 0 : 1)
        }
    }
}

/// The six chosen tiles, one definition for the flight card and the Quick drawer.
final class QuickTileStore: ObservableObject {
    static let shared = QuickTileStore()

    private static let key = "quick.tiles"
    static let general = ["alt", "gs", "climb", "wpdist", "batv", "yaw"]
    static let sub = ["depth", "yaw", "wtemp", "batv", "climb", "gs"]

    /// nil = not customised, the set follows the vehicle.
    @Published private(set) var custom: [String]?
    private var observer: NSObjectProtocol?

    private init() {
        custom = Self.stored()
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                                          queue: nil) { [weak self] _ in
            DispatchQueue.main.async { self?.reload() }
        }
    }

    private static func stored() -> [String]? {
        guard let ids = UserDefaults.standard.stringArray(forKey: key), ids.count == 6,
              ids.allSatisfy({ TelemetryCatalogue.def($0) != nil }), ids != general else { return nil }
        return ids
    }

    private func reload() {
        let new = Self.stored()
        if new != custom { custom = new } // other keys change often; only publish real changes
    }

    func ids(isSub: Bool) -> [String] { custom ?? (isSub ? Self.sub : Self.general) }

    func choose(_ id: String, at index: Int, in current: [String]) {
        guard current.indices.contains(index) else { return }
        var ids = current
        ids[index] = id
        UserDefaults.standard.set(ids, forKey: Self.key)
        reload()
    }

    func reset() {
        UserDefaults.standard.removeObject(forKey: Self.key)
        reload()
    }
}

/// One value tile with its metric menu.
struct QuickTile: View {
    let index: Int
    let ids: [String]
    let large: Bool

    var body: some View {
        // BUG-040: telemetry must not rebuild the open menu; the number observes its data itself.
        Steady(key: [index, ids, large]) {
            Menu {
                ForEach(TelemetryCatalogue.quickChoices) { def in
                    Button {
                        QuickTileStore.shared.choose(def.id, at: index, in: ids)
                    } label: {
                        let name = def.unit.isEmpty ? def.label : "\(def.label) (\(def.unit))"
                        if ids.indices.contains(index) && ids[index] == def.id {
                            Label(name, systemImage: "checkmark")
                        } else {
                            Text(verbatim: name)
                        }
                    }
                }
                Divider()
                Button("Reset to defaults") { QuickTileStore.shared.reset() }
            } label: {
                QuickTileFace(id: ids.indices.contains(index) ? ids[index] : "", large: large)
            }
        }
        .equatable()
    }
}

private struct QuickTileFace: View {
    @Environment(\.gcsTheme) private var theme
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var fast: FastTelemetry
    let id: String
    let large: Bool

    var body: some View {
        let def = TelemetryCatalogue.def(id)
        let unit = def?.unit ?? ""
        let name = unit.isEmpty ? (def?.label ?? "") : "\(def?.label ?? "") (\(unit))"
        let value = TelemetryText.value(id, vehicle)
        // BUG-008: red from the same limit at which the low-battery warning is raised.
        let low = id == "batv" && vehicle.batteryRemaining >= 0 && vehicle.batteryRemaining <= 20
        VStack(spacing: 0) {
            Text(verbatim: name)
                .font(.system(size: large ? 10 : 9, weight: .bold))
                .foregroundColor(theme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(verbatim: value)
                .font(.system(size: large ? 24 : 16, weight: .bold).monospacedDigit())
                .foregroundColor(low ? theme.redText : theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, large ? 4 : 3)
        .frame(maxWidth: .infinity, minHeight: large ? 50 : 38)
        .gcsCard(radius: 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value)
    }
}

// MARK: - Quick

struct QuickView: View {
    @EnvironmentObject var vehicle: VehicleModel
    @ObservedObject private var tiles = QuickTileStore.shared

    var body: some View {
        let ids = tiles.ids(isSub: vehicle.isSub)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(0..<6, id: \.self) { index in
                QuickTile(index: index, ids: ids, large: true)
            }
        }
    }
}

// MARK: - Status

private struct StatusRow: View {
    @Environment(\.gcsTheme) private var theme
    let name: String
    let value: String

    init(_ name: String, _ value: String) {
        self.name = name
        self.value = value
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: name).foregroundColor(theme.muted)
            Spacer(minLength: 4)
            Text(verbatim: value)
                .monospacedDigit()
                .foregroundColor(theme.text)
                .multilineTextAlignment(.trailing)
        }
        .font(.system(size: 13, weight: .medium))
        .accessibilityElement(children: .combine)
        .listRowBackground(theme.card)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }
}

private let dash = "\u{2014}"

/// Rows with values that change at up to 10 Hz (BUG-037).
private struct StatusAirRows: View {
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var fast: FastTelemetry

    private func shown(_ v: Double, _ decimals: Int, _ unit: String) -> String {
        vehicle.systemID != nil ? "\(TelemetryText.number(v, decimals: decimals)) \(unit)" : dash
    }

    var body: some View {
        StatusRow("Roll", shown(fast.roll, 1, "deg"))
        StatusRow("Pitch", shown(fast.pitch, 1, "deg"))
        StatusRow("Yaw", shown(fast.yaw, 1, "deg"))
        StatusRow("Airspeed", shown(fast.airspeed, 1, "m/s"))
        StatusRow("Altitude above sea level", shown(fast.altitudeMSL, 1, "m"))
        StatusRow("Throttle", vehicle.systemID != nil ? "\(fast.throttle) %" : dash)
    }
}

private struct StatusPositionRows: View {
    @EnvironmentObject private var fast: FastTelemetry

    private func degrees(_ v: Double?) -> String {
        guard let v, v.isFinite else { return dash }
        return "\(TelemetryText.number(v, decimals: 7)) deg"
    }

    var body: some View {
        StatusRow("Latitude", degrees(fast.latitude))
        StatusRow("Longitude", degrees(fast.longitude))
    }
}

private struct StatusVibrationRows: View {
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var fast: FastTelemetry

    var body: some View {
        let seen = vehicle.systemID != nil
        let axes = ["X", "Y", "Z"]
        ForEach(0..<3, id: \.self) { i in
            StatusRow("Vibration \(axes[i])", seen && fast.vibration.indices.contains(i)
                      ? "\(TelemetryText.number(fast.vibration[i], decimals: 1)) m/s/s" : dash)
        }
        ForEach(0..<3, id: \.self) { i in
            StatusRow("Clipping \(i + 1)", seen && fast.clipping.indices.contains(i) ? String(fast.clipping[i]) : dash)
        }
    }
}

/// The counts are not published; LinkManager publishes every second, which is often enough.
private struct StatusMessageCountRows: View {
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var link: LinkManager

    var body: some View {
        let counts = vehicle.messageCounts
        ForEach(counts.keys.sorted(), id: \.self) { name in
            StatusRow(name, String(counts[name] ?? 0))
        }
    }
}

private struct StatusLinkRows: View {
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var link: LinkManager

    var body: some View {
        StatusRow("Packets", String(link.stats.packetsReceived))
        StatusRow("Lost packets", String(link.stats.packetsLost))
        StatusRow("CRC errors", String(link.stats.crcErrors))
        StatusRow("Bytes received", String(link.bytesReceived))
        StatusRow("Radio RSSI (local)", vehicle.radioRSSI.map { String($0) } ?? dash)
        StatusRow("Radio RSSI (remote)", vehicle.radioRemoteRSSI.map { String($0) } ?? dash)
        StatusRow("Telemetry log", link.tlogURL?.lastPathComponent ?? "none")
    }
}

struct StatusListView: View {
    @EnvironmentObject var vehicle: VehicleModel

    private var seen: Bool { vehicle.systemID != nil }

    var body: some View {
        // One List: a UI test scrolls it, the ESC rows come before "Messages received".
        List {
            vehicleSection
            Section("Attitude and air data") { StatusAirRows() }
            gpsSection
            batterySection
            ESCStatusSection()
            ekfSection
            Section("Vibration") { StatusVibrationRows() }
            Section("Link") { StatusLinkRows() }
            Section {
                StatusMessageCountRows()
            } header: {
                Text("Messages received").textCase(nil) // the UI test looks for exactly these words
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.defaultMinListRowHeight, 28)
    }

    private var vehicleSection: some View {
        Section("Vehicle") {
            StatusRow("System ID", vehicle.systemID.map { String($0) } ?? dash)
            StatusRow("Firmware", seen ? vehicle.vehicleTypeName : dash)
            StatusRow("Flight mode", vehicle.modeName)
            StatusRow("Armed", seen ? (vehicle.armed ? "Yes" : "No") : dash)
            StatusRow("Current waypoint", seen ? String(vehicle.currentWaypoint) : dash)
        }
    }

    private var gpsSection: some View {
        Section("GPS") {
            StatusRow("Fix", seen ? vehicle.gpsFixName : dash)
            StatusRow("Satellites", seen ? String(vehicle.satellites) : dash)
            StatusRow("HDOP", seen && vehicle.hdop > 0 ? TelemetryText.number(vehicle.hdop, decimals: 2) : dash)
            StatusPositionRows()
        }
    }

    private var batterySection: some View {
        Section("Battery") {
            StatusRow("Voltage", seen && vehicle.batteryVoltage > 0
                      ? "\(TelemetryText.number(vehicle.batteryVoltage, decimals: 2)) V" : dash)
            StatusRow("Current", seen && vehicle.batteryCurrent >= 0
                      ? "\(TelemetryText.number(vehicle.batteryCurrent, decimals: 1)) A" : dash)
            StatusRow("Remaining", vehicle.batteryRemaining >= 0 ? "\(vehicle.batteryRemaining) %" : dash)
        }
    }

    private var ekfSection: some View {
        let names = ["velocity", "horizontal position", "vertical position", "compass", "terrain"]
        let variances = vehicle.ekfVariances
        return Section("EKF") {
            StatusRow("Flags", seen ? String(format: "0x%04X", Int(vehicle.ekfFlags)) : dash)
            ForEach(0..<names.count, id: \.self) { i in
                StatusRow("Variance, \(names[i])", seen && variances.indices.contains(i)
                          ? TelemetryText.number(variances[i], decimals: 2) : dash)
            }
        }
    }
}

// MARK: - Messages

struct MessagesView: View {
    @Environment(\.gcsTheme) private var theme
    @EnvironmentObject var vehicle: VehicleModel

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        List {
            if vehicle.messages.isEmpty {
                Text("No messages from the vehicle yet.")
                    .font(.system(size: 13))
                    .foregroundColor(theme.muted)
                    .listRowBackground(Color.clear)
            }
            ForEach(vehicle.messages) { message in
                row(message)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
    }

    private func color(_ severity: MAVSeverity) -> Color {
        if severity.rawValue <= MAVSeverity.error.rawValue { return theme.redText }
        return severity == .warning ? theme.amberText : theme.muted
    }

    private func row(_ message: StatusMessage) -> some View {
        let urgent = message.severity.rawValue <= MAVSeverity.warning.rawValue
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(verbatim: Self.time.string(from: message.date)).foregroundColor(theme.muted)
                Text(verbatim: message.severity.label).foregroundColor(color(message.severity))
            }
            .font(.system(size: 11, weight: .bold).monospacedDigit())
            Text(verbatim: message.text)
                .font(.system(size: 13, weight: urgent ? .semibold : .regular))
                .foregroundColor(urgent ? color(message.severity) : theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
