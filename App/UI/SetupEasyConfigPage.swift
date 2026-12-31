// Design source: gui.md §5.2 `easyconfig` ("Easy Configuration", Betaflight Configurator tab) and
// prototype/ipad-gcs-ui.html (`#setup-easyconfig`). Parameter edits are staged locally in `@State` and written
// together via `ParameterStore.setMany` (which automatically snapshots a pre-write backup first).

import MAVLinkKit
import SwiftUI

struct EasyConfigPage: View {
    @EnvironmentObject var params: ParameterStore
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var commands: CommandCenter
    @Environment(\.gcsTheme) private var theme

    private struct GuidedStep: Identifiable {
        let title: String
        let stepId: String
        var id: String { stepId }
    }

    private static let guidedSteps: [GuidedStep] = [
        GuidedStep(title: "Pre-Arm", stepId: "prearm"),
        GuidedStep(title: "Easy Config", stepId: "easyconfig"),
        GuidedStep(title: "3D Align", stepId: "alignment"),
        GuidedStep(title: "Motor Dir", stepId: "motordir"),
        GuidedStep(title: "Rates", stepId: "rates"),
    ]

    private static let systemParams = [
        "SCHED_LOOP_RATE", "INS_GYRO_RATE", "COMPASS_USE", "BARO_PRIMARY", "NTF_BUZZ_TYPES",
    ]
    private static let safetyParams = [
        "ARMING_SKIPCHK", "ARMING_CHECK", "FENCE_ENABLE", "FENCE_ALT_MAX", "FS_THR_ENABLE", "RTL_ALT_M", "RTL_ALT",
        "BATT_LOW_VOLT", "BATT_CRT_VOLT",
    ]

    /// The user's edits only, so a value the vehicle sends late (or changes) is never staged by itself.
    @State private var staging = ParamStaging()
    @State private var confirmWrite = false
    @State private var confirmReboot = false
    @State private var note: String?

    private var hasSystemSection: Bool { Self.systemParams.contains { params.params[$0] != nil } }
    private var hasSafetySection: Bool { Self.safetyParams.contains { params.params[$0] != nil } }

    /// Discards unapplied edits.
    private func loadFromVehicle() {
        staging = ParamStaging()
        note = nil
    }

    private func vehicleValue(_ name: String) -> Float? { params.params[name]?.value }
    private func reported(_ name: String) -> Bool { params.params[name] != nil }

    private func stage(_ name: String, _ value: Double) {
        guard value.isFinite, abs(value) < 1_000_000 else { return }
        staging.edit(name, Float(value), vehicle: vehicleValue(name))
    }

    private func doubleValue(_ name: String, default fallback: Double) -> Double {
        if let f = staging.value(name, vehicle: vehicleValue(name)), f.isFinite, abs(f) < 1_000_000 { return Double(f) }
        return fallback
    }

    private func intValue(_ name: String, default fallback: Int) -> Int {
        finiteInt(Float(doubleValue(name, default: Double(fallback)))) ?? fallback
    }

    private func doubleBinding(_ name: String, default fallback: Double) -> Binding<Double> {
        Binding(
            get: { doubleValue(name, default: fallback) },
            set: { stage(name, $0) }
        )
    }

    private func intBinding(_ name: String, default fallback: Int) -> Binding<Int> {
        Binding(
            get: { intValue(name, default: fallback) },
            set: { stage(name, Double($0)) }
        )
    }

    private func boolBinding(_ name: String) -> Binding<Bool> {
        Binding(
            get: { doubleValue(name, default: 0) != 0 },
            set: { stage(name, Double(ParamStaging.switched(on: $0, vehicle: vehicleValue(name)))) }
        )
    }

    private func bit0Binding(_ name: String) -> Binding<Bool> {
        Binding(
            get: {
                let mask = finiteUInt32(Float(doubleValue(name, default: 0))) ?? 0
                return (mask & 1) != 0
            },
            set: { enabled in
                let mask = finiteUInt32(Float(doubleValue(name, default: 0))) ?? 0
                stage(name, Double(enabled ? (mask | 1) : (mask & ~UInt32(1))))
            }
        )
    }

    /// Staged changes that differ from the current vehicle parameters.
    private var staged: [String: Float] { staging.changes(vehicleValue) }

    @ViewBuilder
    private var armingRow: some View {
        if let arming = ArmingParam.reported(reported) {
            armingToggle(arming)
        } else {
            LabeledContent("Pre-arm checks", value: "Not reported by vehicle")
                .foregroundColor(.secondary)
        }
    }

    private func armingToggle(_ arming: ArmingParam) -> some View {
        let name = arming.rawValue
        let raw = staging.value(name, vehicle: vehicleValue(name)) ?? 0
        let allRun = arming.allChecksRun(raw)
        // With ARMING_SKIPCHK the switch can only restore all checks (or undo that), never skip them.
        let locked = arming.value(allChecks: false) == nil && arming.allChecksRun(vehicleValue(name) ?? 0)
        let isOn = Binding<Bool>(
            get: { allRun },
            set: { on in
                if let v = arming.value(allChecks: on) ?? vehicleValue(name) { stage(name, Double(v)) }
            }
        )
        return Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text("All pre-arm checks (\(name))")
                armingCaption(arming, raw: raw)
            }
        }
        .disabled(locked)
    }

    @ViewBuilder
    private func armingCaption(_ arming: ArmingParam, raw: Float) -> some View {
        let number = finiteInt(raw) ?? 0
        if arming == .skip {
            if number != 0 {
                Text("Some checks are skipped (bitmask \(number))")
                    .font(.caption)
                    .foregroundColor(theme.amberText)
            } else {
                Text("No checks skipped. Edit ARMING_SKIPCHK in Parameters to skip one.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        } else if number == 0 {
            Text("Disabled (0) — bench testing only")
                .font(.caption)
                .foregroundColor(theme.amberText)
        } else if number != 1 {
            Text("Custom bitmask: \(number)")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    @ViewBuilder
    private var rtlRow: some View {
        if let rtl = RTLAltitudeParam.reported(reported) {
            decimalRow("RTL altitude (\(rtl.name))", name: rtl.name, unit: rtl.unit, default: 0, maxFractionDigits: rtl.fractionDigits)
        } else {
            LabeledContent("RTL altitude", value: "Not reported by vehicle")
                .foregroundColor(.secondary)
        }
    }

    var body: some View {
        Form {
            Section {
                Text("Easy configuration")
                    .font(.headline)
                    .accessibilityIdentifier("setup.easyconfig")
                guidedFlowStrip
                if params.params.isEmpty {
                    Text("Waiting for parameters…")
                        .foregroundColor(.secondary)
                } else if !hasSystemSection && !hasSafetySection {
                    Text("None of the Easy Configuration parameters exist on this vehicle.")
                        .foregroundColor(.secondary)
                }
            } footer: {
                Text("Toggles and fields are staged locally until you tap Write. A parameter backup is saved automatically before writing.")
            }

            if hasSystemSection {
                Section("System & Sensors (staged)") {
                    if params.params["SCHED_LOOP_RATE"] != nil {
                        let loopRate = intValue("SCHED_LOOP_RATE", default: 400)
                        LabeledContent("PID loop rate (SCHED_LOOP_RATE)") {
                            Steady(key: [loopRate]) {
                                Picker("PID loop rate", selection: intBinding("SCHED_LOOP_RATE", default: 400)) {
                                    Text("300 Hz").tag(300)
                                    Text("400 Hz").tag(400)
                                    if loopRate != 300 && loopRate != 400 {
                                        Text("Other (\(loopRate) Hz)").tag(loopRate)
                                    } else {
                                        Text("Other (200 Hz)").tag(200)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                            }
                            .equatable()
                        }
                        if loopRate != 300 && loopRate != 400 {
                            HStack {
                                Text("Custom loop rate")
                                Spacer()
                                DecimalField("Hz", value: doubleBinding("SCHED_LOOP_RATE", default: Double(loopRate)), maxFractionDigits: 0)
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 80)
                                Text("Hz").foregroundColor(.secondary)
                            }
                        }
                    }
                    if params.params["INS_GYRO_RATE"] != nil {
                        let gyroRate = intValue("INS_GYRO_RATE", default: 0)
                        LabeledContent("Gyro rate (INS_GYRO_RATE)") {
                            Steady(key: [gyroRate]) {
                                Picker("Gyro rate", selection: intBinding("INS_GYRO_RATE", default: 0)) {
                                    Text("1 kHz").tag(0)
                                    Text("2 kHz").tag(1)
                                    Text("4 kHz").tag(2)
                                    if gyroRate < 0 || gyroRate > 2 {
                                        Text("Custom (\(gyroRate))").tag(gyroRate)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                            }
                            .equatable()
                        }
                    }
                    if params.params["COMPASS_USE"] != nil {
                        Toggle("Use compass (COMPASS_USE)", isOn: boolBinding("COMPASS_USE"))
                    }
                    if params.params["BARO_PRIMARY"] != nil {
                        let baro = intValue("BARO_PRIMARY", default: 0)
                        LabeledContent("Primary barometer (BARO_PRIMARY)") {
                            Steady(key: [baro]) {
                                Picker("Primary barometer", selection: intBinding("BARO_PRIMARY", default: 0)) {
                                    Text("0").tag(0)
                                    Text("1").tag(1)
                                    if baro != 0 && baro != 1 {
                                        Text("\(baro)").tag(baro)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                            }
                            .equatable()
                        }
                    }
                    if params.params["NTF_BUZZ_TYPES"] != nil {
                        Toggle("Buzzer enabled (NTF_BUZZ_TYPES)", isOn: bit0Binding("NTF_BUZZ_TYPES"))
                    }
                }
            }

            if hasSafetySection {
                Section("Safety & Failsafe essentials (staged)") {
                    armingRow
                    if params.params["FENCE_ENABLE"] != nil {
                        Toggle("Geofence enabled (FENCE_ENABLE)", isOn: boolBinding("FENCE_ENABLE"))
                    }
                    if params.params["FENCE_ALT_MAX"] != nil {
                        decimalRow("Max altitude (FENCE_ALT_MAX)", name: "FENCE_ALT_MAX", unit: "m", default: 100)
                    }
                    if params.params["FS_THR_ENABLE"] != nil {
                        Toggle("Throttle failsafe (FS_THR_ENABLE)", isOn: boolBinding("FS_THR_ENABLE"))
                    }
                    rtlRow
                    if params.params["BATT_LOW_VOLT"] != nil {
                        decimalRow("Low battery voltage (BATT_LOW_VOLT)", name: "BATT_LOW_VOLT", unit: "V", default: 10.5, maxFractionDigits: 2)
                    }
                    if params.params["BATT_CRT_VOLT"] != nil {
                        decimalRow("Critical battery voltage (BATT_CRT_VOLT)", name: "BATT_CRT_VOLT", unit: "V", default: 10.0, maxFractionDigits: 2)
                    }
                }
            }

            Section("Actions") {
                Button {
                    confirmWrite = true
                } label: {
                    Label("Write \(staged.count) change\(staged.count == 1 ? "" : "s")", systemImage: "square.and.arrow.down")
                }
                .disabled(staged.isEmpty || vehicle.armed)
                .writeLocked()

                Button("Reload from vehicle") {
                    loadFromVehicle()
                }

                Button(role: .destructive) {
                    confirmReboot = true
                } label: {
                    Label("Reboot autopilot", systemImage: "arrow.clockwise")
                }
                .disabled(!commands.isAttached || vehicle.armed)
                .writeLocked()

                if let note {
                    Text(note)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
        }
        .onReceive(params.$params) { latest in
            let next = staging.synced(isEmpty: latest.isEmpty) { latest[$0]?.value }
            if next != staging { staging = next }
        }
        .onChange(of: vehicle.systemID) { _ in loadFromVehicle() }
        .confirmationDialog(
            "Write \(staged.count) Easy Config parameter\(staged.count == 1 ? "" : "s")?",
            isPresented: $confirmWrite,
            titleVisibility: .visible
        ) {
            Button("Write") {
                // P-11: the vehicle may have armed while the dialog was open.
                guard !vehicle.armed else {
                    note = "Not written: the vehicle is armed. Disarm first."
                    return
                }
                let changes = staged
                guard !changes.isEmpty else { return }
                guard params.setMany(changes, reason: "easyconfig") else {
                    note = "Not written: the vehicle is armed. Disarm first."
                    return
                }
                note = "Writing \(changes.count) parameter\(changes.count == 1 ? "" : "s"). A backup was saved first."
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(changeList + "\n\nA backup of the current parameters is saved automatically before writing. Some sensor or loop-rate changes need an autopilot reboot to take effect.")
        }
        .confirmationDialog("Reboot autopilot?", isPresented: $confirmReboot, titleVisibility: .visible) {
            Button("Reboot", role: .destructive) {
                guard !vehicle.armed else {
                    note = "Cannot reboot while armed. Disarm first."
                    return
                }
                guard commands.isAttached else { return }
                commands.command(246, params: [1, 0, 0, 0], label: "Reboot autopilot")
                note = "Reboot command sent."
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The flight controller will restart and telemetry will briefly disconnect.")
        }
    }

    /// "FS_THR_ENABLE: 3 → 0", one line each.
    private var changeList: String {
        func text(_ v: Float?) -> String { v.map { String(format: "%g", $0) } ?? "?" }
        return staged.sorted { $0.key < $1.key }
            .map { "\($0.key): \(text(vehicleValue($0.key))) \u{2192} \(text($0.value))" }.joined(separator: "\n")
    }

    private var guidedFlowStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.guidedSteps) { step in
                    let isCurrent = step.stepId == "easyconfig"
                    Button {
                        AppNavigation.shared.requestedSetupPage = step.stepId
                    } label: {
                        HStack(spacing: 5) {
                            if isCurrent {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption2)
                            }
                            Text(step.title)
                                .font(.caption.weight(isCurrent ? .bold : .semibold))
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .foregroundColor(isCurrent ? theme.skyText : theme.text)
                        .background(
                            Capsule()
                                .fill(isCurrent ? GCSAccent.sky.opacity(0.2) : theme.chip)
                        )
                        .overlay(
                            Capsule()
                                .stroke(isCurrent ? GCSAccent.sky : theme.border, lineWidth: 1)
                        )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("setup.easyconfig.step.\(step.stepId)")
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func decimalRow(_ title: String, name: String, unit: String, default fallback: Double, maxFractionDigits: Int = 1) -> some View {
        HStack {
            Text(title)
            Spacer()
            DecimalField(unit, value: doubleBinding(name, default: fallback), maxFractionDigits: maxFractionDigits)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
            if !unit.isEmpty {
                Text(unit).foregroundColor(.secondary)
            }
        }
    }
}
