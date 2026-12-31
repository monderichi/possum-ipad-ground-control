// Servo outputs, other calibrations, compass calibration at a known heading and app settings. Clean-room implementation from docs/cleanroom/Screen-SetupExtraPages.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

// MARK: - Servo outputs

struct ServoPage: View {
    @EnvironmentObject private var params: ParameterStore

    private var outputs: [Int] {
        (1...16).filter { params.params["SERVO\($0)_FUNCTION"] != nil }
    }

    var body: some View {
        SetupForm {
            Section {
                Text("Numbers are written on Return, function and reverse at once. A function change may need a reboot.")
                    .font(.footnote)
                if params.params.isEmpty {
                    Text("Waiting for parameters…").foregroundColor(.secondary)
                } else if outputs.isEmpty {
                    Text("This vehicle reports no servo outputs.").foregroundColor(.secondary)
                }
            }
            ForEach(outputs, id: \.self) { ServoCard(output: $0) }
            SetupDocsFooter()
        }
    }
}

private struct ServoCard: View {
    let output: Int
    @EnvironmentObject private var params: ParameterStore

    var body: some View {
        let reversed = "SERVO\(output)_REVERSED"
        Section("Output \(output)") {
            ServoOutputBar(output: output)
            ParamOptionRow(name: "SERVO\(output)_FUNCTION", showsHint: false)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(["MIN", "TRIM", "MAX"], id: \.self) { suffix in
                    ServoNumberField(name: "SERVO\(output)_\(suffix)", caption: suffix.capitalized)
                }
                if let entry = params.params[reversed] {
                    HStack {
                        Text("Reversed").font(.caption)
                        Toggle(isOn: Binding(get: { entry.value != 0 }, set: { params.set(reversed, $0 ? 1 : 0) })) {
                            Text(verbatim: reversed)
                        }
                        .labelsHidden()
                        .writeLocked()
                        if params.pendingNames.contains(reversed) { ProgressView() }
                    }
                }
            }
        }
    }
}

private struct ServoNumberField: View {
    let name: String
    let caption: String
    @EnvironmentObject private var params: ParameterStore
    @Environment(\.setupWriteLocked) private var locked
    @State private var text = ""
    @FocusState private var focused: Bool

    private var reported: String { params.params[name].map { ParamFile.formatValue($0.value) } ?? "" }

    var body: some View {
        if let entry = params.params[name] {
            HStack(spacing: 4) {
                Text(verbatim: caption).font(.caption)
                TextField(caption, text: $text)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .frame(width: 76)
                    .focused($focused)
                    .accessibilityLabel(name)
                    .onSubmit { submit(entry.value) }
                    .writeLocked()
                if params.pendingNames.contains(name) { ProgressView() }
            }
            .onAppear { text = reported }
            .onChange(of: reported) { text = $0 }
            // Nothing unwritten may stay on screen as if it were set.
            .onChange(of: focused) { if !$0 { text = reported } }
            .onChange(of: locked) { _ in text = reported }
        }
    }

    private func submit(_ current: Float) {
        if !locked, let typed = DecimalDraft.parse(text) {
            let value = Float(typed)
            if value.isFinite && value != current { params.set(name, value) }
        }
        text = reported
    }
}

// MARK: - Other calibrations

struct OtherCalPage: View {
    @EnvironmentObject private var params: ParameterStore
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var calibration: CalibrationStore

    var body: some View {
        SetupForm {
            section("Gyroscopes", "Keep the vehicle completely still for a few seconds.", "Calibrate gyroscopes") {
                calibration.calibrateGyro()
            }
            section("Barometer", "On the ground, before arming. This sets the ground pressure.", "Calibrate barometer") {
                calibration.calibrateBaro()
            }
            if let type = params.params["ARSPD_TYPE"]?.value, type != 0 {
                section("Airspeed", "First cover the pitot tube from the wind.", "Calibrate airspeed") {
                    calibration.calibrateAirspeed()
                }
            }
            RecentMessagesSection()
        }
    }

    private func section(_ title: String, _ instruction: String, _ button: String, _ action: @escaping () -> Void) -> some View {
        Section(title) {
            Text(verbatim: instruction)
            Button(button) { if !vehicle.armed { action() } }
                .buttonStyle(GCSButtonStyle(.primary))
                .disabled(vehicle.armed)
                .writeLocked()
        }
    }
}

// MARK: - Compass calibration at a known heading

struct FixedYawCalSection: View {
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var calibration: CalibrationStore

    @State private var heading = 0.0
    @State private var valid = true
    @State private var loaded = false

    /// Rounded to 0.1 and then brought into 0 <= h < 360 (in this order: 359.96 must give 0).
    private static func normalised(_ degrees: Double) -> Double {
        guard degrees.isFinite else { return 0 }
        var result = ((degrees * 10).rounded() / 10).truncatingRemainder(dividingBy: 360)
        if result < 0 { result += 360 }
        return result < 360 ? result : 0
    }

    private var ready: Bool {
        !vehicle.armed && vehicle.position != nil && valid && heading >= 0 && heading < 360
    }

    var body: some View {
        Section("Calibration at a known heading (large vehicles)") {
            Text("For vehicles too big to rotate. Point the vehicle at a known TRUE heading and type it. The compass heading shown "
                 + "now is only a starting point and is wrong before the calibration. Reboot afterwards.")
                .font(.footnote)
                .onAppear {
                    // Only once, so that scrolling does not overwrite what the pilot typed.
                    if !loaded { loaded = true; heading = Self.normalised(vehicle.yaw) }
                }
            HStack {
                DecimalField("deg", value: $heading, isValid: $valid)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.numbersAndPunctuation)
                    .frame(maxWidth: 110)
                Text("°")
                Button("Use present heading") { heading = Self.normalised(vehicle.yaw) }
                    .buttonStyle(GCSButtonStyle())
                Spacer()
                Button("Calibrate") {
                    if ready { calibration.calibrateFixedYaw(heading: Float(heading)) }
                }
                .buttonStyle(GCSButtonStyle(.primary))
                .disabled(!ready)
                .writeLocked()
            }
            if vehicle.position == nil {
                Text("Needs a position from the vehicle.").font(.caption).foregroundColor(.secondary)
            }
        }
    }
}

// MARK: - App settings

struct PlannerSettingsPage: View {
    @ObservedObject private var settings = PlannerSettings.shared
    @EnvironmentObject private var speech: SpeechAlerts
    @EnvironmentObject private var commands: CommandCenter
    @State private var showAbout = false

    var body: some View {
        SetupForm {
            Section("Units") {
                unitPicker("Distance unit", $settings.distanceUnit)
                unitPicker("Speed unit", $settings.speedUnit)
                unitPicker("Altitude unit", $settings.altitudeUnit)
                LabeledContent("Preview", value: "\(settings.distance(1500)), \(settings.speed(10)), \(settings.altitude(100))")
                Text("Parameters and setup values are always in the vehicle's own units.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            Section("App") {
                Toggle("Voice alerts", isOn: $speech.enabled)
                Toggle("Keep the screen awake while connected", isOn: $settings.keepScreenAwake)
            }
            CustomTileServerSection()
            ParamDocsSettingsSection()
            Section {
                Button("About, privacy, safety and licences") { showAbout = true }
                    .accessibilityIdentifier("settings.about")
            }
        }
        .sheet(isPresented: $showAbout) { AboutLegalSheet() }
        .onAppear { settings.setConnected(commands.isAttached) }
        .onChange(of: commands.isAttached) { settings.setConnected($0) }
    }

    private func unitPicker<Unit>(_ title: String, _ unit: Binding<Unit>) -> some View
        where Unit: CaseIterable & Identifiable & Hashable & RawRepresentable, Unit.RawValue == String {
        Steady(key: [title, unit.wrappedValue.rawValue]) {
            Picker(title, selection: unit) {
                ForEach(Array(Unit.allCases)) { Text(verbatim: $0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)
        }
        .equatable()
    }
}
