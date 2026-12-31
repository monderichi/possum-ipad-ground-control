// Design source: gui.md §5.2 `rates` ("Rates Curve & Presets", Betaflight rates tab) and ArduCopter Acro mode
// (ACRO_RP_RATE, ACRO_Y_RATE, ACRO_RP_EXPO, ACRO_Y_EXPO) plus the max lean angle: ATC_ANGLE_MAX (degrees) from ArduCopter 4.7,
// ANGLE_MAX (centidegrees) before. The curve follows ArduPilot's
// AC_AttitudeControl::input_expo (AP_Math/control.cpp): rate = maxRate * (1 - expo) * x / (1 - expo * |x|), x = stick deflection
// 0...1 (P-05: this was a cubic before; see MAVLinkKit RateCurve).
// Edits are staged on the iPad and written together with one "Write" (nothing is sent while you move a slider).

import MAVLinkKit
import SwiftUI

struct RatesPage: View {
    @EnvironmentObject var params: ParameterStore
    @EnvironmentObject var vehicle: VehicleModel

    @State private var rpRate = 360.0
    @State private var yRate = 202.5
    @State private var rpExpo = 0.3
    @State private var yExpo = 0.0
    @State private var angleMax = 30.0 // degrees, whatever unit the vehicle uses
    @State private var loaded = false
    /// Values read from the vehicle or set by the user. The others show a placeholder and are never written: the lean
    /// angle can arrive after the page opened, and any value can arrive broken (NaN, inf, 1e20).
    @State private var known: Set<String> = []
    @State private var confirm = false
    @State private var note: String?
    @State private var presetCategory: PresetFilter = .all

    private enum PresetCategory: String {
        case tuning = "Tuning"
        case link = "Link"
        case safety = "Safety"
    }

    private enum PresetFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case tuning = "Tuning"
        case link = "Link"
        case safety = "Safety"
        var id: String { rawValue }

        func matches(_ category: PresetCategory) -> Bool {
            switch self {
            case .all: return true
            case .tuning: return category == .tuning
            case .link: return category == .link
            case .safety: return category == .safety
            }
        }
    }

    private struct Preset: Identifiable {
        let name: String
        let category: PresetCategory
        let rp: Double, y: Double, expo: Double, angle: Double
        var id: String { name }
    }

    // ArduPilot defaults are ACRO_RP_RATE 360, ACRO_Y_RATE 202.5, ACRO_RP_EXPO 0.3, ACRO_Y_EXPO 0, max lean angle 30 deg.
    private let presets: [Preset] = [
        Preset(name: "Gentle", category: .safety, rp: 90, y: 90, expo: 0.3, angle: 25),
        Preset(name: "Normal (ArduPilot defaults)", category: .tuning, rp: 360, y: 202.5, expo: 0.3, angle: 30),
        Preset(name: "Sport", category: .tuning, rp: 540, y: 270, expo: 0.2, angle: 55),
        Preset(name: "ELRS 250Hz / 500Hz Crisp", category: .link, rp: 420, y: 240, expo: 0.25, angle: 45),
        Preset(name: "Long-Range + Safe RTH", category: .safety, rp: 180, y: 120, expo: 0.4, angle: 30),
    ]

    private var filteredPresets: [Preset] {
        presets.filter { presetCategory.matches($0.category) }
    }

    private static let names = ["ACRO_RP_RATE", "ACRO_Y_RATE", "ACRO_RP_EXPO", "ACRO_Y_EXPO"]
    private var available: Bool { Self.names.allSatisfy { params.params[$0] != nil } }
    /// ATC_ANGLE_MAX or ANGLE_MAX, with its unit; nil hides the lean angle and keeps the rest of the page.
    private var leanAngle: ReportedCopterParam? { CopterParamNames.reported("ANGLE_MAX") { params.params[$0] != nil } }

    /// Key of the lean angle in `known`, whichever name the vehicle uses.
    private static let angleKey = "angle"

    /// A finite value in a sane range, or nil.
    private func vehicleValue(_ n: String) -> Double? {
        guard let f = params.params[n]?.value, f.isFinite, abs(f) < 1_000_000 else { return nil }
        return Double(f)
    }

    /// The vehicle's lean angle in degrees; nil while it has not been received or is broken.
    private var vehicleAngle: Double? { leanAngle.flatMap { a in vehicleValue(a.name).map { $0 / a.scale } } }

    private func loadFromVehicle() {
        // NT-03: a NaN/Inf/1e20 ACRO_*_RATE (corrupt or hostile PARAM_VALUE) crashed the curve label (Int(top)) and the
        // sliders: only finite values in a sane range are taken from the vehicle; otherwise the defaults stay.
        known = []
        func load(_ n: String, _ into: (Double) -> Void) {
            if let x = vehicleValue(n) { into(x); known.insert(n) }
        }
        load("ACRO_RP_RATE") { rpRate = $0 }
        load("ACRO_Y_RATE") { yRate = $0 }
        load("ACRO_RP_EXPO") { rpExpo = $0 }
        load("ACRO_Y_EXPO") { yExpo = $0 }
        if let x = vehicleAngle { angleMax = x; known.insert(Self.angleKey) }
        loaded = true
        note = nil
    }

    /// Staged values that differ from the vehicle. Never a placeholder: see `known`.
    private var staged: [String: Float] {
        var out: [String: Float] = [:]
        func put(_ n: String, _ v: Double, key: String? = nil) {
            guard known.contains(key ?? n), let cur = params.params[n] else { return }
            let f = Float(v)
            if !cur.value.isFinite || abs(cur.value - f) > 0.0005 { out[n] = f }
        }
        put("ACRO_RP_RATE", max(1, rpRate))
        put("ACRO_Y_RATE", max(1, yRate))
        put("ACRO_RP_EXPO", rpExpo)
        put("ACRO_Y_EXPO", yExpo)
        if let a = leanAngle { put(a.name, a.scale == 1 ? angleMax : (angleMax * a.scale).rounded(), key: Self.angleKey) }
        return out
    }

    /// ArduPilot acro expo (see header). x in 0...1. P-05: uses the real input_expo formula.
    private static func rate(_ x: Double, max: Double, expo: Double) -> Double {
        RateCurve.rate(x, maxRate: max, expo: expo)
    }

    var body: some View {
        Form {
            Section {
                Text("Rates & expo").font(.headline).accessibilityIdentifier("setup.rates")
                if params.params.isEmpty {
                    Text("Waiting for parameters…").foregroundColor(.secondary)
                } else if !available {
                    Text("This firmware does not have all of \(Self.names.joined(separator: ", ")).").foregroundColor(.orange)
                }
            }
            if available {
                Section("Stick deflection to rotation rate") {
                    curve.frame(height: 220).padding(.vertical, 4)
                    HStack(spacing: 16) {
                        Label("Roll / pitch", systemImage: "circle.fill").foregroundColor(.blue)
                        Label("Yaw", systemImage: "circle.fill").foregroundColor(.orange)
                    }.font(.caption)
                    LabeledContent("Roll/pitch at 50 % / 100 % stick",
                                   value: String(format: "%.0f / %.0f deg/s", Self.rate(0.5, max: rpRate, expo: rpExpo), rpRate))
                    LabeledContent("Yaw at 50 % / 100 % stick",
                                   value: String(format: "%.0f / %.0f deg/s", Self.rate(0.5, max: yRate, expo: yExpo), yRate))
                }
                Section("Presets (stage values only, nothing is written)") {
                    Picker("Category", selection: $presetCategory) {
                        ForEach(PresetFilter.allCases) { c in
                            Text(c.rawValue).tag(c)
                        }
                    }
                    .pickerStyle(.segmented)
                    ForEach(filteredPresets) { p in
                        Button("\(p.name): roll/pitch \(Int(p.rp)), yaw \(ParamFile.formatValue(Float(p.y))), expo \(ParamFile.formatValue(Float(p.expo)))"
                               + (leanAngle == nil ? "" : ", angle \(Int(p.angle))°")) {
                            rpRate = p.rp; yRate = p.y; rpExpo = p.expo; yExpo = 0
                            known.formUnion(Self.names)
                            if leanAngle != nil { angleMax = p.angle; known.insert(Self.angleKey) }
                        }
                    }
                }
                Section("Acro (staged)") {
                    sliderRow("Roll/pitch rate (ACRO_RP_RATE)", "ACRO_RP_RATE", $rpRate, 0...1080, 2.5, "deg/s", "%.1f")
                    sliderRow("Yaw rate (ACRO_Y_RATE)", "ACRO_Y_RATE", $yRate, 0...360, 2.5, "deg/s", "%.1f")
                    sliderRow("Roll/pitch expo (ACRO_RP_EXPO)", "ACRO_RP_EXPO", $rpExpo, -0.5...0.95, 0.05, "", "%.2f")
                    sliderRow("Yaw expo (ACRO_Y_EXPO)", "ACRO_Y_EXPO", $yExpo, -1...0.95, 0.05, "", "%.2f")
                }
                if let a = leanAngle {
                    Section("Self-levelling modes (staged)") {
                        sliderRow("Max lean angle (\(a.name))", Self.angleKey, $angleMax, 10...80, 1, "deg", "%.0f")
                    }
                }
                Section {
                    Button {
                        confirm = true
                    } label: { Label("Write \(staged.count) change\(staged.count == 1 ? "" : "s")", systemImage: "square.and.arrow.down") }
                        .disabled(staged.isEmpty || vehicle.armed) // gui.md §5.1
                    Button("Reload from vehicle") { loadFromVehicle() }
                    if let note { Text(note).font(.footnote).foregroundColor(.secondary) }
                } footer: {
                    Text("Roll/pitch and yaw rates apply in Acro mode. The max lean angle applies in every self-levelling mode. A backup of the current values is saved before writing.")
                }
            }
        }
        .onAppear { if !loaded && available { loadFromVehicle() } }
        .onChange(of: available) { ok in if ok && !loaded { loadFromVehicle() } }
        .onChange(of: vehicleAngle) { x in // the lean angle arrived after the page opened
            if loaded, let x, !known.contains(Self.angleKey) { angleMax = x; known.insert(Self.angleKey) }
        }
        .confirmationDialog("Write \(staged.count) rate parameters?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Write") {
                // P-11: the vehicle may have armed while the dialog was open.
                guard !vehicle.armed else { note = "Not written: the vehicle is armed. Disarm first."; return }
                let n = staged.count
                guard params.setMany(staged, reason: "rates") else { // gui.md §5.2: snapshots first
                    note = "Not written: the vehicle is armed. Disarm first."; return
                }
                note = "Writing \(n) parameters. Watch the Parameters banner for confirmation."
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The values go to the vehicle immediately. Check them in a safe place before flying.")
        }
    }

    private func sliderRow(_ title: String, _ key: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                           _ step: Double, _ unit: String, _ format: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(known.contains(key) ? String(format: format, value.wrappedValue) + (unit.isEmpty ? "" : " " + unit) : "not read")
                    .monospacedDigit()
            }
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0; known.insert(key) }), in: range, step: step)
        }
    }

    private var curve: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let top = max(rpRate, yRate, 1)
            ZStack(alignment: .topLeading) {
                Path { p in
                    for i in 0...4 {
                        let x = w * CGFloat(i) / 4, y = h * CGFloat(i) / 4
                        p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: h))
                        p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: w, y: y))
                    }
                }
                .stroke(Color.gray.opacity(0.3), lineWidth: 1)
                curvePath(w: w, h: h, top: top, max: rpRate, expo: rpExpo).stroke(Color.blue, lineWidth: 2.5)
                curvePath(w: w, h: h, top: top, max: yRate, expo: yExpo).stroke(Color.orange, lineWidth: 2.5)
                Text("\(top.isFinite && top < 1e9 ? Int(top) : 0) deg/s").font(.caption2).foregroundColor(.secondary).padding(3)
                Text("stick 100 %").font(.caption2).foregroundColor(.secondary).padding(3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
    }

    private func curvePath(w: CGFloat, h: CGFloat, top: Double, max maxRate: Double, expo: Double) -> Path {
        Path { p in
            let steps = 40
            for i in 0...steps {
                let x = Double(i) / Double(steps)
                let r = Self.rate(x, max: maxRate, expo: expo)
                let pt = CGPoint(x: w * CGFloat(x), y: h - h * CGFloat(max(0, r) / top))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
        }
    }
}
