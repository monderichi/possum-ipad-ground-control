// Design source: prototype/ipad-gcs-ui.html (.thumb-dock / .dock-btn / .dock-arm / .dock-disarm / .dock-sky /
// .dock-amber, .confirm-bar slide-to-confirm, #takeoff-bar) and gui.md §1.2 (no modal alerts over the map).
// Commands go through the same CommandCenter calls ActionsView uses (arm, setMode, MAV_CMD_NAV_TAKEOFF in GUIDED);
// mode numbers are looked up by name in ArduPilotModes.table(for:), so there is no second mode table.
//
// SAFETY: ARM, DISARM (with the Force option) and RTL are never one tap: they open a slide-to-confirm bar that
// must be dragged to >= 95 % (also reachable with VoiceOver's increment action).

import MAVLinkKit
import SwiftUI

/// What the confirm bar is asking for.
enum FlyConfirm: Equatable {
    case arm, disarm, rtl
}

// MARK: - Action dock (right edge)

struct FlyDock: View {
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var commands: CommandCenter
    @EnvironmentObject var link: LinkManager // FA-02
    @ObservedObject private var pilot = PilotSettings.shared
    @AppStorage("actions.takeoffAlt") private var takeoffAlt = 10.0
    @Environment(\.gcsWindow) private var window
    @Binding var confirm: FlyConfirm?
    @Binding var showTakeoff: Bool

    private var firmware: MAVType.Firmware? { MAVType(rawValue: vehicle.vehicleType)?.firmware }
    private var isCopter: Bool { firmware == .copter }
    private var ready: Bool { commands.isAttached && vehicle.heartbeatAlive && !link.isReplaying } // FA-02: inert in demo/replay
    private var capped: Bool { pilot.capActive && isCopter }
    /// Same clamp as ActionsView.effTakeoff (beginner cap limits what is actually sent).
    private var effTakeoff: Double { capped ? min(takeoffAlt, PilotSettings.capAltitude) : takeoffAlt }

    /// Mode id whose name is `name` in this firmware's table (nil when the firmware has no such mode).
    private func modeID(_ name: String) -> UInt32? {
        let table = ArduPilotModes.table(for: MAVType(rawValue: vehicle.vehicleType))
        for (id, n) in table where n == name { return id }
        return nil
    }

    // Not inside `body`: switch with assignments in a @ViewBuilder body is parsed as view building.
    private var holdName: String? {
        switch firmware {
        case .copter, .plane: return modeID("Loiter") != nil ? "Loiter" : nil
        case .rover: return modeID("Hold") != nil ? "Hold" : nil
        case .sub: return modeID("Depth Hold") != nil ? "Depth Hold" : nil
        default: return nil
        }
    }
    private var holdSub: String {
        switch firmware {
        case .sub: return "Hold depth"
        case .rover: return "Stop here"
        default: return "Hold pos"
        }
    }
    private var rtlAvailable: Bool { firmware != .sub && modeID("RTL") != nil }
    private var landName: String? {
        switch firmware {
        case .copter: return modeID("Land") != nil ? "Land" : nil
        case .sub: return modeID("Surface") != nil ? "Surface" : nil
        default: return nil
        }
    }

    var body: some View {
        // FA-01: 96 pt wide below 1000 pt, and 6 pt gaps / 46 pt buttons in a short window (see DockButtonBody).
        VStack(spacing: window.isShort ? 6 : 9) {
            armButton
            if isCopter { takeoffButton }
            if let h = holdName { holdButton(h) }
            if rtlAvailable { rtlButton }
            if let l = landName { landButton(l) }
        }
        .frame(width: window.isNarrow ? FlyMetrics.dockWidthNarrow : FlyMetrics.dockWidthWide)
        .onChange(of: vehicle.heartbeatAlive) { alive in
            if !alive {
                confirm = nil
                showTakeoff = false
            }
        }
    }

    // MARK: buttons

    private var armButton: some View {
        let armed = vehicle.armed
        return Button {
            showTakeoff = false
            confirm = armed ? .disarm : .arm
        } label: {
            DockLabel(title: armed ? "DISARM" : "ARM", sub: "Slide confirm")
        }
        .buttonStyle(DockButtonStyle(tone: armed ? .disarm : .arm))
        .disabled(!ready)
        .accessibilityLabel(armed ? "Disarm, slide to confirm" : "Arm, slide to confirm") // review GUI-2 R6: distinct from ActionsView "Arm"
        .accessibilityIdentifier("dock.arm")
    }

    private var takeoffButton: some View {
        Button {
            confirm = nil
            showTakeoff.toggle()
        } label: {
            DockLabel(title: "TAKEOFF", sub: "\(ActionLimits.text(effTakeoff)) m Guided")
        }
        .buttonStyle(DockButtonStyle(tone: .sky))
        .disabled(!ready)
        .accessibilityLabel("Takeoff bar") // review GUI-2 R6
        .accessibilityIdentifier("dock.takeoff")
    }

    private func holdButton(_ name: String) -> some View {
        Button {
            if let id = modeID(name) { commands.setMode(id, name: name) }
        } label: {
            DockLabel(title: name.uppercased(), sub: holdSub)
        }
        .buttonStyle(DockButtonStyle(tone: .neutral, active: modeID(name) == vehicle.customMode))
        .disabled(!ready)
        .accessibilityLabel("\(name) (dock)") // review GUI-2 R6
        .accessibilityIdentifier("dock.hold")
    }

    private var rtlButton: some View {
        Button {
            showTakeoff = false
            confirm = .rtl
        } label: {
            DockLabel(title: "RTL", sub: "Return home")
        }
        .buttonStyle(DockButtonStyle(tone: .amber, active: modeID("RTL") == vehicle.customMode))
        .disabled(!ready)
        .accessibilityLabel("RTL, slide to confirm") // review GUI-2 R6
        .accessibilityIdentifier("dock.rtl")
    }

    private func landButton(_ name: String) -> some View {
        Button {
            if let id = modeID(name) { commands.setMode(id, name: name) }
        } label: {
            DockLabel(title: name.uppercased(), sub: name == "Surface" ? "Ascend" : "Descend")
        }
        .buttonStyle(DockButtonStyle(tone: .neutral, active: modeID(name) == vehicle.customMode))
        .disabled(!ready)
        .accessibilityLabel("\(name) (dock)") // review GUI-2 R6
        .accessibilityIdentifier("dock.land")
    }
}

/// `.dock-btn-title` (13 pt, 800) over `.dock-btn-sub` (11 pt, 0.8 opacity).
private struct DockLabel: View {
    let title: String
    let sub: String
    @Environment(\.gcsWindow) private var window
    var body: some View {
        // FA-01: narrow windows use 12 / 10 pt text; short windows drop the sub line (the title is the action).
        VStack(spacing: 2) {
            Text(title).font(.system(size: window.isNarrow ? 12 : 13, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.8)
            if !window.isShort {
                Text(sub).font(.system(size: window.isNarrow ? 10 : 11)).opacity(0.8).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// `.dock-btn` + the `.dock-arm / .dock-disarm / .dock-sky / .dock-amber` tints (56 pt high, radius 15).
private struct DockButtonStyle: ButtonStyle {
    enum Tone { case neutral, arm, disarm, sky, amber }
    var tone: Tone
    var active: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        DockButtonBody(tone: tone, active: active, configuration: configuration)
    }
}

private struct DockButtonBody: View {
    @Environment(\.gcsTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.gcsWindow) private var window
    let tone: DockButtonStyle.Tone
    let active: Bool
    let configuration: ButtonStyle.Configuration

    private var tint: Color? {
        switch tone {
        case .neutral: return active ? GCSAccent.sky : nil
        case .arm: return GCSAccent.red
        case .disarm: return GCSAccent.green
        case .sky: return GCSAccent.sky
        case .amber: return GCSAccent.amber
        }
    }
    private var fg: Color {
        switch tone {
        case .neutral: return active ? theme.skyText : theme.text
        case .arm: return theme.redText
        case .disarm: return theme.greenText
        case .sky: return theme.skyText
        case .amber: return theme.amberText
        }
    }

    private var dockBackground: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 15, style: .continuous).fill(theme.panel)
            if let t = tint {
                RoundedRectangle(cornerRadius: 15, style: .continuous).fill(t.opacity(theme.isDark ? 0.22 : 0.16))
            }
        }
    }

    var body: some View {
        configuration.label
            .padding(.horizontal, 4)
            .frame(height: window.isShort ? 46 : 56)
            .foregroundColor(fg)
            // SIM-2: tint over an opaque panel base so text stays readable over bright satellite imagery.
            .background(dockBackground)
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(tint.map { (theme.isDark ? $0 : fg).opacity(0.65) } ?? theme.border, lineWidth: 1))
            .contentShape(Rectangle())
            .shadow(color: Color.black.opacity(0.3), radius: 12, x: 0, y: 5)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(isEnabled ? 1 : 0.55) // SIM-2: disabled stays distinguishable but readable
    }
}

// MARK: - Slide-to-confirm bar (`.confirm-bar`, `#confirm-bar`)

struct FlyConfirmBar: View {
    @Environment(\.gcsTheme) private var theme
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var commands: CommandCenter
    let kind: FlyConfirm
    let dismiss: () -> Void

    @State private var progress: Double = 0

    @State private var dragStart: Double? // review GUI-2 R4
    @State private var force = false

    private static let knob: CGFloat = 44
    private static let threshold = 0.95

    private var tint: Color {
        switch kind {
        case .arm: return GCSAccent.red
        case .disarm: return GCSAccent.green
        case .rtl: return GCSAccent.amber
        }
    }
    private var tintText: Color {
        switch kind {
        case .arm: return theme.redText
        case .disarm: return theme.greenText
        case .rtl: return theme.amberText
        }
    }
    private var title: String {
        switch kind {
        case .arm: return "SLIDE TO ARM MOTORS"
        case .disarm: return force ? "SLIDE TO FORCE DISARM" : "SLIDE TO DISARM"
        case .rtl: return "SLIDE TO RETURN HOME (RTL)"
        }
    }
    private var detail: String? {
        switch kind {
        case .arm: return "Propellers can start spinning. Make sure the area is clear and you can take over with the RC transmitter."
        case .disarm: return force ? "Force disarm stops the motors even in flight: the vehicle will fall. Emergency only." : nil
        case .rtl: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 12, weight: .heavy)).foregroundColor(tintText)
                Spacer()
                if kind == .disarm {
                    Button { force.toggle(); progress = 0 } label: { Text(force ? "Force: ON" : "Force Disarm") }
                        .buttonStyle(GCSButtonStyle(.danger))
                        .accessibilityIdentifier("confirm.force")
                }
                Button { dismiss() } label: { Text("Cancel") }
                    .buttonStyle(GCSButtonStyle())
                    .accessibilityIdentifier("confirm.cancel")
            }
            if let d = detail {
                Text(d).font(.system(size: 11)).foregroundColor(theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            track
            // dismiss when the vehicle already did what was asked (e.g. armed by the transmitter meanwhile)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: 430) // FA-01: was a fixed 430; it now shrinks to the space between the HUD and the dock
        .gcsPanel()
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke((theme.isDark ? tint : tintText).opacity(0.7), lineWidth: 1))
        .onChange(of: vehicle.armed) { armed in
            if (kind == .arm && armed) || (kind == .disarm && !armed) { dismiss() }
        }
        .onChange(of: vehicle.customMode) { mode in
            if kind == .rtl, ArduPilotModes.name(customMode: mode, vehicleType: vehicle.vehicleType) == "RTL" { dismiss() }
        }
        .accessibilityElement(children: .contain) // otherwise the name replaces those of the buttons inside
        .accessibilityIdentifier("confirm.bar")
    }

    /// The slider: a track with a knob that follows the finger; releasing at < 95 % springs back.
    private var track: some View {
        GeometryReader { geo in
            let travel = max(1, geo.size.width - Self.knob)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(theme.input)
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(tint.opacity(0.35))
                    .frame(width: Self.knob + travel * CGFloat(progress))
                Text("\(Int(progress * 100)) %")
                    .font(.system(size: 12, weight: .bold).monospacedDigit()).foregroundColor(theme.muted)
                    .frame(maxWidth: .infinity)
                Circle().fill(tint)
                    .overlay(Image(systemName: "chevron.right.2").font(.system(size: 14, weight: .heavy)).foregroundColor(.white))
                    .frame(width: Self.knob, height: Self.knob)
                    .offset(x: travel * CGFloat(progress))
            }
            .frame(height: Self.knob)
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(theme.border, lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        // review GUI-2 R4: only a drag that STARTS on the knob moves it, by the drag distance, so a
                        // tap at the end of the track can't confirm ARM/DISARM/RTL.
                        if dragStart == nil {
                            guard g.startLocation.x <= Self.knob + travel * CGFloat(progress) else { return }
                            dragStart = progress
                        }
                        let start: Double = dragStart ?? 0
                        progress = min(1, max(0, start + Double(g.translation.width / travel)))
                    }
                    .onEnded { _ in
                        let started = dragStart != nil
                        dragStart = nil
                        if started && progress >= Self.threshold {
                            complete()
                        } else {
                            withAnimation(.easeOut(duration: 0.18)) { progress = 0 }
                        }
                    }
            )
        }
        .frame(height: Self.knob)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.capitalized)
        .accessibilityValue("\(Int(progress * 100)) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                if progress < 0.5 {
                    progress = 0.5
                } else {
                    progress = 1
                    complete()
                }
            case .decrement:
                progress = 0
            @unknown default:
                break
            }
        }
        .accessibilityIdentifier("confirm.slider")
    }

    private func complete() {
        switch kind {
        case .arm:
            commands.arm(true)
        case .disarm:
            commands.arm(false, force: force)
        case .rtl:
            let table = ArduPilotModes.table(for: MAVType(rawValue: vehicle.vehicleType))
            var rtl: UInt32?
            for (id, n) in table where n == "RTL" { rtl = id }
            if let id = rtl { commands.setMode(id, name: "RTL") }
        }
        progress = 0
        dismiss()
    }
}

// MARK: - Takeoff bar (`#takeoff-bar`)

struct FlyTakeoffBar: View {
    @Environment(\.gcsTheme) private var theme
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var commands: CommandCenter
    @EnvironmentObject var link: LinkManager // FA-02
    @ObservedObject private var pilot = PilotSettings.shared
    @AppStorage("actions.takeoffAlt") private var takeoffAlt = 10.0
    let dismiss: () -> Void

    private var capped: Bool { pilot.capActive }
    private var presets: [Double] { capped ? PilotSettings.capTakeoffPresets : [5, 10, 20, 30] }
    private var effTakeoff: Double { capped ? min(takeoffAlt, PilotSettings.capAltitude) : takeoffAlt }
    private var ready: Bool { commands.isAttached && vehicle.heartbeatAlive && !link.isReplaying } // FA-02: inert in demo/replay
    private var guidedMode: UInt32? { ArduPilotModes.guided(for: vehicle.vehicleType) }
    private var inGuided: Bool { guidedMode == vehicle.customMode }
    private var canLaunch: Bool { ready && vehicle.armed && inGuided && ActionLimits.takeoff.ok(effTakeoff) } // BUG-006

    private var hint: String? {
        if !vehicle.armed { return "Arm first (ARM), in GUIDED, then launch." }
        if !inGuided { return "Switch to GUIDED to take off." }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("GUIDED TAKEOFF ALTITUDE").font(.system(size: 12, weight: .heavy)).foregroundColor(theme.skyText)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if capped {
                    Label("Beginner cap", systemImage: "checkmark.shield.fill")
                        .font(.system(size: 11, weight: .bold)).foregroundColor(theme.greenText)
                }
                Spacer()
                Button { dismiss() } label: { Text("Cancel") }
                    .buttonStyle(GCSButtonStyle())
                    .accessibilityIdentifier("takeoff.cancel")
            }
            HStack(spacing: 8) {
                ForEach(presets, id: \.self) { v in
                    Button { takeoffAlt = v } label: { Text(String(format: "%g m", v)) }
                        .buttonStyle(GCSButtonStyle(abs(effTakeoff - v) < 0.001 ? .primary : .normal))
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) { // a row of its own: beside the four heights the words were broken into pieces
                if let h = hint {
                    Text(h).font(.system(size: 11)).foregroundColor(theme.muted)
                }
                Spacer(minLength: 0)
                if !inGuided, guidedMode != nil {
                    Button {
                        if let g = guidedMode { commands.setMode(g, name: "Guided") }
                    } label: { Text("Set GUIDED").fixedSize() }
                        .buttonStyle(GCSButtonStyle())
                        .disabled(!ready)
                        .accessibilityIdentifier("takeoff.guided")
                }
                Button { launch() } label: { Text("Launch Takeoff").fixedSize() }
                    .buttonStyle(GCSButtonStyle(.primary))
                    .disabled(!canLaunch)
                    .accessibilityIdentifier("takeoff.launch")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: 430) // FA-01
        .gcsPanel()
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(theme.skyText.opacity(0.6), lineWidth: 1))
    }

    private func launch() {
        // Same command as ActionsView "Takeoff": MAV_CMD_NAV_TAKEOFF with the altitude in param7 (BUG-006: range-checked above).
        let alt = effTakeoff
        commands.command(MissionCmd.takeoff, params: [0, 0, 0, 0, 0, 0, Float(alt)],
                         label: "Takeoff to \(ActionLimits.text(alt)) m")
        dismiss()
    }
}

// MARK: - Command result toast

/// Shows CommandCenter.lastResult for a few seconds (the dock has no modal alert, so the ACK result needs a place).
struct FlyResultToast: View {
    @Environment(\.gcsTheme) private var theme
    @EnvironmentObject var commands: CommandCenter
    @State private var visibleText: String?
    @State private var token = 0

    var body: some View {
        Group {
            if let t = visibleText {
                HStack(spacing: 8) {
                    Image(systemName: commands.lastResultOK ? "checkmark.circle" : "exclamationmark.triangle.fill")
                        .foregroundColor(commands.lastResultOK ? theme.greenText : theme.amberText)
                    Text(t).font(.system(size: 12, weight: .bold)).lineLimit(2)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .gcsPanel(radius: 12)
                .onTapGesture { visibleText = nil }
                .accessibilityIdentifier("fly.toast")
            }
        }
        .onChange(of: commands.lastResultSeq) { _ in
            guard let n = commands.lastResult, !n.isEmpty else { return }
            visibleText = n
            token += 1
            let mine = token
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                if token == mine { visibleText = nil }
            }
        }
    }
}
