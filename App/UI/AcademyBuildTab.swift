// Novice Academy, tab "Build & PIDs": suggested first copter settings from ArduPilot's tuning guide, and hardware notes.
// Clean-room implementation from docs/cleanroom/Screen-AcademyBuildTab.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

private struct BuildPreset: Identifiable {
    let inches: Double
    let cells: Int
    var id: String { "\(Int(inches)) inch · \(cells)S" }

    static let all: [BuildPreset] = [
        .init(inches: 5, cells: 4), .init(inches: 5, cells: 6), .init(inches: 10, cells: 4),
        .init(inches: 10, cells: 6), .init(inches: 20, cells: 6), .init(inches: 30, cells: 12),
    ]
}

private struct TuneRow: Identifiable {
    let name: String
    let value: Double
    var id: String { name }
}

/// A hardware type and the parameters that go with it. Shown only, never written.
private struct HardwareType {
    let title: String
    let settings: [String]
}

// Values: ardupilot.org parameter reference (Copter), read 2026-12-27.
private enum Hardware {
    static let frames = [
        HardwareType(title: "Quad X", settings: ["FRAME_CLASS = 1", "FRAME_TYPE = 1"]),
        HardwareType(title: "Quad plus", settings: ["FRAME_CLASS = 1", "FRAME_TYPE = 0"]),
        HardwareType(title: "Hexa X", settings: ["FRAME_CLASS = 2", "FRAME_TYPE = 1"]),
        HardwareType(title: "Octa X", settings: ["FRAME_CLASS = 3", "FRAME_TYPE = 1"]),
        HardwareType(title: "Coaxial Y6", settings: ["FRAME_CLASS = 5", "FRAME_TYPE = 10 (Y6B) or 11 (Y6F), to match the motor order"]),
    ]
    static let escs = [
        HardwareType(title: "PWM", settings: ["MOT_PWM_TYPE = 0"]),
        HardwareType(title: "DShot", settings: ["MOT_PWM_TYPE = 6 (DShot600)", "SERVO_BLH_AUTO = 1",
                                                "INS_HNTCH_MODE = 1 (throttle), if the harmonic notch is used"]),
        HardwareType(title: "DShot with telemetry", settings: [
            "MOT_PWM_TYPE = 6 (DShot600)", "SERVO_BLH_AUTO = 1",
            "SERVO_BLH_BDMASK = the motor output channels (bi-directional DShot)",
            "INS_HNTCH_MODE = 3 (ESC telemetry), if the harmonic notch is used",
        ]),
    ]
    static let gps = [
        HardwareType(title: "Serial GPS", settings: [
            "GPS1_TYPE = 1 (auto; GPS_TYPE on older firmware)",
            "SERIAL3_PROTOCOL = 5 (SERIAL3 is only the usual port; use the one the GPS is wired to)",
        ]),
        HardwareType(title: "DroneCAN GPS", settings: [
            "GPS1_TYPE = 9 (GPS_TYPE on older firmware)", "CAN_P1_DRIVER = 1", "CAN_D1_PROTOCOL = 1",
        ]),
    ]
}

struct AcademyBuildTab: View {
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var params: ParameterStore
    @Environment(\.gcsTheme) private var theme

    @State private var inches = 5.0
    @State private var cells = 4
    @State private var chemistry = InitialTune.Chemistry.lipo
    @State private var rows: [TuneRow]?
    @State private var note: String?
    @State private var confirm = false
    @State private var frame = 0
    @State private var esc = 0
    @State private var gps = 0

    private static let sizes = Array(stride(from: 3.0, through: 30.0, by: 0.5))

    /// Only chemistries with published voltages are offered.
    private static let chemistries = InitialTune.Chemistry.allCases.filter {
        InitialTune.parameters(propInches: 10, cells: 4, chemistry: $0)["MOT_BAT_VOLT_MAX"] != nil
    }

    private var downloadPhase: Int {
        switch params.downloadState {
        case .idle: return 0
        case .downloading: return 1
        case .complete: return 2
        case .failed: return 3
        }
    }

    /// Changes when the vehicle is detached or replaced, or downloaded again: names and units may then be wrong.
    private var vehicleKey: [Int] {
        [Int(vehicle.systemID ?? 0), Int(vehicle.vehicleType), params.isAttached ? 1 : 0, downloadPhase]
    }

    var body: some View {
        Group {
            presets
            inputs
            hardware
            suggestionCard
        }
        .onChange(of: inches) { _ in clear() }
        .onChange(of: cells) { _ in clear() }
        .onChange(of: chemistry) { _ in clear() }
        .onChange(of: vehicleKey) { _ in clear() }
        .alert("Write " + String(writable.count) + " values?", isPresented: $confirm) {
            Button("Write " + String(writable.count) + " values", role: .destructive) { apply() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Check every value in the table first. A wrong filter or battery value can make the drone fly badly.")
        }
    }

    private func clear() {
        rows = nil
        note = nil
    }

    // MARK: inputs

    private var presets: some View {
        GroupBox("Common builds") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                ForEach(BuildPreset.all) { p in
                    Button {
                        inches = p.inches
                        cells = p.cells
                        chemistry = .lipo
                    } label: { Text(verbatim: p.id).lineLimit(1).frame(maxWidth: .infinity) }
                        .buttonStyle(GCSButtonStyle(inches == p.inches && cells == p.cells ? .success : .normal))
                }
            }
        }
    }

    private var inputs: some View {
        GroupBox("Propeller and battery") {
            VStack(alignment: .leading, spacing: 8) {
                pickerRow("Propeller diameter") {
                    Steady(key: [inches, theme.isDark]) {
                        Picker("Propeller diameter", selection: $inches) {
                            ForEach(Self.sizes, id: \.self) { s in
                                Text(verbatim: "\(ParamFile.formatValue(Float(s))) inch").tag(s)
                            }
                        }
                    }
                    .equatable()
                }
                pickerRow("Battery cells") {
                    Steady(key: [cells, theme.isDark]) {
                        Picker("Battery cells", selection: $cells) {
                            ForEach(1...14, id: \.self) { n in Text(verbatim: "\(n)S").tag(n) }
                        }
                    }
                    .equatable()
                }
                pickerRow("Chemistry") {
                    Steady(key: [chemistry.rawValue, theme.isDark]) {
                        Picker("Chemistry", selection: $chemistry) {
                            ForEach(Self.chemistries, id: \.self) { c in Text(verbatim: c.rawValue).tag(c) }
                        }
                    }
                    .equatable()
                }
                Text("Other battery types are not offered: ArduPilot's guide gives voltages for standard LiPo only.")
                    .font(.footnote).foregroundColor(theme.muted)
            }
        }
    }

    private func pickerRow<P: View>(_ title: String, @ViewBuilder picker: () -> P) -> some View {
        HStack {
            Text(title)
            Spacer()
            picker().pickerStyle(.menu)
        }
    }

    // MARK: hardware notes

    private var hardware: some View {
        GroupBox("Frame, ESC and GPS (information only)") {
            VStack(alignment: .leading, spacing: 8) {
                hardwareRow("Frame", Hardware.frames, $frame)
                hardwareRow("ESC", Hardware.escs, $esc)
                hardwareRow("GPS", Hardware.gps, $gps)
                Text("Nothing here is written to the drone. These settings need a reboot. Set them in Setup, with the propellers off.")
                    .font(.footnote).foregroundColor(theme.amberText)
            }
        }
    }

    private func hardwareRow(_ title: String, _ types: [HardwareType], _ selection: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            pickerRow(title) {
                Steady(key: [selection.wrappedValue, theme.isDark]) {
                    Picker(title, selection: selection) {
                        ForEach(types.indices, id: \.self) { i in Text(types[i].title).tag(i) }
                    }
                }
                .equatable()
            }
            ForEach(types[selection.wrappedValue].settings, id: \.self) { line in
                Text(verbatim: line).font(.system(size: 12, design: .monospaced)).foregroundColor(theme.muted)
            }
        }
    }

    // MARK: suggestions

    private var suggestionCard: some View {
        GroupBox("Suggested first settings") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Based on ArduPilot's public tuning guide for Copter, which has values for 5, 10, 20 and 30 inch. For sizes between them this app draws a straight line. A starting point, not a finished tune.")
                    .font(.footnote).foregroundColor(theme.muted)
                Button("Calculate") { calculate() }
                    .buttonStyle(GCSButtonStyle(.success))
                if let rows {
                    if rows.isEmpty {
                        Text("ArduPilot publishes no value for this choice.")
                    } else {
                        table(rows)
                    }
                    missing
                    applyArea
                }
                if let note { Text(verbatim: note).font(.footnote) }
                if note != nil, let banner = params.banner {
                    Text(verbatim: banner).font(.footnote).foregroundColor(theme.muted)
                }
            }
        }
    }

    private func calculate() {
        note = nil
        rows = InitialTune.suggestions(propInches: inches, cells: cells, chemistry: chemistry) { params.params[$0] != nil }
            .map { TuneRow(name: $0.name, value: $0.value) }
    }

    private func table(_ rows: [TuneRow]) -> some View {
        let outside = rows.contains { isOutOfRange($0) }
        return VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    heading("Parameter").gridColumnAlignment(.leading)
                    heading("Now")
                    heading("New")
                    heading("Change %")
                }
                Divider()
                ForEach(rows) { tableRow($0) }
            }
            if outside {
                Text("Values in amber are outside the range in the parameter descriptions. Check them before writing.")
                    .font(.footnote).foregroundColor(theme.amberText)
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .heavy)).foregroundColor(theme.muted).lineLimit(1).fixedSize()
    }

    private func tableRow(_ row: TuneRow) -> some View {
        let current = params.params[row.name]?.value
        let unit = CopterParamNames.unit(of: row.name) ?? params.metadata[row.name]?.units
        var change = "—"
        if let current, current.isFinite {
            change = AgentReportExporter.deltaPercent(Double(current), row.value)
        }
        return GridRow {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: row.name).font(.system(size: 12, weight: .bold, design: .monospaced)).fixedSize()
                if let unit { Text(verbatim: unit).font(.system(size: 10)).foregroundColor(theme.muted) }
            }
            Text(verbatim: current.map { AgentReportExporter.fmt($0) } ?? "—")
            Text(verbatim: AgentReportExporter.fmt(Float(row.value)))
                .foregroundColor(isOutOfRange(row) ? theme.amberText : theme.greenText)
            Text(verbatim: change)
        }
        .font(.system(size: 12, design: .monospaced))
    }

    /// P-06: only the downloaded descriptions give ranges.
    private func isOutOfRange(_ row: TuneRow) -> Bool {
        guard let range = params.metadata[row.name]?.range else { return false }
        let v = Float(row.value)
        return v < Float(range.lowerBound) || v > Float(range.upperBound)
    }

    @ViewBuilder private var missing: some View {
        let values = InitialTune.parameters(propInches: inches, cells: cells, chemistry: chemistry)
        let names = InitialTune.parameterOrder.filter { values[$0] == nil }
        if !names.isEmpty {
            Text(verbatim: "No published value for this size or battery: \(names.joined(separator: ", ")).")
                .font(.footnote).foregroundColor(theme.muted)
        }
        Text("Battery failsafe voltages are not suggested, because ArduPilot gives no voltage per cell for them. Set them in Setup.")
            .font(.footnote).foregroundColor(theme.muted)
    }

    // MARK: apply

    private var writable: [TuneRow] {
        (rows ?? []).filter { params.params[$0.name] != nil }
    }

    private var blockedReason: String? {
        if vehicle.armed { return "Locked while the vehicle is armed." }
        if downloadPhase != 2 { return "Download the parameters first." }
        if MAVType(rawValue: vehicle.vehicleType)?.firmware != .copter { return "Only for ArduCopter." }
        if writable.isEmpty { return "The vehicle reports none of these parameters." }
        return nil
    }

    private var applyArea: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                confirm = true
            } label: { Text(verbatim: "Write \(writable.count) values to the drone") }
                .buttonStyle(GCSButtonStyle(.amber))
                .disabled(blockedReason != nil)
                .accessibilityIdentifier("academy.build.apply")
            if let reason = blockedReason {
                Text(reason).font(.footnote).foregroundColor(theme.amberText)
            }
        }
    }

    private func apply() {
        // P-11: everything is checked again, the vehicle may have armed while the question was open.
        if let reason = blockedReason {
            note = "Not written. \(reason)"
            return
        }
        let values = Dictionary(writable.map { ($0.name, Float($0.value)) }, uniquingKeysWith: { a, _ in a })
        if params.setMany(values, reason: "academy") {
            note = "Writing \(values.count) values. The results follow below."
        } else {
            note = "Nothing was written. \(params.banner ?? "")"
        }
    }
}
