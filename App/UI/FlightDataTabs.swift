// The pre-flight checklist, the servo and relay drawer, and the ESC/battery sections of Status. Clean-room implementation from docs/cleanroom/Screen-FlightDataTabs.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

// MARK: - Pre-flight checklist

private enum CheckState {
    case passed, failed, unknown

    var symbol: String {
        switch self {
        case .passed: return "checkmark.circle.fill"
        case .failed: return "xmark.octagon.fill"
        case .unknown: return "questionmark.circle"
        }
    }

    var spoken: String {
        switch self {
        case .passed: return "passed"
        case .failed: return "failed"
        case .unknown: return "information or unknown"
        }
    }
}

/// The project's own limits; sources are in docs/cleanroom/LOG-Screens-Tools.md. Stored values are pulled into range.
private enum CheckLimits {
    static let satsRange = 6...30
    static let satsDefault = 12
    static let hdopRange = 0.6...2.0
    static let hdopDefault = 1.4
    static let cellVoltsRange = 3.0...4.1
    static let cellVoltsDefault = 3.7
    static let cellsRange = 0...24
    static let ekfMaximum = 0.8
    static let linkMinimum = 80.0
    static let groundHeight = 2.0

    static func clamp(_ v: Int, _ range: ClosedRange<Int>) -> Int {
        min(range.upperBound, max(range.lowerBound, v))
    }

    static func clamp(_ v: Double, _ range: ClosedRange<Double>, default fallback: Double) -> Double {
        guard v.isFinite else { return fallback }
        return min(range.upperBound, max(range.lowerBound, v))
    }
}

private struct CheckRow: View {
    let name: String
    let value: String
    let state: CheckState
    @Environment(\.gcsTheme) private var theme

    private var colour: Color {
        switch state {
        case .passed: return theme.greenText
        case .failed: return theme.redText
        case .unknown: return theme.muted
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: state.symbol).foregroundColor(colour).accessibilityLabel(state.spoken)
            Text(name).font(.system(size: 13, weight: .bold))
            Spacer(minLength: 6)
            Text(verbatim: value)
                .font(.system(size: 12).monospacedDigit())
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Alone in its own view, so that only this row redraws with the fast telemetry (BUG-037).
private struct OnGroundRow: View {
    @EnvironmentObject var fast: FastTelemetry
    let live: Bool
    let stale: Bool

    var body: some View {
        let height = fast.relativeAltitude
        // Without a position the height reads 0, which must not pass.
        let known = live && !stale && fast.latitude != nil && height.isFinite
        let state: CheckState = !known ? .unknown : (abs(height) <= CheckLimits.groundHeight ? .passed : .failed)
        CheckRow(name: "On the ground",
                 value: fast.latitude == nil || !height.isFinite ? "no position" : String(format: "%.1f m (within %.0f m)", height, CheckLimits.groundHeight),
                 state: state)
    }
}

struct ChecklistView: View {
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var link: LinkManager
    @Environment(\.gcsTheme) private var theme

    @AppStorage("checklist.minSats") private var minSats = CheckLimits.satsDefault
    @AppStorage("checklist.maxHdop") private var maxHdop = CheckLimits.hdopDefault
    @AppStorage("checklist.minCellVolts") private var minCellVolts = CheckLimits.cellVoltsDefault
    @AppStorage("checklist.cells") private var cells = 0

    @State private var ticked: Set<Int> = [] // every flight needs a new check, so nothing is stored

    private static let pilotItems = [
        "Propellers or thrusters are tight, undamaged and fitted the right way round",
        "Battery is charged, strapped down and fully plugged in",
        "RC transmitter is on, its failsafe is set and you can reach the mode switch",
        "Frame, motors and wiring have nothing loose or damaged",
        "The artificial horizon is level while the vehicle stands level",
        "People are clear and you know which mode takes control back",
        "You may operate at this place today",
    ]

    private var satsLimit: Int { CheckLimits.clamp(minSats, CheckLimits.satsRange) }
    private var hdopLimit: Double { CheckLimits.clamp(maxHdop, CheckLimits.hdopRange, default: CheckLimits.hdopDefault) }
    private var voltsLimit: Double { CheckLimits.clamp(minCellVolts, CheckLimits.cellVoltsRange, default: CheckLimits.cellVoltsDefault) }
    private var cellSetting: Int { CheckLimits.clamp(cells, CheckLimits.cellsRange) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Advice only: it does not block arming and sends nothing.")
                    .font(.system(size: 11))
                    .foregroundColor(theme.muted)
                liveChecks
                pilotChecks
                limits
            }
            .padding(14)
        }
    }

    // MARK: live facts

    /// Nothing passes without a live heartbeat.
    private func state(_ ok: Bool?) -> CheckState {
        guard vehicle.heartbeatAlive, let ok else { return .unknown }
        return ok ? .passed : .failed
    }

    private var liveChecks: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Checked by the app").gcsCaption()
            gpsRows
            batteryRow
            ekfRow
            systemRows
            OnGroundRow(live: vehicle.heartbeatAlive, stale: vehicle.positionStale)
            CheckRow(name: "Flight mode", value: vehicle.modeName, state: .unknown)
        }
    }

    @ViewBuilder private var gpsRows: some View {
        CheckRow(name: "GPS fix", value: vehicle.gpsFixName, state: state(vehicle.gpsFixType >= 3))
        satelliteRow
        hdopRow
    }

    private var satelliteRow: some View {
        let count = Int(vehicle.satellites)
        let known = count != 255 // GPS_RAW_INT: unknown
        return CheckRow(name: "Satellites", value: (known ? "\(count)" : "unknown") + " (min \(satsLimit))",
                        state: state(known ? count >= satsLimit : nil))
    }

    private var hdopRow: some View {
        let hdop = vehicle.hdop
        let known = hdop.isFinite && hdop > 0 && hdop < 99.99
        return CheckRow(name: "HDOP", value: (known ? String(format: "%.2f", hdop) : "unknown") + String(format: " (max %.1f)", hdopLimit),
                        state: state(known ? hdop <= hdopLimit : nil))
    }

    /// The pilot's cell count, else the reported single cells, else an estimate from the pack voltage.
    private func cellCount(_ voltage: Double) -> (count: Int, estimated: Bool)? {
        if cellSetting > 0 { return (cellSetting, false) }
        // ArduPilot reports the whole pack as "cell 1" without per-cell data: only plausible single cells count,
        // and together they must be able to make up the pack voltage.
        let single = vehicle.cellVoltages.filter { $0.isFinite && $0 >= 1.0 && $0 <= 4.6 }.count
        if single > 0, !voltage.isFinite || Double(single) * 4.6 >= voltage - 0.5 { return (single, false) }
        guard voltage.isFinite, voltage > 0, voltage <= 150 else { return nil }
        return (max(1, Int((voltage / 4.35).rounded(.up))), true)
    }

    private var batteryRow: some View {
        let volts = vehicle.batteryVoltage
        let known = volts.isFinite && volts > 0
        var value = known ? String(format: "%.1f V", volts) : "unknown"
        var ok: Bool?
        if known, let cell = cellCount(volts) {
            let minimum = Double(cell.count) * voltsLimit
            value += String(format: " (min %.1f V, %d cells", minimum, cell.count) + (cell.estimated ? ", estimated)" : ")")
            ok = volts >= minimum
        }
        return CheckRow(name: "Battery", value: value, state: state(ok))
    }

    private var ekfRow: some View {
        let variances = vehicle.ekfVariances
        // All zero with no flags means that no EKF report has arrived.
        let reported = !variances.isEmpty && (vehicle.ekfFlags != 0 || variances.contains { $0 != 0 })
        let finite = variances.allSatisfy { $0.isFinite }
        let worst = variances.max() ?? 0
        var value = "no report"
        if reported { value = finite ? String(format: "worst %.2f (below %.1f)", worst, CheckLimits.ekfMaximum) : "not a number" }
        return CheckRow(name: "EKF", value: value,
                        state: state(reported ? finite && variances.allSatisfy { $0 < CheckLimits.ekfMaximum } : nil))
    }

    @ViewBuilder private var systemRows: some View {
        failsafeRow
        prearmRow
        CheckRow(name: "Home", value: vehicle.home == nil ? "not set" : "set", state: state(vehicle.home != nil))
        linkRow
    }

    private var failsafeRow: some View {
        let status = vehicle.systemStatus
        let bad = status == MAVState.critical.rawValue || status == MAVState.emergency.rawValue
        let value = vehicle.warning ?? (bad ? "vehicle reports an emergency" : "none")
        return CheckRow(name: "Failsafe", value: value, state: state(!bad && vehicle.warning == nil))
    }

    private var prearmRow: some View {
        let bit: UInt32 = 1 << 28 // MAV_SYS_STATUS_PREARM_CHECK
        var ok: Bool?
        if vehicle.sensorsPresent & bit != 0 { ok = vehicle.sensorsHealthy & bit != 0 }
        var value = "not reported"
        if let ok { value = ok ? "healthy" : "failing, see Messages" }
        return CheckRow(name: "Pre-arm checks", value: value, state: state(ok))
    }

    private var linkRow: some View {
        var value = "unknown"
        var ok: Bool?
        if let quality = link.linkQualityPct, quality.isFinite {
            value = String(format: "%.0f %% (min %.0f %%)", quality, CheckLimits.linkMinimum)
            ok = quality >= CheckLimits.linkMinimum
        }
        return CheckRow(name: "Telemetry link", value: value, state: state(ok))
    }

    // MARK: pilot items

    private var pilotChecks: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Checked by you").gcsCaption()
                Spacer()
                Button { ticked = [] } label: { Text("Clear ticks") }
                    .buttonStyle(GCSButtonStyle())
                    .disabled(ticked.isEmpty)
            }
            ForEach(Self.pilotItems.indices, id: \.self) { pilotRow($0) }
        }
    }

    private func pilotRow(_ index: Int) -> some View {
        let on = ticked.contains(index)
        return Button {
            if on { ticked.remove(index) } else { ticked.insert(index) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: on ? "checkmark.square.fill" : "square").foregroundColor(on ? theme.greenText : theme.muted)
                Text(Self.pilotItems[index]).font(.system(size: 13)).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 32)
            .contentShape(Rectangle()) // BUG-042
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: limits

    private var limits: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Limits").gcsCaption()
            Stepper(value: Binding(get: { satsLimit }, set: { minSats = $0 }), in: CheckLimits.satsRange) {
                Text(verbatim: "Minimum satellites: \(satsLimit)")
            }
            Stepper(value: Binding(get: { hdopLimit }, set: { maxHdop = ($0 * 10).rounded() / 10 }),
                    in: CheckLimits.hdopRange, step: 0.1) {
                Text(verbatim: String(format: "Maximum HDOP: %.1f", hdopLimit))
            }
            Stepper(value: Binding(get: { voltsLimit }, set: { minCellVolts = ($0 * 10).rounded() / 10 }),
                    in: CheckLimits.cellVoltsRange, step: 0.1) {
                Text(verbatim: String(format: "Minimum volts per cell: %.1f", voltsLimit))
            }
            Stepper(value: Binding(get: { cellSetting }, set: { cells = $0 }), in: CheckLimits.cellsRange) {
                Text(verbatim: cellSetting == 0 ? "Battery cells: automatic" : "Battery cells: \(cellSetting)")
            }
            Text("Defaults: 12 satellites, HDOP 1.4, 3.7 V per cell (LiPo). Li-ion packs need a lower minimum, around 3.3 V.")
                .font(.system(size: 11))
                .foregroundColor(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 13))
    }
}

// MARK: - Servo and relay

/// What a `SERVOn_FUNCTION` value means for this page. Anything not known to be harmless is blocked (BUG-014).
private enum OutputBlock {
    case waiting, motor, propulsion, unknown

    var reason: String {
        switch self {
        case .waiting: return "Blocked: waiting for parameters"
        case .motor: return "Blocked: motor output"
        case .propulsion: return "Blocked: drives propulsion"
        case .unknown: return "Blocked: unknown function"
        }
    }

    private static let motors: Set<Int> = Set(33...40).union(82...85).union(160...179)
    /// Rotor speeds, throttles and boost; also the motor-enable switch, ignition, starter and the rate and thrust outputs
    /// for an external vehicle controller (124...127).
    private static let drives: Set<Int> = [30, 31, 32, 67, 69, 70, 73, 74, 81, 124, 125, 126, 127]
    /// Functions from ArduPilot's output function list that drive no propulsion.
    private static let harmless: Set<Int> = {
        var set: Set<Int> = [-1, 0, 1, 2, 3, 4, 19, 41, 45, 46, 47, 68, 71, 72, 110]
        let ranges: [ClosedRange<Int>] = [6...17, 21...29, 51...66, 75...80, 86...109, 120...123, 129...136, 140...155, 181...183]
        for range in ranges { set.formUnion(range) }
        return set
    }()

    /// nil when the output may be moved.
    static func of(_ value: Float?) -> OutputBlock? {
        guard let value else { return .waiting }
        // `Int(exactly:)` is nil for fractions, NaN and huge values (FA-04).
        guard let number = Int(exactly: value) else { return .unknown }
        if motors.contains(number) { return .motor }
        if drives.contains(number) { return .propulsion }
        return harmless.contains(number) ? nil : .unknown
    }
}

private struct PulseWidths {
    let low: Int?
    let middle: Int?
    let high: Int?
}

struct ServoView: View {
    @EnvironmentObject var fast: FastTelemetry
    @EnvironmentObject var commands: CommandCenter
    @EnvironmentObject var params: ParameterStore
    @EnvironmentObject var vehicle: VehicleModel
    @Environment(\.gcsTheme) private var theme

    // What the app last asked for: the vehicle reports neither.
    @State private var askedHigh: [Int: Bool] = [:]
    @State private var relays: [Int: Bool] = [:]

    private static let setServo: UInt16 = 183
    private static let setRelay: UInt16 = 181

    private var ready: Bool { commands.isAttached && vehicle.heartbeatAlive }

    private var rows: Int {
        let outputs = fast.servoOutputs
        let used = (outputs.lastIndex { $0 > 0 } ?? -1) + 1
        return max(8, min(16, used))
    }

    var body: some View {
        // Not lazy: every output's controls exist at once.
        VStack(alignment: .leading, spacing: 12) {
            Label("Overriding an output that has a motor on it can spin the motor.", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(theme.amberText)
                .fixedSize(horizontal: false, vertical: true)
            if !ready {
                // Also the case in demo and replay, where no vehicle is attached (FA-02).
                Text("Controls are off: there is no vehicle to command (not connected, or demo / replay).")
                    .font(.system(size: 12))
                    .foregroundColor(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let result = commands.lastResult {
                Text(result)
                    .font(.system(size: 12))
                    .foregroundColor(commands.lastResultOK ? theme.greenText : theme.amberText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(1...rows, id: \.self) { outputRow($0) }
            relaySection
        }
    }

    // MARK: outputs

    /// Parameter value as a pulse width; ArduPilot's default while not received, nil when implausible (FA-04).
    private func pulse(_ name: String, fallback: Int) -> Int? {
        guard let entry = params.params[name] else { return fallback }
        guard let width = finiteInt(entry.value), (500...2500).contains(width) else { return nil }
        return width
    }

    private func widths(_ n: Int) -> PulseWidths {
        PulseWidths(low: pulse("SERVO\(n)_MIN", fallback: 1100),
                    middle: pulse("SERVO\(n)_TRIM", fallback: 1500),
                    high: pulse("SERVO\(n)_MAX", fallback: 1900))
    }

    private func functionName(_ n: Int, value: Float?) -> String {
        guard let value else { return "function not received" }
        if let label = params.metadata["SERVO\(n)_FUNCTION"]?.label(for: value) { return label }
        guard let number = finiteInt(value) else { return "function ?" }
        return "function \(number)"
    }

    private func outputRow(_ n: Int) -> some View {
        let function = params.params["SERVO\(n)_FUNCTION"]?.value
        let block = OutputBlock.of(function)
        let outputs = fast.servoOutputs
        let present = n <= outputs.count ? Int(outputs[n - 1]) : 0
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(verbatim: "Output \(n)").font(.system(size: 13, weight: .bold)).fixedSize()
                Text(verbatim: functionName(n, value: function)).font(.system(size: 11)).foregroundColor(theme.muted).lineLimit(1)
                Spacer(minLength: 4)
                Text(verbatim: present > 0 ? "\(present) µs" : "–").font(.system(size: 12).monospacedDigit()).fixedSize()
            }
            ProgressView(value: min(1, max(0, Double(present - 800) / 1400)))
                .tint(GCSAccent.sky)
                .accessibilityHidden(true)
            outputButtons(n, block: block)
            if let block {
                Text(block.reason).font(.system(size: 11)).foregroundColor(theme.amberText)
            }
        }
        .padding(8)
        .gcsCard(radius: 10)
    }

    private func outputButtons(_ n: Int, block: OutputBlock?) -> some View {
        let w = widths(n)
        let toHigh = !(askedHigh[n] ?? false)
        let off = !ready || block != nil
        return HStack(spacing: 6) {
            servoButton("Low", output: n, width: w.low, high: false, off: off)
                .accessibilityLabel("Output \(n) low")
                .accessibilityIdentifier("Low")
            servoButton("Mid", output: n, width: w.middle, high: nil, off: off)
                .accessibilityLabel("Output \(n) middle")
            servoButton("High", output: n, width: w.high, high: true, off: off)
                .accessibilityLabel("Output \(n) high")
            servoButton(toHigh ? "Toggle: high" : "Toggle: low", output: n, width: toHigh ? w.high : w.low, high: toHigh, off: off)
                .accessibilityLabel("Output \(n) toggle, ask for \(toHigh ? "high" : "low")")
        }
    }

    private func servoButton(_ title: String, output: Int, width: Int?, high: Bool?, off: Bool) -> some View {
        Button {
            guard let width else { return }
            send(output: output, width: width, high: high)
        } label: {
            Text(title).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
        }
        .buttonStyle(GCSButtonStyle())
        .disabled(off || width == nil)
    }

    private func send(output n: Int, width: Int, high: Bool?) {
        // Checked again at the tap: this is the second barrier against spinning a motor (BUG-014).
        guard ready, OutputBlock.of(params.params["SERVO\(n)_FUNCTION"]?.value) == nil else { return }
        let goesOut = commands.blockedReason() == nil
        commands.command(Self.setServo, params: [Float(n), Float(width), 0, 0, 0, 0, 0],
                         label: "Output \(n) to \(width) µs") // BUG-002: names the output
        if goesOut, let high { askedHigh[n] = high }
    }

    // MARK: relays

    private var relaySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Relays (shows what the app asked for)").gcsCaption()
            ForEach(0..<4, id: \.self) { relayRow($0) }
        }
    }

    private func relayRow(_ r: Int) -> some View {
        let asked = relays[r]
        var text = "not asked"
        if let asked { text = asked ? "asked: on" : "asked: off" }
        return HStack(spacing: 8) {
            Text(verbatim: "Relay \(r)").font(.system(size: 13, weight: .bold))
            Text(text).font(.system(size: 11)).foregroundColor(theme.muted)
            Spacer(minLength: 4)
            relayButton(r, on: true, asked: asked == true)
            relayButton(r, on: false, asked: asked == false)
        }
    }

    private func relayButton(_ r: Int, on: Bool, asked: Bool) -> some View {
        Button {
            guard ready else { return }
            let goesOut = commands.blockedReason() == nil
            commands.command(Self.setRelay, params: [Float(r), on ? 1 : 0, 0, 0, 0, 0, 0],
                             label: "Relay \(r) \(on ? "on" : "off")")
            if goesOut { relays[r] = on }
        } label: {
            Text(on ? "On" : "Off").frame(minWidth: 36)
        }
        .buttonStyle(GCSButtonStyle(asked ? .primary : .normal))
        .disabled(!ready)
        .accessibilityLabel("Relay \(r) \(on ? "on" : "off")\(asked ? ", last asked" : "")")
    }
}

// MARK: - ESC and battery (Status drawer)

struct ESCStatusSection: View {
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var fast: FastTelemetry
    @Environment(\.gcsTheme) private var theme

    private static let hotTemperature = 90 // °C

    private var motors: [Int] {
        let escs = fast.escs
        let count = max(0, min(fast.escCount, escs.count))
        return (0..<count).filter { escs[$0].rpm > 0 || escs[$0].temperature > 0 || escs[$0].voltage > 0 }
    }

    var body: some View {
        if !motors.isEmpty {
            Section("ESC telemetry") {
                ForEach(motors, id: \.self) { escRow($0) }
            }
        }
        if vehicle.batteryConsumedMah != nil || !vehicle.cellVoltages.isEmpty {
            Section("Battery") { batteryRows }
        }
    }

    @ViewBuilder private func escRow(_ index: Int) -> some View {
        if index < fast.escs.count {
            let esc = fast.escs[index]
            let hot = esc.temperature >= Self.hotTemperature
            HStack(spacing: 8) {
                Text(verbatim: "Motor \(index + 1)").font(.system(size: 13, weight: .bold))
                Spacer(minLength: 4)
                if hot {
                    Image(systemName: "thermometer.sun.fill").foregroundColor(theme.amberText).accessibilityLabel("Hot")
                }
                Text(verbatim: "\(esc.rpm) rpm · \(esc.temperature) °C · " + String(format: "%.1f V · %.1f A", esc.voltage, esc.current))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundColor(hot ? theme.amberText : theme.text)
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    @ViewBuilder private var batteryRows: some View {
        if let used = vehicle.batteryConsumedMah {
            valueRow("Consumed", "\(used) mAh")
        }
        let volts = vehicle.cellVoltages
        ForEach(volts.indices, id: \.self) { i in
            // Above one cell's range it is the pack voltage, reported without per-cell data.
            valueRow(volts.count == 1 && volts[i] > 4.6 ? "Pack voltage" : "Cell \(i + 1)", String(format: "%.2f V", volts[i]))
        }
    }

    private func valueRow(_ name: String, _ value: String) -> some View {
        HStack {
            Text(verbatim: name)
            Spacer()
            Text(verbatim: value).monospacedDigit()
        }
        .font(.system(size: 13))
    }
}
