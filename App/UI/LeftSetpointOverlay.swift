// The speed and altitude (or depth) card on the Fly map; sends flight commands only from its Apply and Save buttons. Clean-room implementation from docs/cleanroom/Screen-LeftSetpointOverlay.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

/// What the card offers for one kind of vehicle.
private struct SetpointPlan {
    enum Kind { case copter, rover, sub }
    let kind: Kind
    let speedMax: Double
    let speedStep: Double
    let speedPresets: [Double]

    init?(_ vehicleType: UInt8) {
        switch MAVType(rawValue: vehicleType)?.firmware {
        case .copter?: (kind, speedMax, speedStep, speedPresets) = (.copter, 20, 0.5, [2, 5, 10, 15])
        case .rover?: (kind, speedMax, speedStep, speedPresets) = (.rover, 12, 0.5, [1, 2.5, 5, 8])
        case .sub?: (kind, speedMax, speedStep, speedPresets) = (.sub, 3, 0.1, [0.5, 1, 1.5, 2.5])
        default: return nil
        }
    }

    static let altitudeMax = 120.0
    static let altitudePresets: [Double] = [10, 25, 50, 100]
    static let depthRange: ClosedRange<Double> = -100...0
    static let depthPresets: [Double] = [0, -5, -15, -30, -50]
}

private func limited(_ value: Double, to range: ClosedRange<Double>, otherwise: Double) -> Double {
    value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : otherwise
}

/// The shortest form with an ASCII minus and ".": "2.5", "10", "-5".
private func shortest(_ value: Double) -> String {
    let tenths = (value * 10).rounded() / 10 + 0.0 // + 0.0 turns -0.0 into 0.0
    return tenths == tenths.rounded() ? TelemetryText.number(tenths, decimals: 0) : TelemetryText.number(tenths, decimals: 1)
}

/// The card observes neither telemetry nor the parameters (those are leaf views), so that a slider being dragged is not
/// disturbed by fast redraws (BUG-037).
struct LeftSetpointOverlay: View {
    @Environment(\.gcsTheme) private var theme
    @Environment(\.gcsWindow) private var window
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var commands: CommandCenter
    @EnvironmentObject var link: LinkManager
    @EnvironmentObject var mission: MissionStore
    @ObservedObject private var pilot = PilotSettings.shared
    // Shared with the Actions drawer, which accepts larger values (P-01).
    @AppStorage("actions.speed") private var storedSpeed = 5.0
    @AppStorage("actions.alt") private var storedAltitude = 30.0
    /// nil until the sub's depth is known, so that Apply can never send it to a depth nobody chose.
    @State private var depth: Double?
    @State private var shownByPilot: Bool?
    @State private var note: String?
    @State private var contentHeight: CGFloat = 0
    var maxBodyHeight: CGFloat = 300

    private var plan: SetpointPlan? {
        vehicle.systemID == nil ? nil : SetpointPlan(vehicle.vehicleType)
    }

    // MARK: limits

    private func capped(_ plan: SetpointPlan) -> Bool { plan.kind == .copter && pilot.capActive }

    private func speedRange(_ plan: SetpointPlan) -> ClosedRange<Double> {
        0...(capped(plan) ? min(plan.speedMax, PilotSettings.capSpeed) : plan.speedMax)
    }

    private func altitudeRange(_ plan: SetpointPlan) -> ClosedRange<Double> {
        0...(capped(plan) ? min(SetpointPlan.altitudeMax, PilotSettings.capAltitude) : SetpointPlan.altitudeMax)
    }

    /// P-01: what is shown, checked and sent is the stored value limited to the range that applies now.
    private func speed(_ plan: SetpointPlan) -> Double { limited(storedSpeed, to: speedRange(plan), otherwise: 5) }
    private func altitude(_ plan: SetpointPlan) -> Double { limited(storedAltitude, to: altitudeRange(plan), otherwise: 10) }

    private func writeBack() {
        guard let plan else { return }
        let s = speed(plan)
        if s != storedSpeed { storedSpeed = s }
        guard plan.kind == .copter else { return }
        let a = altitude(plan)
        if a != storedAltitude { storedAltitude = a }
    }

    private func adoptDepth() {
        guard depth == nil, plan?.kind == .sub, vehicle.position != nil, !vehicle.positionStale,
              vehicle.relativeAltitude.isFinite else { return }
        depth = limited((vehicle.relativeAltitude * 2).rounded() / 2, to: SetpointPlan.depthRange, otherwise: 0)
    }

    // MARK: sending

    /// FA-02: a replayed heartbeat must not make the buttons look usable.
    private var ready: Bool { commands.isAttached && vehicle.heartbeatAlive && !link.isReplaying }

    private var guided: Bool { ArduPilotModes.guided(for: vehicle.vehicleType) == vehicle.customMode }

    /// P-10: with an old position, a height change would also move the vehicle to that old point.
    private var positionUsable: Bool { vehicle.position != nil && !vehicle.positionStale }

    private func speedAllowed(_ plan: SetpointPlan) -> Bool { ready && ActionLimits.speed.ok(speed(plan)) }

    private func altitudeAllowed(_ plan: SetpointPlan) -> Bool {
        plan.kind == .copter && ready && guided && positionUsable && ActionLimits.altitude.ok(altitude(plan))
    }

    private func depthAllowed(_ plan: SetpointPlan) -> Bool {
        guard plan.kind == .sub, let depth, depth.isFinite, depth <= 0 else { return false }
        return ready && guided && positionUsable && vehicle.systemID != nil
    }

    private func applySpeed() {
        guard let plan, speedAllowed(plan) else { return }
        let value = speed(plan)
        note = nil
        // MAV_CMD_DO_CHANGE_SPEED: ground speed, throttle unchanged.
        commands.command(178, params: [1, Float(value), -1, 0], label: "Speed \(TelemetryText.number(value, decimals: 1)) m/s")
    }

    private func applyAltitude() {
        guard let plan, altitudeAllowed(plan), let here = vehicle.position else { return }
        let value = altitude(plan)
        if mission.guidedGoTo(here, altitude: Float(value)) {
            note = "Altitude target \(shortest(value)) m sent."
        } else {
            note = mission.banner ?? "Altitude target not sent."
        }
    }

    private func applyDepth() {
        guard let plan, depthAllowed(plan), let depth, let here = vehicle.position, let system = vehicle.systemID,
              // BUG-003/-004: exact conversion, so no coordinate can trap.
              let latitude = Int32(exactly: (here.latitude * 1e7).rounded()),
              let longitude = Int32(exactly: (here.longitude * 1e7).rounded()) else { return }
        // Frame 6 = global, altitude relative to home (the surface). Mask 4088 uses x, y and z: ArduSub
        // silently drops a target that ignores x and y.
        commands.send?(MAV.SetPositionTargetGlobalInt(latInt: latitude, lonInt: longitude, alt: Float(depth),
                                                      typeMask: 4088, targetSystem: system,
                                                      targetComponent: vehicle.componentID, coordinateFrame: 6))
        note = "Depth target \(shortest(depth)) m sent. ArduSub does not confirm it."
    }

    private func saveCruise(_ params: ParameterStore) {
        // Stored parameter: never while armed.
        guard let plan, plan.kind == .rover, ready, !vehicle.armed, params.isAttached, speed(plan) > 0 else { return }
        let value = speed(plan)
        params.set("CRUISE_SPEED", Float(value))
        note = "Write of CRUISE_SPEED = \(TelemetryText.number(value, decimals: 1)) requested."
    }

    // MARK: layout

    var body: some View {
        // The stack exists also when empty, so the task below follows every change.
        VStack(spacing: 0) {
            if let plan {
                // FA-01: narrow windows start collapsed until the pilot decides otherwise.
                if shownByPilot ?? !window.isNarrow {
                    card(plan)
                } else {
                    pill(plan)
                }
            }
        }
        .task(id: "\(storedSpeed)|\(storedAltitude)|\(pilot.capActive)|\(vehicle.vehicleType)|\(vehicle.systemID ?? 0)") {
            writeBack()
        }
        .onAppear { adoptDepth() }
        .onReceive(vehicle.fast.objectWillChange.receive(on: DispatchQueue.main)) { _ in adoptDepth() }
        .onChange(of: vehicle.systemID) { _ in
            depth = nil
            note = nil
        }
    }

    private func pill(_ plan: SetpointPlan) -> some View {
        var summary = "\(TelemetryText.number(speed(plan), decimals: 1)) m/s"
        if plan.kind == .copter { summary += " \u{00B7} \(shortest(altitude(plan))) m" }
        if plan.kind == .sub { summary += " \u{00B7} depth \(depth.map(shortest) ?? "\u{2014}") m" }
        return Button { shownByPilot = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3").foregroundColor(theme.skyText)
                Text(verbatim: summary).lineLimit(1).minimumScaleFactor(0.7)
            }
            .font(.system(size: 12, weight: .bold).monospacedDigit())
            .padding(.horizontal, 10)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .gcsPanel(radius: 11)
        .frame(maxWidth: 190, alignment: .leading)
        .accessibilityLabel("Show speed and altitude card")
        .accessibilityIdentifier("setpoint.pill")
    }

    private var bodyLimit: CGFloat {
        var limit = min(360, max(120, maxBodyHeight))
        if window.isShort { limit = min(limit, 200) }
        return limit
    }

    private func card(_ plan: SetpointPlan) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header(plan)
            // SIM-1: scrolls only when the content does not fit.
            ScrollView(.vertical, showsIndicators: true) {
                content(plan)
                    // A permanent scroll bar (Mac) must not lie over the "+" buttons. Always free, so that the height
                    // does not depend on whether it scrolls.
                    .padding(.trailing, 12)
                    .background(GeometryReader { geo in
                        Color.clear
                            .onAppear { contentHeight = geo.size.height }
                            .onChange(of: geo.size.height) { contentHeight = $0 }
                    })
            }
            .frame(height: contentHeight > 0 ? min(contentHeight, bodyLimit) : bodyLimit)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: 244)
        .gcsPanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("setpoint.card")
    }

    private func header(_ plan: SetpointPlan) -> some View {
        let title = plan.kind == .copter ? "Speed & altitude" : plan.kind == .sub ? "Speed & depth" : "Speed"
        return HStack {
            Text(verbatim: title).gcsCaption()
            Spacer()
            if contentHeight > bodyLimit + 1 {
                Label("More", systemImage: "arrow.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(theme.muted)
                    .accessibilityLabel("Scroll for more")
            }
            Button { shownByPilot = false } label: { Image(systemName: "chevron.up") }
                .buttonStyle(GCSButtonStyle())
                .accessibilityLabel("Collapse speed and altitude card")
                .accessibilityIdentifier("setpoint.hide")
        }
    }

    // Speed comes first: the UI tests take the first button of a label for speed, the last for altitude or depth.
    private func content(_ plan: SetpointPlan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            speedBlock(plan)
            Divider().overlay(theme.border)
            switch plan.kind {
            case .copter: altitudeBlock(plan)
            case .sub: depthBlock(plan)
            case .rover: roverBlock(plan)
            }
            notes(plan)
        }
    }

    private func speedBlock(_ plan: SetpointPlan) -> some View {
        VStack(spacing: 6) {
            SetpointControl(
                name: "Target speed", title: "Speed", source: .speed, range: speedRange(plan), step: plan.speedStep,
                presets: plan.speedPresets, value: speed(plan),
                shown: "\(TelemetryText.number(speed(plan), decimals: 1)) m/s",
                set: { storedSpeed = limited($0, to: speedRange(plan), otherwise: 5) })
            apply("Apply speed", id: "setpoint.apply", enabled: speedAllowed(plan), action: applySpeed)
        }
    }

    private func altitudeBlock(_ plan: SetpointPlan) -> some View {
        VStack(spacing: 6) {
            SetpointControl(
                name: "Target altitude", title: "Altitude", source: .altitude, range: altitudeRange(plan), step: 1,
                presets: SetpointPlan.altitudePresets, value: altitude(plan), shown: "\(shortest(altitude(plan))) m",
                set: { storedAltitude = limited($0, to: altitudeRange(plan), otherwise: 10) })
            SetpointFenceWarning(target: altitude(plan))
            apply("Apply altitude", id: "setpoint.apply.alt", enabled: altitudeAllowed(plan), action: applyAltitude)
        }
    }

    private func depthBlock(_ plan: SetpointPlan) -> some View {
        VStack(spacing: 6) {
            SetpointControl(
                name: "Target depth", title: "Depth", source: .altitude, range: SetpointPlan.depthRange, step: 0.5,
                presets: SetpointPlan.depthPresets, value: depth,
                shown: depth.map { "\(shortest($0)) m" } ?? "\u{2014}",
                set: { depth = limited($0, to: SetpointPlan.depthRange, otherwise: depth ?? 0) })
            apply("Apply depth", id: "setpoint.apply.depth", enabled: depthAllowed(plan), action: applyDepth)
        }
    }

    private func roverBlock(_ plan: SetpointPlan) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            hint("This vehicle has only speed control here.")
            SetpointCruiseSave(enabled: ready && !vehicle.armed && speed(plan) > 0, action: saveCruise)
            if vehicle.armed { hint("CRUISE_SPEED can only be saved while disarmed.") }
        }
    }

    @ViewBuilder
    private func notes(_ plan: SetpointPlan) -> some View {
        if capped(plan) {
            hint("Beginner cap active: at most \(shortest(PilotSettings.capSpeed)) m/s and \(shortest(PilotSettings.capAltitude)) m.")
        }
        if plan.kind != .rover && vehicle.positionStale {
            warn("Position data is stale: \(plan.kind == .sub ? "depth" : "altitude") targets are off until it is fresh.")
        }
        if plan.kind != .rover && !guided {
            hint(plan.kind == .sub
                 ? "Depth targets are only sent in GUIDED. ALT_HOLD keeps the current depth."
                 : "Altitude targets are only sent in GUIDED.")
        }
        if let note { hint(note) }
        if let result = commands.lastResult {
            Text(verbatim: result)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(commands.lastResultOK ? theme.muted : theme.amberText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11))
            .foregroundColor(theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func warn(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(theme.amberText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func apply(_ title: String, id: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(verbatim: title).frame(maxWidth: .infinity) }
            .buttonStyle(GCSButtonStyle(.primary))
            .disabled(!enabled)
            .accessibilityIdentifier(id)
    }
}

/// Name, current value, target, slider with minus and plus, and presets. Changing it sends nothing.
private struct SetpointControl: View {
    @Environment(\.gcsTheme) private var theme
    let name: String
    let title: String
    let source: SetpointCurrent.Source
    let range: ClosedRange<Double>
    let step: Double
    let presets: [Double]
    let value: Double?
    let shown: String
    let set: (Double) -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: title).font(.system(size: 12, weight: .heavy))
                SetpointCurrent(source: source)
                Spacer(minLength: 2)
                Text(verbatim: shown)
                    .font(.system(size: 17, weight: .bold).monospacedDigit())
                    .foregroundColor(theme.skyText)
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                stepButton("minus", label: "Decrease", by: -step)
                Slider(value: Binding(get: { value ?? 0 }, set: { set($0) }), in: range, step: step)
                    .accessibilityLabel(name)
                    .accessibilityValue(shown)
                stepButton("plus", label: "Increase", by: step)
            }
            // BUG-042: every button has its own tap area with a gap to the next.
            HStack(spacing: 6) {
                ForEach(presets, id: \.self) { preset($0) }
            }
        }
    }

    private func stepButton(_ icon: String, label: String, by delta: Double) -> some View {
        Button {
            set((((value ?? 0) + delta) * 10).rounded() / 10)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .frame(width: 32, height: 30)
                .gcsCard(radius: 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func preset(_ number: Double) -> some View {
        let active = value.map { abs($0 - number) < 0.01 } ?? false
        return Button {
            set(number) // limited by the caller: above the cap it gives the cap
        } label: {
            Text(verbatim: shortest(number))
                .font(.system(size: 12, weight: .bold).monospacedDigit())
                .foregroundColor(active ? .white : range.contains(number) ? theme.text : theme.muted)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(active ? GCSAccent.sky : theme.card))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(theme.border, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The only part of the card that follows 10 Hz telemetry.
private struct SetpointCurrent: View {
    enum Source { case speed, altitude }
    @Environment(\.gcsTheme) private var theme
    @EnvironmentObject private var fast: FastTelemetry
    let source: Source

    var body: some View {
        // ArduSub's relative altitude is negative below the surface, the same sign as the depth target.
        Text(verbatim: "Now \(TelemetryText.number(source == .speed ? fast.groundspeed : fast.relativeAltitude, decimals: 1))")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundColor(theme.muted)
            .lineLimit(1)
    }
}

private struct SetpointFenceWarning: View {
    @Environment(\.gcsTheme) private var theme
    @EnvironmentObject private var params: ParameterStore
    let target: Double

    var body: some View {
        if let enabled = params.params["FENCE_ENABLE"]?.value, enabled != 0,
           let limit = params.params["FENCE_ALT_MAX"]?.value, limit.isFinite, target > Double(limit) {
            Text(verbatim: "Above the fence limit of \(shortest(Double(limit))) m: the fence will act.")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(theme.amberText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct SetpointCruiseSave: View {
    @EnvironmentObject private var params: ParameterStore
    let enabled: Bool
    let action: (ParameterStore) -> Void

    var body: some View {
        Button { action(params) } label: { Text("Save as CRUISE_SPEED").frame(maxWidth: .infinity) }
            .buttonStyle(GCSButtonStyle())
            .disabled(!enabled || !params.isAttached)
            .accessibilityIdentifier("setpoint.saveCruise")
    }
}
