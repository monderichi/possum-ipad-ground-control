// The Control drawer: manual driving of ArduSub and ArduRover. Clean-room implementation from docs/cleanroom/Screen-ControlView.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

struct ControlView: View {
    @EnvironmentObject var manual: ManualControl
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var link: LinkManager
    @Environment(\.gcsTheme) private var theme
    @Environment(\.gcsWindow) private var window

    /// Counts refused switch-on requests: the change redraws the switch so that it shows off again.
    @State private var refusals = 0

    var body: some View {
        let kind = ManualControl.kind(vehicleType: vehicle.vehicleType)
        if kind == .unsupported {
            // A copter or plane is never driven from here: no switch, no sticks.
            Text("Manual control is only for ArduSub and ArduRover vehicles.")
                .font(.system(size: 13))
                .foregroundColor(theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // As low as possible: the pilot steers by the map behind this panel.
            VStack(alignment: .leading, spacing: 6) {
                switchSection
                if manual.usingGamepad {
                    gainSection
                    bars(kind, columns: window.isNarrow ? 1 : 2)
                    buttonLights(perRow: 16)
                } else {
                    // The room depends on the window, the flight display and the dock. Too wide would cover ARM and RTL.
                    ViewThatFits(in: .horizontal) {
                        // The values between the two thumbs.
                        HStack(alignment: .center, spacing: 14) {
                            leftPad(kind, 120)
                            VStack(spacing: 8) {
                                gainSection
                                bars(kind, columns: 1)
                                buttonLights(perRow: 8)
                            }
                            .frame(minWidth: 0, idealWidth: 170, maxWidth: .infinity)
                            rightPad(kind, 120)
                        }
                        stacked(kind, 120)
                        stacked(kind, 90)
                        stacked(kind, 60)
                        stacked(kind, 40)
                    }
                }
            }
        }
    }

    // MARK: switch

    // Opt-in per session: nothing here stores the switch or turns it on by itself.
    private var enabledBinding: Binding<Bool> {
        Binding(get: { manual.enabled }, set: { on in
            manual.setEnabled(on)
            if on && !manual.enabled { refusals += 1 }
        })
    }

    private var switchSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 20) {
                Toggle(isOn: enabledBinding) {
                    Text("Manual control").font(.system(size: 14, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                }
                // Turning off is never blocked.
                .disabled(!manual.enabled && (!vehicle.heartbeatAlive || link.isReplaying))
                if let name = manual.gamepadName {
                    Toggle(isOn: $manual.useGamepad) {
                        Text("Controller: \(name)").font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .accessibilityLabel("Use game controller: \(name)")
                }
            }
            Text("\(stateText) Active: \(manual.usingGamepad ? "game controller" : "on-screen sticks").")
                .font(.system(size: 11, weight: manual.enabled ? .bold : .regular))
                .foregroundColor(manual.enabled ? theme.amberText : theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var stateText: String {
        if manual.enabled {
            return "Sending control frames 10 times a second. It turns off by itself when the link drops."
        }
        if link.isReplaying { return "Demo / replay: nothing is sent to any vehicle." }
        if !vehicle.heartbeatAlive { return "Nothing is sent. Connect to the vehicle first." }
        if refusals > 0 { return "Nothing is sent. It could not be turned on: check the link." }
        return "Nothing is sent. Turn it on again in every session."
    }

    // MARK: gain

    private var gainSection: some View {
        let percent = String(format: "%.0f", manual.gain * 100)
        return HStack(spacing: 8) {
            Text(verbatim: "Gain \(percent) %").font(.system(size: 12).monospacedDigit()).fixedSize()
            Slider(value: $manual.gain, in: 0.1...1.0, step: 0.05)
                .accessibilityLabel("Gain")
                .accessibilityValue("\(percent) percent")
        }
    }

    // MARK: sticks

    /// The values below the sticks.
    private func stacked(_ kind: ManualControl.Kind, _ size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 0) {
                leftPad(kind, size)
                Spacer(minLength: 8)
                rightPad(kind, size)
            }
            gainSection
            bars(kind, columns: 1)
            buttonLights(perRow: size < 90 ? 8 : 16)
        }
        .frame(minWidth: 0, idealWidth: 2 * size + 16, maxWidth: .infinity)
    }

    // Always side by side: they are used with two thumbs.
    private func leftPad(_ kind: ManualControl.Kind, _ size: CGFloat) -> some View {
        JoystickPad(value: $manual.leftStick, title: kind == .sub ? "Left: up/down and yaw" : "Left: throttle", size: size)
    }

    private func rightPad(_ kind: ManualControl.Kind, _ size: CGFloat) -> some View {
        JoystickPad(value: $manual.rightStick, title: kind == .sub ? "Right: forward and lateral" : "Right: steering", size: size)
    }

    // MARK: live values

    private func bars(_ kind: ManualControl.Kind, columns: Int) -> some View {
        let f = manual.frame
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: columns), spacing: 4) {
            if kind == .sub {
                AxisBar(title: "Forward (x)", value: f.x, centre: 0, span: 1000)
                AxisBar(title: "Lateral (y)", value: f.y, centre: 0, span: 1000)
                AxisBar(title: "Heave (z)", value: f.z, centre: 500, span: 500)
                AxisBar(title: "Yaw (r)", value: f.r, centre: 0, span: 1000)
            } else {
                AxisBar(title: "Throttle (z)", value: f.z, centre: 0, span: 1000)
                AxisBar(title: "Steering (y)", value: f.y, centre: 0, span: 1000)
            }
        }
    }

    private func buttonLights(perRow: Int) -> some View {
        let mask = manual.frame.buttons
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: perRow), spacing: 3) {
            ForEach(0..<16, id: \.self) { n in
                let lit = mask & (UInt16(1) << UInt16(n)) != 0
                Text(verbatim: "\(n)")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundColor(lit ? .white : theme.muted)
                    .frame(maxWidth: .infinity)
                    .frame(height: 16)
                    .background(RoundedRectangle(cornerRadius: 5).fill(lit ? GCSAccent.sky : theme.card))
                    .accessibilityLabel("Button \(n) \(lit ? "pressed" : "released")")
            }
        }
    }
}

/// A bar that starts in the middle and shows sign and size of one axis.
private struct AxisBar: View {
    let title: String
    let value: Int
    let centre: Int
    let span: Int
    @Environment(\.gcsTheme) private var theme

    /// -1 to 1, so that the fill never leaves the track.
    private var fraction: CGFloat {
        let f = (Double(value) - Double(centre)) / Double(max(1, span))
        return CGFloat(min(1, max(-1, f)))
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.8).frame(minWidth: 30, idealWidth: 82, maxWidth: 82, alignment: .leading)
            GeometryReader { geo in
                let half = geo.size.width / 2
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.input)
                    Rectangle()
                        .fill(GCSAccent.sky)
                        .frame(width: half * abs(fraction))
                        .offset(x: fraction < 0 ? half * (1 + fraction) : half)
                    Rectangle().fill(theme.muted).frame(width: 1).offset(x: half)
                }
            }
            .frame(height: 8)
            Text(verbatim: "\(value)").font(.system(size: 11).monospacedDigit()).frame(width: 42, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(value)")
    }
}
