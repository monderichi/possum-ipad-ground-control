// Pre-arm, frame, geofence, battery and DataFlash log pages of Setup. Clean-room implementation from docs/cleanroom/Screen-SetupView-Vehicle.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

// MARK: - Pre-arm and sensors

struct PrearmPage: View {
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var fast: FastTelemetry
    @EnvironmentObject private var calibration: CalibrationStore
    @Environment(\.gcsTheme) private var theme

    private var prearmMessages: [StatusMessage] {
        Array(vehicle.messages.filter {
            let text = $0.text.lowercased()
            return text.contains("prearm") || text.contains("arm:")
        }.prefix(30))
    }

    var body: some View {
        SetupForm {
            Section("Pre-arm checks") {
                Text("ArduPilot answers with one message for each problem that blocks arming.")
                Button("Run pre-arm checks now") { calibration.runPrearmChecks() }
                    .buttonStyle(GCSButtonStyle(.primary))
                let messages = prearmMessages
                if messages.isEmpty {
                    Text("No pre-arm message received.").foregroundColor(.secondary)
                }
                ForEach(messages) { Text(verbatim: $0.text).font(.callout) }
            }
            Section("Sensors") {
                let present = SensorBits.names.filter { isSet(vehicle.sensorsPresent, $0.bit) }
                if present.isEmpty { Text("No sensor status received.").foregroundColor(.secondary) }
                ForEach(present, id: \.bit) { sensorRow($0.bit, $0.name) }
            }
            Section("EKF variance") {
                let labels = ["Velocity", "Horizontal position", "Vertical position", "Compass", "Terrain altitude"]
                ForEach(labels.indices, id: \.self) { i in
                    LabeledContent(labels[i], value: number(vehicle.ekfVariances, i, "%.2f"))
                }
            }
            Section("Vibration and clipping") {
                ForEach(0..<3, id: \.self) { i in
                    LabeledContent("Vibration \(["X", "Y", "Z"][i])", value: number(fast.vibration, i, "%.1f"))
                }
                LabeledContent("Clipping", value: fast.clipping.map { String($0) }.joined(separator: " / "))
            }
        }
    }

    private func isSet(_ mask: UInt32, _ bit: Int) -> Bool { mask & (1 << bit) != 0 }

    private func number(_ values: [Double], _ index: Int, _ format: String) -> String {
        guard index < values.count, values[index].isFinite else { return "–" }
        return String(format: format, values[index])
    }

    private func sensorRow(_ bit: Int, _ name: String) -> some View {
        let enabled = isSet(vehicle.sensorsEnabled, bit)
        let healthy = isSet(vehicle.sensorsHealthy, bit)
        return HStack {
            Text(verbatim: name)
            Spacer()
            if !enabled {
                Label("Disabled", systemImage: "minus.circle").foregroundColor(theme.muted)
            } else if healthy {
                Label("OK", systemImage: "checkmark.circle.fill").foregroundColor(theme.greenText)
            } else {
                Label("Unhealthy", systemImage: "xmark.octagon.fill").foregroundColor(theme.redText)
            }
        }
    }
}

// MARK: - Frame

struct FramePage: View {
    @EnvironmentObject private var params: ParameterStore

    var body: some View {
        SetupForm {
            Section {
                if params.params.isEmpty { Text("Waiting for parameters…").foregroundColor(.secondary) }
                ParamOptionRow(name: "FRAME_CLASS")
                ParamOptionRow(name: "FRAME_TYPE", showsHint: false)
            }
            Section {
                Text("A frame change needs a reboot of the flight controller (Params screen).")
                    .font(.footnote).foregroundColor(.secondary)
            }
            SetupDocsFooter()
        }
    }
}

// MARK: - Geofence

struct FencePage: View {
    @EnvironmentObject private var params: ParameterStore
    @EnvironmentObject private var vehicle: VehicleModel
    @Environment(\.gcsTheme) private var theme

    @State private var altitude = 120.0
    @State private var valid = true
    @State private var typed = false
    @State private var breachAltitude: Double?
    @State private var note: String?

    private var family: SetupFamily { SetupFamily(vehicleType: vehicle.vehicleType) }
    private var reportedLimit: Float? {
        guard let value = params.params["FENCE_ALT_MAX"]?.value, value.isFinite else { return nil }
        return value
    }

    /// The values the quick limit builds on. A missing FENCE_TYPE taken as 0 would switch the other fences off.
    private var present: (type: UInt32, action: Float)? {
        guard let enable = params.params["FENCE_ENABLE"]?.value, enable.isFinite,
              let type = finiteUInt32(params.params["FENCE_TYPE"]?.value),
              let action = params.params["FENCE_ACTION"]?.value, action.isFinite else { return nil }
        return (type, action)
    }

    var body: some View {
        SetupForm {
            if params.params.isEmpty {
                Text("Waiting for parameters…").foregroundColor(.secondary)
            } else if params.params["FENCE_ENABLE"] == nil && params.params["FENCE_ALT_MAX"] == nil {
                Text("This firmware has no geofence.").foregroundColor(.secondary)
            } else {
                if (family == .copter || family == .plane) && params.params["FENCE_ALT_MAX"] != nil {
                    quickLimit
                }
                settings
            }
            SetupDocsFooter()
        }
        .onAppear { takeOver() }
        .onChange(of: reportedLimit) { _ in takeOver() }
        // On the form: a modifier on a Section is applied to each of its rows.
        .confirmationDialog("The fence is breached at once", isPresented: Binding(
            get: { breachAltitude != nil }, set: { if !$0 { breachAltitude = nil } }
        ), titleVisibility: .visible, presenting: breachAltitude) { limit in
            Button("Apply", role: .destructive) { apply(limit) }
            Button("Cancel", role: .cancel) {}
        } message: { limit in
            Text(verbatim: String(format: "The limit is %.0f m and the vehicle is at %.0f m. The fence is breached at once and "
                                  + "triggers its action (RTL or land).", limit, vehicle.relativeAltitude))
        }
    }

    private func takeOver() {
        if !typed && valid, let limit = reportedLimit { altitude = Double(limit) }
    }

    private var quickLimit: some View {
        Section("Maximum altitude above home") {
            Text("Apply writes: FENCE_ALT_MAX = your limit, FENCE_ENABLE = 1, the maximum altitude bit of FENCE_TYPE (other bits "
                 + "stay), and FENCE_ACTION = 1 (RTL or land) only if it is 0 (report only). The vehicle then returns or lands "
                 + "when it climbs above the limit.")
                .font(.footnote)
            HStack {
                DecimalField("m", value: Binding(get: { altitude }, set: { if $0 != altitude { typed = true; altitude = $0 } }),
                             isValid: $valid)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.numbersAndPunctuation)
                    .frame(maxWidth: 120)
                Text("m")
                Spacer()
                Button("Apply altitude limit", action: ask)
                    .buttonStyle(GCSButtonStyle(.primary))
                    .disabled(!valid || !(10...1000).contains(altitude) || present == nil)
                    .writeLocked()
            }
            Text("Allowed: 10 to 1000 m.").font(.caption).foregroundColor(.secondary)
            if let note { Text(verbatim: note).font(.footnote).foregroundColor(theme.amberText) }
        }
    }

    private func ask() {
        note = nil
        // BUG-022: a limit below (or just above) an airborne vehicle makes it return immediately.
        if vehicle.armed && !(altitude >= vehicle.relativeAltitude + 10) {
            breachAltitude = altitude
        } else {
            apply(altitude)
        }
    }

    private func apply(_ limit: Double) {
        guard !vehicle.armed else { note = "Nothing was written: the vehicle is armed. Disarm first."; return }
        guard (10...1000).contains(limit), let present else { note = "Nothing was written."; return }
        let type = present.type | 1
        guard UInt32(exactly: Float(type)) == type else {
            note = "Nothing was written: FENCE_TYPE cannot be sent exactly as a parameter value."
            return
        }
        var values: [String: Float] = ["FENCE_ALT_MAX": Float(limit), "FENCE_ENABLE": 1, "FENCE_TYPE": Float(type)]
        if present.action == 0 { values["FENCE_ACTION"] = 1 }
        if !params.setMany(values, reason: "fence") {
            note = "Nothing was written (vehicle armed, or demo / replay)."
        }
    }

    private var settings: some View {
        Group {
            Section("All fence settings") {
                ParamAutoRow(name: "FENCE_ENABLE")
                ParamAutoRow(name: "FENCE_TYPE")
                if family != .rover { ParamAutoRow(name: "FENCE_ALT_MAX") }
                ForEach(["FENCE_ACTION", "FENCE_RADIUS", "FENCE_MARGIN", "FENCE_AUTOENABLE"], id: \.self) {
                    ParamAutoRow(name: $0)
                }
            }
            Section {
                Text("Circle and polygon fences need a GPS fix to arm. Draw polygons on the Plan screen. The altitude is measured "
                     + "from home. Test at a safe height; test a rover at low speed.")
                    .font(.footnote).foregroundColor(.secondary)
            }
        }
    }
}

// MARK: - Battery

struct BatteryPage: View {
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var params: ParameterStore

    private enum Kind {
        case voltage, current

        var parameter: String { self == .voltage ? "BATT_VOLT_MULT" : "BATT_AMP_PERVLT" }
    }

    private struct Change {
        let kind: Kind
        let measured: Double
        let reading: Double
    }

    @State private var volts = 0.0
    @State private var amps = 0.0
    @State private var voltsValid = true
    @State private var ampsValid = true
    @State private var large: Change?
    @State private var note: String?

    var body: some View {
        SetupForm {
            Section("Live") {
                LabeledContent("Voltage", value: String(format: "%.2f V", vehicle.batteryVoltage))
                LabeledContent("Current", value: String(format: "%.1f A", vehicle.batteryCurrent))
                LabeledContent("Remaining", value: vehicle.batteryRemaining < 0 ? "–" : "\(vehicle.batteryRemaining) %")
                if let used = vehicle.batteryConsumedMah {
                    LabeledContent("Consumed", value: "\(String(used)) mAh")
                }
            }
            calibrationSection // beside the live reading that it corrects
            Section("Settings") {
                ForEach(["BATT_MONITOR", "BATT_CAPACITY", "BATT_ARM_VOLT", "BATT_VOLT_MULT", "BATT_AMP_PERVLT",
                         "BATT_AMP_OFFSET"], id: \.self) { ParamAutoRow(name: $0) }
            }
            SetupDocsFooter()
        }
        .alert("Large calibration change", isPresented: Binding(
            get: { large != nil }, set: { if !$0 { large = nil } }
        ), presenting: large) { change in
            Button("Apply", role: .destructive) { apply(change) }
            Button("Cancel", role: .cancel) {}
        } message: { change in
            Text(verbatim: String(format: "%@ changes by %+.0f %%. Check the value you typed (%g).",
                                  change.kind.parameter, (change.measured / change.reading - 1) * 100, change.measured))
        }
    }

    private var calibrationSection: some View {
        Section("Calibration") {
            Text("Measure at the battery connector. The current needs a steady load.").font(.footnote)
            HStack {
                DecimalField("V", value: $volts, isValid: $voltsValid)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.numbersAndPunctuation)
                    .frame(maxWidth: 120)
                Text("V measured")
                Spacer()
                Button("Calibrate voltage") { calibrate(.voltage) }
                    .buttonStyle(GCSButtonStyle(.primary))
                    .disabled(!voltsValid || !(volts > 0) || !(vehicle.batteryVoltage > 0)
                              || params.params[Kind.voltage.parameter] == nil)
                    .writeLocked()
            }
            HStack {
                DecimalField("A", value: $amps, isValid: $ampsValid)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.numbersAndPunctuation)
                    .frame(maxWidth: 120)
                Text("A measured")
                Spacer()
                Button("Calibrate current") { calibrate(.current) }
                    .buttonStyle(GCSButtonStyle(.primary))
                    .disabled(!ampsValid || !(amps > 0) || !(vehicle.batteryCurrent > 0.2)
                              || params.params[Kind.current.parameter] == nil)
                    .writeLocked()
            }
            if let note { Text(verbatim: note).font(.footnote) }
        }
    }

    private func calibrate(_ kind: Kind) {
        let measured = kind == .voltage ? volts : amps
        let reading = kind == .voltage ? vehicle.batteryVoltage : vehicle.batteryCurrent
        guard measured.isFinite, measured > 0, reading.isFinite, reading > (kind == .voltage ? 0 : 0.2) else { return }
        note = nil
        let ratio = measured / reading
        let change = Change(kind: kind, measured: measured, reading: reading)
        // BUG-018: a typo would rescale the reading and upset the battery failsafe. The limits themselves pass.
        if ratio < 0.8 - 1e-9 || ratio > 1.25 + 1e-9 {
            large = change
        } else {
            apply(change)
        }
    }

    private func apply(_ change: Change) {
        let name = change.kind.parameter
        guard !vehicle.armed else { note = "Nothing written: disarm first."; return }
        guard let old = params.params[name]?.value, old.isFinite, old != 0 else {
            note = "Nothing written: \(name) has no usable value."
            return
        }
        let new = Float(Double(old) * change.measured / change.reading)
        guard new.isFinite else { note = "Nothing written: the result is not a valid number."; return }
        guard params.setMany([name: new], reason: "battery-calibration") else {
            note = "Nothing written (vehicle armed, or demo / replay)."
            return
        }
        note = String(format: "%@: %.4f → %.4f", name, Double(old), Double(new))
    }
}

// MARK: - DataFlash logs

struct LogsPage: View {
    @EnvironmentObject private var logs: LogStore
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var commands: CommandCenter

    @State private var showReview = false
    @State private var confirmErase = false
    @State private var note: String?

    var body: some View {
        SetupForm {
            Section {
                Button("Review a downloaded log…") { showReview = true }
                    .buttonStyle(GCSButtonStyle())
                Text("Files are in Files › Possum Pilot › logs › dataflash. Over ExpressLRS a download is slow (a few kB/s, 5 MB "
                     + "takes more than half an hour); a Wi-Fi bridge is much faster.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            Section("Logs on the vehicle") {
                HStack(spacing: 10) {
                    Button("List") { logs.refresh() }
                        .buttonStyle(GCSButtonStyle(.primary))
                        .disabled(logs.listing || logs.downloading != nil)
                    if logs.listing { ProgressView() }
                    Spacer()
                    Button("Erase all logs…") { confirmErase = true }
                        .buttonStyle(GCSButtonStyle(.danger))
                        .disabled(vehicle.armed || logs.entries.isEmpty || logs.downloading != nil)
                }
                if let message = logs.message { Text(verbatim: message) }
                if let note { Text(verbatim: note) }
                if let entry = logs.downloading { progress(entry) }
                ForEach(logs.entries) { row($0) }
            }
        }
        .sheet(isPresented: $showReview) { LogReviewPicker() }
        .confirmationDialog("Erase all logs?", isPresented: $confirmErase, titleVisibility: .visible) {
            Button("Erase all", role: .destructive, action: erase)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every log on the flight controller's card is deleted for good.")
        }
        .task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !Task.isCancelled && LaunchHook.bool("MPOpenLogReview") { showReview = true }
        }
    }

    private func erase() {
        guard !vehicle.armed else { note = "Nothing erased: the vehicle is armed."; return }
        if let reason = commands.blockedReason() { note = reason; return }
        note = nil
        logs.eraseAll()
    }

    private func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func progress(_ entry: LogEntryInfo) -> some View {
        let total = Int(entry.size)
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "Downloading log \(String(entry.id))")
            ProgressView(value: total > 0 ? min(Double(logs.received) / Double(total), 1) : 0)
            HStack {
                Text(verbatim: "\(size(logs.received)) of \(size(total)), " + String(format: "%.1f kB/s", logs.rate / 1024))
                    .font(.caption)
                Spacer()
                Button("Cancel") { logs.cancel() }.buttonStyle(GCSButtonStyle())
            }
        }
    }

    private func row(_ entry: LogEntryInfo) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(verbatim: "Log \(String(entry.id))")
                Text(verbatim: "\(entry.date?.formatted(date: .abbreviated, time: .shortened) ?? "no date"), \(size(Int(entry.size)))")
                    .font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            Button("Download") { logs.start(entry) }
                .buttonStyle(GCSButtonStyle())
                .disabled(logs.downloading != nil || vehicle.armed)
        }
    }
}
