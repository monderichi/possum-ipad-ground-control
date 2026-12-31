// The Actions drawer: modes, arming, takeoff, speed, altitude, mission restart, home, reboot and the camera card. Clean-room implementation from docs/cleanroom/Screen-ActionsView.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

/// Accepted ranges for the values the app puts into flight commands (BUG-006).
enum ActionLimits {
    case takeoff, speed, altitude, flyHere

    private var range: ClosedRange<Double> {
        switch self {
        case .takeoff: return 1...500     // m above home
        case .speed: return 0.1...50      // m/s
        case .altitude: return 1...1000   // m above home
        case .flyHere: return 2...500     // m above home
        }
    }

    func ok(_ v: Double) -> Bool { v.isFinite && range.contains(v) }

    /// Whole number for labels. No integer conversion: a stored 1e20 once crashed the page (BUG-006).
    static func text(_ v: Double) -> String {
        guard v.isFinite else { return "?" }
        let s = String(format: "%.0f", v)
        return s == "-0" ? "0" : s
    }
}

/// What a confirmation alert is asking about.
private enum ActionAsk: Equatable {
    case arm, disarm
    case takeoff(Double)
    case restart, setHome, reboot

    var title: String {
        switch self {
        case .arm: return "Arm the motors?"
        case .disarm: return "Disarm?"
        case .takeoff(let h): return "Take off to \(ActionLimits.text(h)) m?"
        case .restart: return "Restart the mission?"
        case .setHome: return "Set home here?"
        case .reboot: return "Reboot the autopilot?"
        }
    }

    var message: String {
        switch self {
        case .arm:
            return "Propellers can start spinning. Make sure the area is clear and keep the RC transmitter at hand."
        case .disarm:
            return "Force disarm stops the motors even in flight: the vehicle falls. Use it only in an emergency."
        case .takeoff(let h):
            return "The vehicle climbs to \(ActionLimits.text(h)) m above home at once. Make sure the area is clear."
        case .restart:
            return "The vehicle goes back to the first mission item. In Auto it turns towards it at once."
        case .setHome:
            return "Return-to-launch will come back to this position, and relative heights will count from here."
        case .reboot:
            return "The link drops for some seconds while the autopilot restarts."
        }
    }
}

struct ActionsView: View {
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var commands: CommandCenter
    @EnvironmentObject var mission: MissionStore
    @EnvironmentObject var link: LinkManager
    @ObservedObject private var pilot = PilotSettings.shared
    @Environment(\.gcsTheme) private var theme

    @AppStorage("actions.takeoffAlt") private var takeoffAlt = 10.0
    @AppStorage("actions.speed") private var speed = 5.0
    @AppStorage("actions.alt") private var altitude = 30.0

    @State private var takeoffValid = true
    @State private var speedValid = true
    @State private var altitudeValid = true
    @State private var modeChoice: UInt32 = 0
    @State private var ask: ActionAsk?
    @State private var showMissionBanner = false

    // MARK: state

    private var firmware: MAVType.Firmware? { MAVType(rawValue: vehicle.vehicleType)?.firmware }
    private var isCopter: Bool { firmware == .copter }
    // FA-02: demo and replay send nothing, so the controls are off and the page says why.
    private var ready: Bool { commands.isAttached && vehicle.heartbeatAlive && !link.isReplaying }
    private var inGuided: Bool { ArduPilotModes.guided(for: vehicle.vehicleType) == vehicle.customMode }

    // P-01: the beginner cap limits what is sent, not only what is shown; the typed value stays as it is.
    private var capped: Bool { pilot.capActive && isCopter }
    private var sentTakeoff: Double { capped ? min(takeoffAlt, PilotSettings.capAltitude) : takeoffAlt }
    private var sentAltitude: Double { capped ? min(altitude, PilotSettings.capAltitude) : altitude }
    private var sentSpeed: Double { capped ? min(speed, PilotSettings.capSpeed) : speed }

    private var canTakeoff: Bool {
        ready && isCopter && vehicle.armed && inGuided && takeoffValid && ActionLimits.takeoff.ok(sentTakeoff)
    }

    private var canChangeAltitude: Bool {
        // P-10: the command carries the vehicle's position, so an old one would send it sideways.
        ready && inGuided && !vehicle.positionStale && vehicle.position != nil
            && altitudeValid && ActionLimits.altitude.ok(sentAltitude)
    }

    private var hasModes: Bool { !ArduPilotModes.table(for: MAVType(rawValue: vehicle.vehicleType)).isEmpty }

    // MARK: body

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            status
            modeSection
            armSection
            if isCopter { takeoffSection }
            navigationSection
            rebootSection
            GimbalView()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear(perform: prepare)
        .onChange(of: vehicle.customMode) { modeChoice = $0 }
        .onChange(of: vehicle.vehicleType) { _ in modeChoice = vehicle.customMode }
        .alert(ask?.title ?? "", isPresented: askShown, presenting: ask) { what in
            alertButtons(what)
        } message: { what in
            Text(what.message)
        }
    }

    private var askShown: Binding<Bool> {
        Binding(get: { ask != nil }, set: { if !$0 { ask = nil } })
    }

    private func prepare() {
        // BUG-006: a stored value outside its range goes back to the default.
        if !ActionLimits.takeoff.ok(takeoffAlt) { takeoffAlt = 10 }
        if !ActionLimits.speed.ok(speed) { speed = 5 }
        if !ActionLimits.altitude.ok(altitude) { altitude = 30 }
        modeChoice = vehicle.customMode
    }

    // MARK: result line

    @ViewBuilder private var status: some View {
        if link.isReplaying {
            note("Demo / replay: commands are not sent to any vehicle.", symbol: "play.slash")
        } else if !commands.isAttached || !vehicle.heartbeatAlive {
            note("Connect to a vehicle to send commands.", symbol: "antenna.radiowaves.left.and.right.slash")
        }
        if let result = commands.lastResult {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: commands.lastResultOK ? "checkmark.circle" : "exclamationmark.triangle.fill")
                    .foregroundColor(commands.lastResultOK ? theme.greenText : theme.amberText)
                Text(result).font(.system(size: 12, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func note(_ text: String, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12))
        .foregroundColor(theme.amberText)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundColor(theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: flight mode

    private var quickModes: [UInt32] {
        var list = ArduPilotModes.quickModes(for: vehicle.vehicleType)
        if firmware == .rover, !list.contains(5) {
            list.insert(5, at: min(1, list.count)) // Loiter
        }
        return list
    }

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Flight mode").gcsCaption()
            Text("Vehicle reports: \(vehicle.modeName)").font(.system(size: 13, weight: .bold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 6)], spacing: 6) {
                ForEach(quickModes, id: \.self) { quickModeButton($0) }
            }
            if hasModes {
                HStack(spacing: 8) {
                    modeMenu
                    Button { apply(modeChoice) } label: { Text("Set mode").fixedSize() }
                        .buttonStyle(GCSButtonStyle())
                        .disabled(!ready || commands.pending.contains(MAVCmd.doSetMode))
                }
            }
        }
    }

    private func modeName(_ number: UInt32) -> String {
        ArduPilotModes.name(customMode: number, vehicleType: vehicle.vehicleType)
    }

    private func apply(_ number: UInt32) {
        commands.setMode(number, name: modeName(number))
    }

    private func quickModeButton(_ number: UInt32) -> some View {
        let active = vehicle.systemID != nil && number == vehicle.customMode
        return Button { apply(number) } label: {
            Text(modeName(number)).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
        }
        .buttonStyle(GCSButtonStyle(active ? .primary : .normal))
        .disabled(!ready)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // BUG-040: the menu is only redrawn when what it shows changes.
    private var modeMenu: some View {
        let table = ArduPilotModes.table(for: MAVType(rawValue: vehicle.vehicleType))
        let numbers = table.keys.sorted()
        return Steady(key: [modeChoice, vehicle.vehicleType, theme.isDark]) {
            Menu {
                ForEach(numbers, id: \.self) { number in
                    Button(table[number] ?? "") { modeChoice = number }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(modeName(modeChoice)).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                }
                .font(.system(size: 12, weight: .bold))
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .foregroundColor(theme.text)
                .gcsCard(radius: 10)
                .contentShape(Rectangle())
            }
        }
        .equatable()
    }

    // MARK: arming

    private var armedText: String {
        if vehicle.systemID == nil { return "State unknown" }
        return vehicle.armed ? "ARMED" : "Motors off"
    }

    private var armSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Arming").gcsCaption()
            Text(armedText)
                .font(.system(size: 15, weight: .heavy))
                .foregroundColor(vehicle.armed ? theme.redText : theme.text)
            HStack(spacing: 10) {
                Button { ask = .arm } label: { Text("Arm").frame(maxWidth: .infinity) }
                    .buttonStyle(GCSButtonStyle(.danger))
                    .disabled(!ready || vehicle.armed)
                    .accessibilityIdentifier("actions.arm")
                Button { ask = .disarm } label: { Text("Disarm").frame(maxWidth: .infinity) }
                    .buttonStyle(GCSButtonStyle())
                    .disabled(!ready || !vehicle.armed)
                    .accessibilityIdentifier("actions.disarm")
            }
        }
    }

    // MARK: takeoff

    private var takeoffSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Guided takeoff").gcsCaption()
            if capped {
                Label("Beginner cap on: at most \(ActionLimits.text(PilotSettings.capAltitude)) m and \(ActionLimits.text(PilotSettings.capSpeed)) m/s",
                      systemImage: "checkmark.shield.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(theme.greenText)
                HStack(spacing: 6) {
                    ForEach(PilotSettings.capTakeoffPresets, id: \.self) { height in
                        Button { takeoffAlt = height } label: { Text("\(ActionLimits.text(height)) m").fixedSize() }
                            .buttonStyle(GCSButtonStyle(takeoffAlt == height ? .primary : .normal))
                    }
                }
            }
            HStack(spacing: 8) {
                numberField("m", value: $takeoffAlt, valid: $takeoffValid)
                Text("m").font(.system(size: 12))
                Spacer(minLength: 0)
                Button { ask = .takeoff(sentTakeoff) } label: { Text("Takeoff").fixedSize() }
                    .buttonStyle(GCSButtonStyle(.primary))
                    .disabled(!canTakeoff)
            }
            hint("Order: Guided mode, arm, take off. Height 1 to 500 m above home.")
        }
    }

    // MARK: speed, altitude, mission, home

    private var navigationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Navigation").gcsCaption()
            HStack(spacing: 8) {
                numberField("m/s", value: $speed, valid: $speedValid)
                Text("m/s").font(.system(size: 12))
                Spacer(minLength: 0)
                Button { changeSpeed() } label: { Text("Change speed").fixedSize() }
                    .buttonStyle(GCSButtonStyle())
                    .disabled(!ready || !speedValid || !ActionLimits.speed.ok(sentSpeed))
            }
            if isCopter || firmware == .plane {
                HStack(spacing: 8) {
                    numberField("m", value: $altitude, valid: $altitudeValid)
                    Text("m").font(.system(size: 12))
                    Spacer(minLength: 0)
                    Button { changeAltitude() } label: { Text("Change altitude").fixedSize() }
                        .buttonStyle(GCSButtonStyle())
                        .disabled(!canChangeAltitude)
                }
                hint("Altitude needs Guided mode and a current position.")
            }
            HStack(spacing: 8) {
                Button { ask = .restart } label: { Text("Restart mission").lineLimit(1).frame(maxWidth: .infinity) }
                    .buttonStyle(GCSButtonStyle())
                    .disabled(!ready)
                Button { ask = .setHome } label: { Text("Set home here").lineLimit(1).frame(maxWidth: .infinity) }
                    .buttonStyle(GCSButtonStyle())
                    .disabled(!ready || vehicle.position == nil)
            }
            if showMissionBanner, let banner = mission.banner {
                hint(banner)
            }
        }
    }

    private func numberField(_ title: String, value: Binding<Double>, valid: Binding<Bool>) -> some View {
        DecimalField(title, value: value, isValid: valid)
            .keyboardType(.decimalPad)
            .font(.system(size: 14).monospacedDigit())
            .multilineTextAlignment(.trailing)
            .padding(.horizontal, 8)
            .frame(width: 84, height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.input))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(theme.border, lineWidth: 1))
    }

    private var rebootSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Autopilot").gcsCaption()
            Button { ask = .reboot } label: { Text("Reboot autopilot").frame(maxWidth: .infinity) }
                .buttonStyle(GCSButtonStyle(.danger))
                .disabled(!ready || vehicle.armed)
            if vehicle.armed { hint("Disarm before rebooting.") }
        }
    }

    // MARK: commands

    @ViewBuilder private func alertButtons(_ what: ActionAsk) -> some View {
        switch what {
        case .arm:
            Button("Arm") { confirm(what) }
        case .disarm:
            Button("Disarm") { confirm(what) }
            // Always sent once the pilot asks for it, also if the heartbeat was lost meanwhile.
            Button("Force disarm", role: .destructive) { commands.arm(false, force: true) }
        case .takeoff:
            Button("Take off") { confirm(what) }
        case .restart:
            Button("Restart") { confirm(what) }
        case .setHome:
            Button("Set home") { confirm(what) }
        case .reboot:
            Button("Reboot", role: .destructive) { confirm(what) }
        }
        Button("Cancel", role: .cancel) {}
    }

    /// The conditions are checked again here: they can change while the alert is open.
    private func confirm(_ what: ActionAsk) {
        switch what {
        case .arm:
            guard ready, !vehicle.armed else { return notSent("Arm") }
            commands.arm(true)
        case .disarm:
            guard ready, vehicle.armed else { return notSent("Disarm") }
            commands.arm(false)
        case .takeoff(let height):
            // The height sent is the one the alert named, and only if it is still the one the page would send.
            guard canTakeoff, height == sentTakeoff else { return notSent("Takeoff") }
            commands.command(MissionCmd.takeoff, params: [0, 0, 0, 0, 0, 0, Float(height)],
                             label: "Takeoff to \(ActionLimits.text(height)) m")
        case .restart:
            guard ready else { return notSent("Restart mission") }
            mission.setCurrent(1) // item 0 is home
            showMissionBanner = true
        case .setHome:
            guard ready, vehicle.position != nil else { return notSent("Set home here") }
            setHome()
        case .reboot:
            guard ready, !vehicle.armed else { return notSent("Reboot") }
            commands.reboot()
        }
    }

    private func notSent(_ action: String) {
        commands.announce("\(action): not sent, the vehicle's state changed", ok: false)
    }

    private func changeSpeed() {
        let value = sentSpeed
        guard ready, speedValid, ActionLimits.speed.ok(value) else { return }
        // p1 = 1 ground speed, p3 = -1 leaves the throttle alone, p4 = 0 absolute.
        commands.command(MissionCmd.doChangeSpeed, params: [1, Float(value), -1, 0, 0, 0, 0],
                         label: "Change speed to \(String(format: "%.1f", value)) m/s")
    }

    private func changeAltitude() {
        let value = sentAltitude
        guard canChangeAltitude, let position = vehicle.position else { return }
        showMissionBanner = true
        if mission.guidedGoTo(position, altitude: Float(value)) {
            commands.announce("Change altitude to \(ActionLimits.text(value)) m: sent", ok: true)
        } else {
            commands.announce(mission.banner ?? "Change altitude: not sent", ok: false)
        }
    }

    private func setHome() {
        let refused = commands.blockedReason() != nil
        commands.command(179, params: [1, 0, 0, 0, 0, 0, 0], label: "Set home here") // MAV_CMD_DO_SET_HOME
        guard !refused else { return }
        let center = commands
        Task { @MainActor in
            // Ask for the new home so that the map shows it, unless the vehicle refused.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            var waits = 0
            while center.pending.contains(179), waits < 40 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                waits += 1
            }
            if !center.lastResultOK, center.lastResult?.hasPrefix("Set home here") == true { return }
            center.requestMessage(242) // HOME_POSITION
        }
    }
}
