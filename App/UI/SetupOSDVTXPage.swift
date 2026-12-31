// Design source: gui.md §5.2 `osd` ("FPV OSD Layout", SpeedyBee / INAV style) and `vtx`
// ("VTX Band & Power", Betaflight iOS style). Maps to ArduPilot OSD_TYPE, OSD_UNITS, OSD1..3_ENABLE
// and VTX_ENABLE, VTX_FREQ, VTX_POWER, VTX_OPTIONS. Edits are staged until confirmed Write.

import MAVLinkKit
import SwiftUI

// MARK: - FPV OSD Layout

struct OSDPage: View {
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var fast: FastTelemetry
    @EnvironmentObject var params: ParameterStore
    @Environment(\.gcsTheme) private var theme

    private enum PreviewProfile: Int, CaseIterable, Identifiable {
        case cruise = 1
        case minimal = 2
        case failsafe = 3

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .cruise: return "1: Cruise"
            case .minimal: return "2: Minimal"
            case .failsafe: return "3: Failsafe"
            }
        }
    }

    private struct IntOption: Identifiable {
        let code: Int
        let label: String
        var id: Int { code }
    }

    private static let osdTypes: [IntOption] = OSDType.all.map { IntOption(code: $0.code, label: $0.label) }

    private static let osdUnitsList: [IntOption] = [
        IntOption(code: 0, label: "Metric"),
        IntOption(code: 1, label: "Imperial"),
        IntOption(code: 2, label: "SI"),
        IntOption(code: 3, label: "Aviation"),
    ]

    @State private var profile: PreviewProfile = .cruise
    @State private var showHorizon = true
    @State private var showAltitude = true
    @State private var showSpeed = true
    @State private var showBattery = true
    @State private var showGPSSats = true
    @State private var showMode = true

    @State private var staging = ParamStaging()
    @State private var confirmWrite = false
    @State private var note: String?

    private var hasOSDType: Bool { params.params["OSD_TYPE"] != nil }
    private var hasOSDUnits: Bool { params.params["OSD_UNITS"] != nil }
    private var hasOSD1: Bool { params.params["OSD1_ENABLE"] != nil }
    private var hasOSD2: Bool { params.params["OSD2_ENABLE"] != nil }
    private var hasOSD3: Bool { params.params["OSD3_ENABLE"] != nil }
    private var hasAnyParam: Bool { hasOSDType || hasOSDUnits || hasOSD1 || hasOSD2 || hasOSD3 }

    private func loadFromVehicle() {
        staging = ParamStaging()
        note = nil
    }

    private func vehicleValue(_ name: String) -> Float? { params.params[name]?.value }

    /// Staged edit, else the vehicle's value; nil while the parameter has not been received.
    private func shown(_ name: String) -> Int? { finiteInt(staging.value(name, vehicle: vehicleValue(name))) }

    @ViewBuilder
    private func pickerRow(_ name: String, _ base: [IntOption]) -> some View {
        if let current = shown(name) {
            Steady(key: [name, current, base.count]) {
                Picker(name, selection: Binding(
                    get: { current },
                    set: { staging.edit(name, Float($0), vehicle: vehicleValue(name)) }
                )) {
                    ForEach(options(base, including: current)) { opt in
                        Text("\(opt.code): \(opt.label)").tag(opt.code)
                    }
                }
            }
            .equatable()
        } else {
            notLoadedRow(name)
        }
    }

    @ViewBuilder
    private func screenRow(_ title: String, _ name: String) -> some View {
        if let current = shown(name) {
            Toggle(title, isOn: Binding(
                get: { current != 0 },
                set: { staging.edit(name, $0 ? 1 : 0, vehicle: vehicleValue(name)) }
            ))
        } else {
            notLoadedRow(name)
        }
    }

    private func notLoadedRow(_ name: String) -> some View {
        LabeledContent(name, value: "Not loaded")
            .foregroundColor(theme.muted)
    }

    private func applyProfile(_ p: PreviewProfile) {
        profile = p
        switch p {
        case .cruise:
            showHorizon = true
            showAltitude = true
            showSpeed = true
            showBattery = true
            showGPSSats = true
            showMode = true
        case .minimal:
            showHorizon = false
            showAltitude = false
            showSpeed = false
            showBattery = true
            showGPSSats = false
            showMode = true
        case .failsafe:
            showHorizon = true
            showAltitude = true
            showSpeed = false
            showBattery = true
            showGPSSats = true
            showMode = true
        }
    }

    private func options(_ base: [IntOption], including current: Int) -> [IntOption] {
        if base.contains(where: { $0.code == current }) { return base }
        return base + [IntOption(code: current, label: "Custom (\(current))")]
    }

    private var backendShortLabel: String {
        shown("OSD_TYPE").map { OSDType.shortLabel($0) } ?? "NOT LOADED"
    }

    private var staged: [String: Float] { staging.changes(vehicleValue) }

    var body: some View {
        Form {
            Section {
                Text("FPV OSD layout")
                    .font(.headline)
                    .accessibilityIdentifier("setup.osd")
                if params.params.isEmpty {
                    Text("Waiting for parameters…")
                        .foregroundColor(theme.muted)
                } else if !hasOSDType {
                    Text("OSD_TYPE is not present on this vehicle's firmware (OSD support may not be compiled in). You can still inspect preview profiles below.")
                        .font(.footnote)
                        .foregroundColor(theme.amberText)
                }
            }

            Section("FPV Goggle Viewport Preview (16:9)") {
                Picker("Preview profile", selection: Binding(
                    get: { profile },
                    set: { applyProfile($0) }
                )) {
                    ForEach(PreviewProfile.allCases) { p in
                        Text(p.title).tag(p)
                    }
                }
                .pickerStyle(.segmented)

                osdGogglePreview
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(theme.border, lineWidth: 1)
                    )
                    .padding(.vertical, 4)

                Toggle("Horizon", isOn: $showHorizon)
                Toggle("Altitude", isOn: $showAltitude)
                Toggle("Speed", isOn: $showSpeed)
                Toggle("Battery", isOn: $showBattery)
                Toggle("GPS Sats", isOn: $showGPSSats)
                Toggle("Mode", isOn: $showMode)
            }

            if hasAnyParam {
                Section("OSD Parameters (staged)") {
                    pickerRow("OSD_TYPE", Self.osdTypes)
                    pickerRow("OSD_UNITS", Self.osdUnitsList)
                    screenRow("Screen 1 enable (OSD1_ENABLE)", "OSD1_ENABLE")
                    screenRow("Screen 2 enable (OSD2_ENABLE)", "OSD2_ENABLE")
                    screenRow("Screen 3 enable (OSD3_ENABLE)", "OSD3_ENABLE")
                }

                Section {
                    Button {
                        confirmWrite = true
                    } label: {
                        Label("Write OSD settings", systemImage: "square.and.arrow.down")
                    }
                    .disabled(staged.isEmpty || vehicle.armed)
                    .writeLocked()

                    Button("Reload from vehicle") { loadFromVehicle() }

                    if let note {
                        Text(note)
                            .font(.footnote)
                            .foregroundColor(theme.muted)
                    }
                } footer: {
                    Text("Changing OSD_TYPE requires a flight controller reboot. Ensure the matching UART protocol (e.g. MSP DisplayPort 33/42) is configured under Serial ports.")
                }
            }
        }
        .onReceive(params.$params) { latest in
            let next = staging.synced(isEmpty: latest.isEmpty) { latest[$0]?.value }
            if next != staging { staging = next }
        }
        .onChange(of: vehicle.systemID) { _ in loadFromVehicle() }
        .confirmationDialog("Write \(staged.count) OSD parameter\(staged.count == 1 ? "" : "s")?", isPresented: $confirmWrite, titleVisibility: .visible) {
            Button("Write") {
                guard !vehicle.armed else {
                    note = "Not written: the vehicle is armed. Disarm first."
                    return
                }
                let count = staged.count
                guard params.setMany(staged, reason: "osd") else {
                    note = "Not written: the vehicle is armed. Disarm first."
                    return
                }
                note = "Queued \(count) OSD parameter\(count == 1 ? "" : "s"). Watch the Parameters banner for confirmation."
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A backup snapshot is saved before writing. Reboot after changing OSD_TYPE.")
        }
    }

    private var osdGogglePreview: some View {
        let rollDeg = fast.roll.isFinite ? fast.roll : 0
        let pitchDeg = fast.pitch.isFinite ? fast.pitch : 0
        let altMeters = fast.relativeAltitude.isFinite ? fast.relativeAltitude : 0
        let speedMS = fast.groundspeed.isFinite ? fast.groundspeed : 0
        let satsText = vehicle.satellites > 0 ? "\(vehicle.satellites)" : "14"
        let volts = (vehicle.batteryVoltage.isFinite && vehicle.batteryVoltage > 0) ? vehicle.batteryVoltage : 22.8
        let pct = vehicle.batteryRemaining >= 0 ? "\(vehicle.batteryRemaining)%" : "78%"
        let modeText = vehicle.systemID != nil ? vehicle.modeName : "LOITER"

        let osdUnits = shown("OSD_UNITS") ?? 0

        let altLabel: String = {
            switch osdUnits {
            case 1, 3: return String(format: "ALT %.0f ft", altMeters * 3.28084)
            default: return String(format: "ALT %.1f m", altMeters)
            }
        }()

        let spdLabel: String = {
            switch osdUnits {
            case 1: return String(format: "SPD %.1f mph", speedMS * 2.23694)
            case 2: return String(format: "SPD %.1f m/s", speedMS)
            case 3: return String(format: "SPD %.1f kt", speedMS * 1.94384)
            default: return String(format: "SPD %.0f km/h", speedMS * 3.6)
            }
        }()

        return ZStack {
            Canvas { context, size in
                let rect = CGRect(origin: .zero, size: size)
                let bg = Gradient(colors: [Color(hex: 0x0B1D36), Color(hex: 0x050A14)])
                context.fill(
                    Path(rect),
                    with: .radialGradient(bg, center: CGPoint(x: size.width * 0.5, y: size.height * 0.45),
                                          startRadius: 10, endRadius: max(size.width, size.height) * 0.7)
                )

                // Subtle CRT / FPV grid lines
                var scan = Path()
                for y in stride(from: 8.0, to: size.height, by: 8.0) {
                    scan.move(to: CGPoint(x: 0, y: y))
                    scan.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(scan, with: .color(Color.white.opacity(0.03)), lineWidth: 1)

                if showHorizon {
                    let cx = size.width * 0.5
                    let cy = size.height * 0.5
                    let r = -rollDeg * .pi / 180.0
                    let pitchOffset = min(max(pitchDeg, -30), 30) * 1.6

                    var ctx = context
                    ctx.translateBy(x: cx, y: cy + pitchOffset)
                    ctx.rotate(by: Angle(radians: r))

                    var horizon = Path()
                    horizon.move(to: CGPoint(x: -70, y: 0))
                    horizon.addLine(to: CGPoint(x: -18, y: 0))
                    horizon.move(to: CGPoint(x: 18, y: 0))
                    horizon.addLine(to: CGPoint(x: 70, y: 0))
                    // Pitch ladder ticks
                    for dy in [-24.0, 24.0] {
                        horizon.move(to: CGPoint(x: -32, y: dy))
                        horizon.addLine(to: CGPoint(x: -14, y: dy))
                        horizon.move(to: CGPoint(x: 14, y: dy))
                        horizon.addLine(to: CGPoint(x: 32, y: dy))
                    }
                    ctx.stroke(horizon, with: .color(Color.white.opacity(0.75)), lineWidth: 1.5)

                    // Fixed center crosshair
                    var cross = Path()
                    cross.move(to: CGPoint(x: cx - 10, y: cy))
                    cross.addLine(to: CGPoint(x: cx - 3, y: cy))
                    cross.move(to: CGPoint(x: cx + 3, y: cy))
                    cross.addLine(to: CGPoint(x: cx + 10, y: cy))
                    cross.move(to: CGPoint(x: cx, y: cy - 7))
                    cross.addLine(to: CGPoint(x: cx, y: cy + 7))
                    context.stroke(cross, with: .color(GCSAccent.skyLight), lineWidth: 2)
                }
            }

            VStack {
                HStack {
                    if showGPSSats {
                        osdBadge("GPS \(satsText) SAT", tint: GCSAccent.greenLight)
                    }
                    Spacer()
                    osdBadge("\(profile.title.uppercased()) · \(backendShortLabel)", tint: GCSAccent.skyLight)
                }
                Spacer()
                HStack {
                    if showSpeed {
                        osdBadge(spdLabel, tint: .white)
                    }
                    Spacer()
                    if showAltitude {
                        osdBadge(altLabel, tint: .white)
                    }
                }
                Spacer()
                HStack {
                    if showBattery {
                        osdBadge(String(format: "%.1f V  %@", volts, pct), tint: GCSAccent.amberLight)
                    }
                    Spacer()
                    if showMode {
                        osdBadge(modeText, tint: GCSAccent.skyLight)
                    }
                    Spacer()
                    osdBadge("HOME ↗ 124m", tint: Color.white.opacity(0.75))
                }
            }
            .padding(12)
        }
    }

    private func osdBadge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundColor(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
            )
    }
}

// MARK: - VTX Band & Power

struct VTXPage: View {
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var params: ParameterStore
    @Environment(\.gcsTheme) private var theme

    private enum VTXBand: String, CaseIterable, Identifiable {
        case A, B, E, F, R
        var id: String { rawValue }

        var label: String {
            switch self {
            case .A: return "Band A (Boscam A)"
            case .B: return "Band B (Boscam B)"
            case .E: return "Band E (Boscam E)"
            case .F: return "Band F (FatShark)"
            case .R: return "Band R (Raceband)"
            }
        }

        var frequenciesMHz: [Int] {
            switch self {
            case .A: return [5865, 5845, 5825, 5805, 5785, 5765, 5745, 5725]
            case .B: return [5733, 5752, 5771, 5790, 5809, 5828, 5847, 5866]
            case .E: return [5705, 5685, 5665, 5645, 5885, 5905, 5925, 5945]
            case .F: return [5740, 5760, 5780, 5800, 5820, 5840, 5860, 5880]
            case .R: return [5658, 5695, 5732, 5769, 5806, 5843, 5880, 5917]
            }
        }
    }

    private static let powerLevels = [25, 100, 200, 400, 800]

    @State private var staging = ParamStaging()
    /// VTX_OPTIONS bit 0 only, so the other bits are always taken from the vehicle at write time.
    @State private var pitEdit: Bool?
    // The band / channel last tapped. Some frequencies exist in two bands (5880 = F8 and R7).
    @State private var pickedBand: VTXBand = .R
    @State private var pickedChannel = 8
    @State private var confirmWrite = false
    @State private var note: String?

    private var hasVTXEnable: Bool { params.params["VTX_ENABLE"] != nil }
    private var hasVTXFreq: Bool { params.params["VTX_FREQ"] != nil }
    private var hasVTXPower: Bool { params.params["VTX_POWER"] != nil }
    private var hasVTXOptions: Bool { params.params["VTX_OPTIONS"] != nil }
    private var hasAnyParam: Bool { hasVTXEnable || hasVTXFreq || hasVTXPower || hasVTXOptions }

    private func vehicleValue(_ name: String) -> Float? { params.params[name]?.value }

    /// Staged edit, else the vehicle's value; nil while the parameter has not been received.
    private func shown(_ name: String) -> Int? { finiteInt(staging.value(name, vehicle: vehicleValue(name))) }

    private var selectedFreqMHz: Int? { shown("VTX_FREQ") }

    /// nil while the frequency is not loaded or is not in the band table (custom).
    private var selection: (band: VTXBand, channel: Int)? {
        guard let freq = selectedFreqMHz else { return nil }
        if pickedBand.frequenciesMHz[pickedChannel - 1] == freq { return (pickedBand, pickedChannel) }
        return Self.findBandChannel(for: freq)
    }

    private var band: VTXBand { selection?.band ?? pickedBand }

    private var frequencyText: String {
        guard let freq = selectedFreqMHz else { return "Not loaded" }
        guard let sel = selection else { return "Custom · \(freq) MHz" }
        return "\(sel.band.rawValue)\(sel.channel) · \(freq) MHz"
    }

    private var pitMode: Bool? {
        guard let opts = finiteInt(vehicleValue("VTX_OPTIONS")) else { return nil }
        return pitEdit ?? ((opts & 1) != 0)
    }

    private var outputText: String {
        if pitMode == true { return "PIT MODE" }
        return shown("VTX_POWER").map { "\($0) mW" } ?? "Not loaded"
    }

    private func powerChoices(including mw: Int) -> [Int] {
        if Self.powerLevels.contains(mw) { return Self.powerLevels }
        return (Self.powerLevels + [mw]).sorted()
    }

    private func pick(_ newBand: VTXBand, _ newChannel: Int) {
        pickedBand = newBand
        pickedChannel = newChannel
        staging.edit("VTX_FREQ", Float(newBand.frequenciesMHz[newChannel - 1]), vehicle: vehicleValue("VTX_FREQ"))
    }

    private func loadFromVehicle() {
        staging = ParamStaging()
        pitEdit = nil
        note = nil
    }

    private static func findBandChannel(for freqMHz: Int) -> (band: VTXBand, channel: Int)? {
        for b in VTXBand.allCases {
            if let idx = b.frequenciesMHz.firstIndex(of: freqMHz) {
                return (b, idx + 1)
            }
        }
        return nil
    }

    private var staged: [String: Float] {
        var out = staging.changes(vehicleValue)
        if let pit = pitEdit, let base = finiteInt(vehicleValue("VTX_OPTIONS")) {
            let next = (base & ~1) | (pit ? 1 : 0)
            if next != base { out["VTX_OPTIONS"] = Float(next) }
        }
        return out
    }

    var body: some View {
        Form {
            Section {
                Text("VTX band & power")
                    .font(.headline)
                    .accessibilityIdentifier("setup.vtx")
                if params.params.isEmpty {
                    Text("Waiting for parameters…")
                        .foregroundColor(theme.muted)
                } else if !hasVTXEnable && !hasVTXFreq {
                    Text("VTX_ENABLE and VTX_FREQ are not present on this vehicle's firmware.")
                        .font(.footnote)
                        .foregroundColor(theme.amberText)
                }

                Label("Never power a VTX without an antenna attached — transmitting without a load can permanently damage the RF amplifier.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(theme.amberText)
            }

            Section("Active Frequency & Output") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SELECTED FREQUENCY")
                            .font(.caption2.bold())
                            .foregroundColor(theme.muted)
                        Text(frequencyText)
                            .font(.system(.title3, design: .monospaced).bold())
                            .foregroundColor(theme.skyText)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("RF OUTPUT")
                            .font(.caption2.bold())
                            .foregroundColor(theme.muted)
                        Text(outputText)
                            .font(.system(.headline, design: .monospaced).bold())
                            .foregroundColor(pitMode == true ? theme.amberText : theme.greenText)
                    }
                }
                .padding(.vertical, 4)

                enableRow
            }

            Section("5.8 GHz Band & Channel (1–8)") {
                Picker("Band", selection: Binding(
                    get: { band },
                    set: { newBand in
                        pick(newBand, selection?.channel ?? pickedChannel)
                    }
                )) {
                    ForEach(VTXBand.allCases) { b in
                        Text(b.rawValue).tag(b)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(selectedFreqMHz == nil)

                Text(band.label)
                    .font(.caption)
                    .foregroundColor(theme.muted)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(1...8, id: \.self) { ch in
                        let freq = band.frequenciesMHz[ch - 1]
                        let isSelected = selection?.channel == ch
                        Button {
                            pick(band, ch)
                        } label: {
                            VStack(spacing: 2) {
                                Text("\(band.rawValue)\(ch)")
                                    .font(.system(.subheadline, design: .monospaced).bold())
                                Text("\(freq)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .opacity(0.85)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(isSelected ? GCSAccent.sky.opacity(0.25) : theme.input)
                            .foregroundColor(isSelected ? theme.skyText : theme.text)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(isSelected ? GCSAccent.sky : theme.border, lineWidth: isSelected ? 1.5 : 1)
                            )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(selectedFreqMHz == nil)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Transmit Power & Pit Mode") {
                powerRow
                pitRow
                Text("Pit mode limits RF output to ultra-low power on the bench so nearby pilots' goggles are not blasted and the VTX runs cooler.")
                    .font(.footnote)
                    .foregroundColor(theme.muted)
            }

            if hasAnyParam {
                Section {
                    Button {
                        confirmWrite = true
                    } label: {
                        Label("Write VTX settings", systemImage: "square.and.arrow.down")
                    }
                    .disabled(staged.isEmpty || vehicle.armed)
                    .writeLocked()

                    Button("Reload from vehicle") { loadFromVehicle() }

                    if let note {
                        Text(note)
                            .font(.footnote)
                            .foregroundColor(theme.muted)
                    }
                } footer: {
                    Text("Writes VTX_ENABLE, VTX_FREQ, VTX_POWER, and VTX_OPTIONS (preserving other option bits). A backup snapshot is saved before writing.")
                }
            }
        }
        .onReceive(params.$params) { latest in
            let next = staging.synced(isEmpty: latest.isEmpty) { latest[$0]?.value }
            if next != staging { staging = next }
            let bit = finiteInt(latest["VTX_OPTIONS"]?.value).map { ($0 & 1) != 0 }
            if pitEdit != nil && (latest.isEmpty || pitEdit == bit) { pitEdit = nil }
        }
        .onChange(of: vehicle.systemID) { _ in loadFromVehicle() }
        .confirmationDialog("Write \(staged.count) VTX parameter\(staged.count == 1 ? "" : "s")?", isPresented: $confirmWrite, titleVisibility: .visible) {
            Button("Write") {
                guard !vehicle.armed else {
                    note = "Not written: the vehicle is armed. Disarm first."
                    return
                }
                let count = staged.count
                guard params.setMany(staged, reason: "vtx") else {
                    note = "Not written: the vehicle is armed. Disarm first."
                    return
                }
                note = "Queued \(count) VTX parameter\(count == 1 ? "" : "s") (\(frequencyText)). Watch the Parameters banner for confirmation."
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Ensure an antenna is attached to the VTX before powering up. A backup snapshot will be saved first.")
        }
    }

    @ViewBuilder
    private var enableRow: some View {
        if let v = shown("VTX_ENABLE") {
            Toggle("Enable VTX (VTX_ENABLE)", isOn: Binding(
                get: { v != 0 },
                set: { staging.edit("VTX_ENABLE", $0 ? 1 : 0, vehicle: vehicleValue("VTX_ENABLE")) }
            ))
        } else {
            LabeledContent("VTX_ENABLE", value: "Not loaded")
                .foregroundColor(theme.muted)
        }
    }

    @ViewBuilder
    private var powerRow: some View {
        if let mw = shown("VTX_POWER") {
            Picker("Power (VTX_POWER)", selection: Binding(
                get: { mw },
                set: { staging.edit("VTX_POWER", Float($0), vehicle: vehicleValue("VTX_POWER")) }
            )) {
                ForEach(powerChoices(including: mw), id: \.self) { level in
                    Text("\(level) mW").tag(level)
                }
            }
            .pickerStyle(.segmented)
        } else {
            LabeledContent("Power (VTX_POWER)", value: "Not loaded")
                .foregroundColor(theme.muted)
        }
    }

    private var pitRow: some View {
        Toggle("Pit Mode — Bench Safety (VTX_OPTIONS bit 0)", isOn: Binding(
            get: { pitMode ?? false },
            set: { on in
                let bit = finiteInt(vehicleValue("VTX_OPTIONS")).map { ($0 & 1) != 0 }
                pitEdit = on == bit ? nil : on
            }
        ))
        .tint(GCSAccent.amber)
        .disabled(pitMode == nil)
    }
}
