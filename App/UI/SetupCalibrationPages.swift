// Accelerometer, compass, radio and flight mode pages of Setup. Clean-room implementation from docs/cleanroom/Screen-SetupView-Calibration.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

/// The newest vehicle messages; calibration failure reasons arrive as text.
struct RecentMessagesSection: View {
    @EnvironmentObject private var vehicle: VehicleModel

    var body: some View {
        Section("Messages from the vehicle") {
            if vehicle.messages.isEmpty { Text("None yet.").foregroundColor(.secondary) }
            ForEach(Array(vehicle.messages.prefix(6))) { Text(verbatim: $0.text).font(.footnote) }
        }
    }
}

// MARK: - Accelerometer

struct AccelCalPage: View {
    @EnvironmentObject private var calibration: CalibrationStore
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var commands: CommandCenter

    var body: some View {
        SetupForm {
            Section("Six-position calibration") { accelContent }
            Section("Level") {
                Text("Place the vehicle in its normal flying attitude first. This sets the attitude trim.")
                Button("Calibrate level") { calibration.calibrateLevel() }
                    .buttonStyle(GCSButtonStyle())
                    .disabled(vehicle.armed)
                    .writeLocked()
            }
            RecentMessagesSection()
        }
    }

    @ViewBuilder
    private var accelContent: some View {
        switch calibration.accel {
        case .idle:
            Text("The flight controller asks for six positions, one after the other. Keep the vehicle still in each one.")
            Button("Start accelerometer calibration") {
                calibration.startAccel()
                if let reason = calibration.blockedReason() { commands.announce(reason, ok: false) }
            }
            .buttonStyle(GCSButtonStyle(.primary))
            .disabled(vehicle.armed)
            .writeLocked()
        case .starting:
            HStack(spacing: 10) {
                ProgressView()
                Text("Waiting for the flight controller…")
            }
            Button("Reset") { calibration.resetAccel() }.buttonStyle(GCSButtonStyle())
        case .place(let position):
            Text(verbatim: CalibrationStore.positionName(position)).font(.largeTitle.bold())
            Text(verbatim: CalibrationStore.positionHelp(position))
            // BUG-021: stays usable after a tap, because the confirm or the answer can be lost.
            Button {
                calibration.confirmPosition()
            } label: {
                Text("In position, continue").frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(GCSButtonStyle(.primary))
            .writeLocked()
            Button("Reset this screen (the vehicle is not told to stop)") { calibration.resetAccel() }
                .buttonStyle(GCSButtonStyle())
        case .success:
            Label("Calibration successful. Reboot the flight controller before flying.", systemImage: "checkmark.circle.fill")
            Button("Done") { calibration.resetAccel() }.buttonStyle(GCSButtonStyle(.success))
        case .failed:
            Label("Calibration failed. The reason is in the messages below.", systemImage: "xmark.octagon.fill")
            Button("Try again") { calibration.resetAccel() }.buttonStyle(GCSButtonStyle())
        }
    }
}

// MARK: - Compass

struct CompassCalPage: View {
    @EnvironmentObject private var calibration: CalibrationStore
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var commands: CommandCenter
    @Environment(\.gcsTheme) private var theme

    private var ids: [UInt8] {
        Set(vehicle.magCalProgress.keys).union(vehicle.magCalReports.keys).sorted()
    }

    var body: some View {
        SetupForm {
            Section("Calibration by rotation") {
                Text("Start, then rotate the vehicle around all axes until every compass is done. The vehicle saves good results by itself.")
                HStack(spacing: 10) {
                    Button("Start") {
                        calibration.startCompass()
                        if let reason = calibration.blockedReason() { commands.announce(reason, ok: false) }
                    }
                    .buttonStyle(GCSButtonStyle(.primary))
                    .disabled(vehicle.armed)
                    .writeLocked()
                    Button("Accept") { calibration.acceptCompass() }
                        .buttonStyle(GCSButtonStyle())
                        .disabled(vehicle.magCalReports.isEmpty)
                        .writeLocked()
                    Button("Cancel") { calibration.cancelCompass() }
                        .buttonStyle(GCSButtonStyle())
                }
                if ids.isEmpty {
                    Text(calibration.compassRunning ? "Waiting for progress…" : "Not running.").foregroundColor(.secondary)
                }
                ForEach(ids, id: \.self) { compass($0) }
            }
            FixedYawCalSection()
            Section {
                Text("Reboot after a successful calibration. Over ExpressLRS the progress moves slowly, which is normal.")
                    .font(.footnote).foregroundColor(.secondary)
            }
        }
    }

    private func compass(_ id: UInt8) -> some View {
        let progress = vehicle.magCalProgress[id].map { Int($0) }
        let report = vehicle.magCalReports[id]
        // BUG-028: only status 4 is a success; a failed compass must not look like a finished one.
        let color: Color = report.map { $0.calStatus == 4 ? GCSAccent.green : GCSAccent.red } ?? GCSAccent.sky
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: "Compass \(Int(id) + 1)").font(.subheadline.bold())
                Spacer()
                Text(verbatim: progress.map { "\($0) %" } ?? "–").monospacedDigit()
            }
            ProgressView(value: Double(min(progress ?? 0, 100)) / 100).tint(color)
            if let report {
                Text(verbatim: CalibrationStore.magStatus(report.calStatus))
                    .foregroundColor(report.calStatus == 4 ? theme.greenText : theme.redText)
                Text(verbatim: String(format: "Fitness %.1f   offsets %.0f, %.0f, %.0f   ",
                                      Double(report.fitness), Double(report.ofsX), Double(report.ofsY), Double(report.ofsZ))
                     + (report.autosaved != 0 ? "saved" : "not saved"))
                    .font(.caption)
            }
        }
    }
}

// MARK: - Radio

struct RadioCalPage: View {
    @EnvironmentObject private var fast: FastTelemetry
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var params: ParameterStore
    @EnvironmentObject private var commands: CommandCenter

    private struct Extremes {
        var low: UInt16
        var high: UInt16
    }

    @State private var capturing = false
    @State private var extremes: [Int: Extremes] = [:]
    @State private var note: String?

    private var shownCount: Int { max(8, min(16, fast.rcChannelCount)) }

    var body: some View {
        SetupForm {
            Section("RC input") {
                if fast.rcChannelCount == 0 {
                    Text("No RC input. Check the receiver's power and the transmitter.").foregroundColor(.secondary)
                }
                ForEach(1...shownCount, id: \.self) { channelRow($0) }
            }
            Section("Calibration") {
                Text("Start, move all sticks and switches to their ends, then centre the sticks, put the throttle down and save.")
                HStack(spacing: 10) {
                    if capturing {
                        Button("Save", action: save)
                            .buttonStyle(GCSButtonStyle(.primary))
                            .writeLocked()
                        Button("Cancel") { stopCapture() }
                            .buttonStyle(GCSButtonStyle())
                    } else {
                        Button("Start calibration", action: start)
                            .buttonStyle(GCSButtonStyle(.primary))
                            .disabled(fast.rcChannelCount == 0 || vehicle.armed)
                            .writeLocked()
                    }
                }
                if let note { Text(verbatim: note).font(.footnote) }
            }
        }
        .onReceive(fast.$rcChannels) { record($0) }
        .onDisappear { if capturing { stopCapture() } }
    }

    private func channel(_ number: Int, in values: [UInt16]) -> UInt16 {
        number >= 1 && number <= values.count ? values[number - 1] : 0
    }

    private func channelRow(_ number: Int) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: "CH\(number)").frame(width: 46, alignment: .leading)
            PWMBar(value: channel(number, in: fast.rcChannels))
            if let range = extremes[number] {
                Text(verbatim: "\(String(range.low)) to \(String(range.high))")
                    .font(.caption).monospacedDigit().foregroundColor(.secondary)
            }
        }
    }

    private static func isValid(_ value: UInt16) -> Bool { value > 800 && value < 2200 }

    private func record(_ values: [UInt16]) {
        guard capturing, fast.rcChannelCount > 0 else { return }
        var next = extremes
        for number in 1...shownCount {
            let value = channel(number, in: values)
            guard Self.isValid(value) else { continue }
            let old = next[number] ?? Extremes(low: value, high: value)
            next[number] = Extremes(low: min(old.low, value), high: max(old.high, value))
        }
        extremes = next
    }

    private func start() {
        guard !vehicle.armed, fast.rcChannelCount > 0 else { return }
        extremes = [:]
        note = nil
        capturing = true
        record(fast.rcChannels)
        // BUG-029: at 1 Hz the stick ends are missed. RC_CHANNELS (65) at 10 Hz while capturing.
        commands.sendQuiet(MAVCmd.setMessageInterval, params: [65, 100_000])
    }

    private func stopCapture() {
        capturing = false
        commands.sendQuiet(MAVCmd.setMessageInterval, params: [65, 0])
    }

    private var throttleChannel: Int {
        if let n = finiteInt(params.params["RCMAP_THROTTLE"]?.value), (1...16).contains(n) { return n }
        return 3
    }

    private func save() {
        guard !vehicle.armed else { note = "Nothing written: the vehicle is armed. Disarm first."; return }
        guard !params.params.isEmpty else { note = "Nothing written: the parameters are not loaded yet."; return }
        guard fast.rcChannelCount > 0, vehicle.heartbeatAlive else {
            note = "Nothing written: the RC input or the link is lost."
            return
        }
        let family = SetupFamily(vehicleType: vehicle.vehicleType)
        let throttleAtMinimum = family == .copter || family == .plane || family == .unknown
        var values: [String: Float] = [:]
        var written = 0
        for number in 1...shownCount {
            guard let range = extremes[number], Int(range.high) - Int(range.low) > 300 else { continue }
            let present = channel(number, in: fast.rcChannels)
            // Without a present value the trim of a stick would be stored as its minimum.
            guard Self.isValid(present) else {
                note = "Nothing written: channel \(number) has no valid value at the moment."
                return
            }
            let trim = throttleAtMinimum && number == throttleChannel ? range.low : min(max(present, range.low), range.high)
            values["RC\(number)_MIN"] = Float(range.low)
            values["RC\(number)_MAX"] = Float(range.high)
            values["RC\(number)_TRIM"] = Float(trim)
            written += 1
        }
        guard written > 0 else {
            note = "Nothing written: no channel moved more than 300 µs."
            return
        }
        guard params.setMany(values, reason: "radio-calibration") else {
            note = "Nothing written (vehicle armed, or demo / replay)."
            return
        }
        stopCapture()
        note = "Writing \(written) channels. The confirmation appears in the line at the top of the page and on the Params screen."
    }
}

// MARK: - Flight modes

struct FlightModesPage: View {
    @EnvironmentObject private var fast: FastTelemetry
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var params: ParameterStore

    private var isRover: Bool { SetupFamily(vehicleType: vehicle.vehicleType) == .rover }
    private var channelName: String { isRover ? "MODE_CH" : "FLTMODE_CH" }

    /// nil while the parameter is missing or is not a channel number.
    private var modeChannel: Int? {
        guard let n = finiteInt(params.params[channelName]?.value), (0...32).contains(n) else { return nil }
        return n
    }

    private var modePWM: UInt16? {
        guard let n = modeChannel, n >= 1, n <= fast.rcChannels.count else { return nil }
        let value = fast.rcChannels[n - 1]
        return value > 800 && value < 2200 ? value : nil
    }

    /// ArduPilot's fixed switch ranges.
    private static func position(for pwm: UInt16) -> Int {
        switch pwm {
        case ...1230: return 1
        case ...1360: return 2
        case ...1490: return 3
        case ...1620: return 4
        case ...1749: return 5
        default: return 6
        }
    }

    var body: some View {
        let active = modePWM.map { Self.position(for: $0) }
        SetupForm {
            Section {
                channelRows
                LabeledContent("Current mode", value: vehicle.modeName)
            }
            Section("Switch positions") {
                ForEach(1...6, id: \.self) { n in
                    modeRow(n, active: active == n)
                }
            }
            Section {
                Text(verbatim: "Positions by PWM (µs): 1 up to 1230, 2 1231-1360, 3 1361-1490, 4 1491-1620, 5 1621-1749, "
                     + "6 from 1750. Choices are written at once.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            SetupDocsFooter()
        }
    }

    @ViewBuilder
    private var channelRows: some View {
        HStack {
            Text("Mode switch channel")
            Spacer()
            Text(verbatim: channelText).foregroundColor(.secondary)
        }
        if modeChannel != 0 {
            LabeledContent("Channel value", value: modePWM.map { "\(String($0)) µs" } ?? "–")
        }
    }

    private var channelText: String {
        guard let entry = params.params[channelName] else { return "\(channelName): waiting" }
        guard let n = modeChannel else { return "\(channelName) = \(ParamFile.formatValue(entry.value)) (not a channel)" }
        return n == 0 ? "\(channelName) = 0, mode switch disabled" : "\(channelName) = \(n)"
    }

    private func modeRow(_ number: Int, active: Bool) -> some View {
        let name = (isRover ? "MODE" : "FLTMODE") + String(number)
        let value = params.params[name]?.value
        let current = value.map { ParamFile.formatValue($0) }
        let pending = params.pendingNames.contains(name)
        let key: [AnyHashable] = [name, current ?? "", vehicle.vehicleType, active, pending]
        let table = ArduPilotModes.table(for: MAVType(rawValue: vehicle.vehicleType))
        let store = params
        // BUG-040: the page redraws with every RC packet, so the whole row is held still, not only the picker.
        return Steady(key: key) {
            FlightModeRow(name: name, current: current, table: table, active: active, pending: pending) {
                store.set(name, Float($0))
            }
        }
        .equatable()
        .writeLocked()
    }
}

private struct FlightModeRow: View {
    let name: String
    let current: String?
    let table: [UInt32: String]
    let active: Bool
    let pending: Bool
    let choose: (UInt32) -> Void
    @Environment(\.gcsTheme) private var theme

    var body: some View {
        if let current {
            let numbers = table.keys.sorted()
            let listed = numbers.contains { String($0) == current }
            HStack {
                Picker(selection: Binding(get: { current }, set: { picked in
                    if picked != current, let n = UInt32(picked), table[n] != nil { choose(n) }
                })) {
                    ForEach(numbers, id: \.self) { Text(verbatim: table[$0] ?? "").tag(String($0)) }
                    if !listed { Text(verbatim: current).tag(current) }
                } label: {
                    Text(verbatim: name)
                }
                .pickerStyle(.menu)
                if pending { ProgressView() }
                if active {
                    Label("Active", systemImage: "arrowtriangle.left.fill")
                        .font(.caption.bold())
                        .foregroundColor(theme.greenText)
                }
            }
        } else {
            Text(verbatim: "\(name): waiting for the parameter").foregroundColor(.secondary)
        }
    }
}
