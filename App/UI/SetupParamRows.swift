// Generic parameter rows and PWM bars of the Setup pages. Clean-room implementation from docs/cleanroom/Screen-SetupView.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

private enum ParamUnits {
    /// For names the downloaded documentation does not cover (it describes the latest release only, or was not downloaded).
    static let fallback: [String: String] = [
        "RNGFND1_MIN_CM": "cm", "RNGFND1_MAX_CM": "cm", "RNGFND1_GNDCLEAR": "cm",
        "RNGFND1_MIN": "m", "RNGFND1_MAX": "m", "RNGFND1_GNDCLR": "m",
        "TRIM_ARSPD_CM": "cm/s", "AIRSPEED_CRUISE": "m/s",
        "ARSPD_FBW_MIN": "m/s", "ARSPD_FBW_MAX": "m/s", "AIRSPEED_MIN": "m/s", "AIRSPEED_MAX": "m/s",
        "LIM_ROLL_CD": "cdeg", "LIM_PITCH_MAX": "cdeg", "ROLL_LIMIT_DEG": "deg", "PTCH_LIM_MAX_DEG": "deg",
        "FENCE_ALT_MAX": "m", "FENCE_RADIUS": "m", "FENCE_MARGIN": "m",
        "BATT_CAPACITY": "mAh", "BATT_ARM_VOLT": "V", "BATT_AMP_PERVLT": "A/V", "BATT_AMP_OFFSET": "V",
        "BATT_LOW_VOLT": "V", "BATT_CRT_VOLT": "V", "BATT_LOW_MAH": "mAh", "BATT_CRT_MAH": "mAh",
        "SURFACE_DEPTH": "cm", "FS_PRESS_MAX": "Pa", "FS_TEMP_MAX": "°C", "FS_PILOT_TIMEOUT": "s",
    ]

    static func unit(of name: String, meta: ParamMeta?) -> String? {
        if let u = meta?.units, !u.isEmpty { return u }
        return CopterParamNames.unit(of: name) ?? fallback[name]
    }
}

private struct PendingMark: View {
    let pending: Bool

    var body: some View {
        if pending {
            ProgressView().accessibilityLabel("Writing")
        }
    }
}

/// A value from a list. Without a list it is edited as a number.
struct ParamOptionRow: View {
    let name: String
    var showsHint = true
    @EnvironmentObject private var params: ParameterStore

    private struct Choice: Identifiable {
        let id: String
        let text: String
        let value: Float?
    }

    var body: some View {
        if let entry = params.params[name] {
            let listed = listedChoices
            if listed.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ParamNumberRow(name: name)
                    if showsHint && params.metadata.isEmpty {
                        Text("Value names appear after downloading the parameter descriptions (Planner settings or the Params screen).")
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
            } else {
                picker(current: ParamFile.formatValue(entry.value), listed: listed)
            }
        }
    }

    private var listedChoices: [Choice] {
        var seen = Set<String>()
        var out: [Choice] = []
        for option in params.metadata[name]?.values ?? [] {
            let value = Float(option.code)
            guard value.isFinite else { continue }
            let key = ParamFile.formatValue(value)
            if seen.insert(key).inserted { out.append(Choice(id: key, text: "\(key): \(option.label)", value: value)) }
        }
        return out
    }

    private func picker(current: String, listed: [Choice]) -> some View {
        var choices = listed
        if !choices.contains(where: { $0.id == current }) {
            choices.append(Choice(id: current, text: "\(current): (not in the list)", value: nil))
        }
        let pending = params.pendingNames.contains(name)
        let key: [AnyHashable] = [name, current, choices.map { $0.text }]
        let store = params
        let parameter = name
        return HStack {
            // BUG-040: an open menu must not be rebuilt by telemetry redraws.
            Steady(key: key) {
                Picker(selection: Binding(get: { current }, set: { picked in
                    guard picked != current, let value = choices.first(where: { $0.id == picked })?.value else { return }
                    store.set(parameter, value)
                })) {
                    ForEach(choices) { Text(verbatim: $0.text).tag($0.id) }
                } label: {
                    Text(verbatim: parameter)
                }
                .pickerStyle(.menu)
            }
            .equatable()
            .writeLocked()
            PendingMark(pending: pending)
        }
    }
}

/// The row that fits the parameter: value list, bit mask or number. Nothing if the vehicle does not report it.
struct ParamAutoRow: View {
    let name: String
    @EnvironmentObject private var params: ParameterStore

    var body: some View {
        if params.params[name] != nil {
            let meta = params.metadata[name]
            if !(meta?.values ?? []).isEmpty {
                ParamOptionRow(name: name)
            } else if !ParamBitsRow.usableBits(meta).isEmpty {
                ParamBitsRow(name: name)
            } else {
                ParamNumberRow(name: name)
            }
        }
    }
}

private struct ParamBitsRow: View {
    let name: String
    @EnvironmentObject private var params: ParameterStore
    @State private var note: String?

    static func usableBits(_ meta: ParamMeta?) -> [(bit: Int, label: String)] {
        var seen = Set<Int>()
        return (meta?.bits ?? []).compactMap { option in
            // FA-04: the downloaded file may hold anything.
            guard let bit = Int(exactly: option.code), (0...31).contains(bit), seen.insert(bit).inserted else { return nil }
            return (bit, option.label)
        }
    }

    var body: some View {
        if let entry = params.params[name] {
            let meta = params.metadata[name]
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(verbatim: "\(meta?.displayName ?? "Options") (\(name))").font(.subheadline.bold())
                    PendingMark(pending: params.pendingNames.contains(name))
                }
                if let mask = finiteUInt32(entry.value) {
                    ForEach(Self.usableBits(meta), id: \.bit) { item in
                        Toggle(isOn: binding(bit: item.bit, mask: mask)) { Text(verbatim: item.label) }
                            // The next mask is made from the confirmed one, so a second change has to wait for it.
                            .disabled(params.pendingNames.contains(name))
                            .writeLocked()
                    }
                } else {
                    Text(verbatim: "Value \(ParamFile.formatValue(entry.value)) is not a valid bit mask, so it cannot be edited here.")
                        .foregroundColor(.secondary)
                }
                if let note { Text(verbatim: note).font(.caption).foregroundColor(.secondary) }
            }
        }
    }

    private func binding(bit: Int, mask: UInt32) -> Binding<Bool> {
        Binding(get: { mask & (1 << bit) != 0 }, set: { on in
            guard let value = params.params[name]?.value, let current = finiteUInt32(value) else { return }
            let next = on ? current | (1 << bit) : current & ~(1 << bit)
            guard UInt32(exactly: Float(next)) == next else {
                note = "Not written: the mask \(String(next)) cannot be sent exactly as a parameter value."
                return
            }
            note = nil
            params.set(name, Float(next))
        })
    }
}

private struct ParamNumberRow: View {
    let name: String
    @EnvironmentObject private var params: ParameterStore
    @Environment(\.setupWriteLocked) private var locked
    @Environment(\.gcsTheme) private var theme
    @State private var text = ""

    private var reported: String { params.params[name].map { ParamFile.formatValue($0.value) } ?? "" }
    private var pending: Bool { params.pendingNames.contains(name) }

    /// The value to write, or nil when there is nothing valid and different to write.
    private var candidate: Float? {
        guard let typed = DecimalDraft.parse(text), let entry = params.params[name] else { return nil }
        let value = Float(typed)
        return value.isFinite && value != entry.value ? value : nil
    }

    var body: some View {
        if let entry = params.params[name] {
            let meta = params.metadata[name]
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "\(meta?.displayName.isEmpty == false ? meta?.displayName ?? "" : "Parameter") (\(name))")
                    .font(.subheadline.bold())
                HStack(spacing: 8) {
                    TextField("value", text: $text)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                        .frame(maxWidth: 140)
                        .accessibilityLabel(name)
                        .onSubmit(write)
                        .writeLocked()
                    if let unit = ParamUnits.unit(of: name, meta: meta) {
                        Text(verbatim: unit).foregroundColor(.secondary)
                    }
                    PendingMark(pending: pending)
                    Spacer(minLength: 0)
                    Button("Write", action: write)
                        .buttonStyle(GCSButtonStyle(.primary))
                        .disabled(candidate == nil || pending)
                        .writeLocked()
                }
                detail(entry.value, meta: meta)
            }
            .onAppear { text = reported }
            .onChange(of: reported) { text = $0 }
            // A refused or unanswered write must not leave the typed number looking as if it were set.
            .onChange(of: pending) { busy in if !busy { text = reported } }
        }
    }

    private func detail(_ value: Float, meta: ParamMeta?) -> some View {
        var line = "On vehicle: \(ParamFile.formatValue(value))"
        var outside = false
        if let range = meta?.range {
            line += "   range \(ParamFile.formatValue(Float(range.lowerBound))) to \(ParamFile.formatValue(Float(range.upperBound)))"
            outside = !range.contains(Double(value))
        }
        return Text(verbatim: outside ? line + " (outside)" : line)
            .font(.caption)
            .foregroundColor(outside ? theme.amberText : theme.muted)
    }

    private func write() {
        guard !locked, !pending, let value = candidate else { return }
        params.set(name, value)
        if !params.pendingNames.contains(name) { text = reported }
    }
}

/// Attribution, shown once on a page that displays downloaded descriptions (LIC-03).
struct SetupDocsFooter: View {
    @EnvironmentObject private var params: ParameterStore

    var body: some View {
        if !params.metadata.isEmpty {
            Section { ParamDocsAttribution() }
        }
    }
}

/// A PWM value in µs over 800...2200.
struct PWMBar: View {
    let value: UInt16

    private var hasValue: Bool { value != 0 && value != UInt16.max }

    var body: some View {
        HStack(spacing: 8) {
            ProgressView(value: hasValue ? min(max((Double(value) - 800) / 1400, 0), 1) : 0)
            // BUG-036: String(), because Text interpolation would add a thousands separator.
            Text(verbatim: hasValue ? String(value) : "–")
                .monospacedDigit()
                .frame(width: 48, alignment: .trailing)
        }
    }
}

/// The live value of one output. Its own view so that only it redraws with the servo stream (BUG-037, BUG-040).
struct ServoOutputBar: View {
    let output: Int
    @EnvironmentObject private var fast: FastTelemetry

    var body: some View {
        PWMBar(value: output >= 1 && output <= fast.servoOutputs.count ? fast.servoOutputs[output - 1] : 0)
    }
}
