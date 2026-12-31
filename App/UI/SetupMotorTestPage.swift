// Motor test page of Setup: spins motors, so every button is guarded. Clean-room implementation from docs/cleanroom/Screen-SetupView-Calibration.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

enum MotorTestOrder {
    /// Number of positions in ArduPilot's motor test order, by FRAME_CLASS.
    static func positions(frameClass: Float?) -> Int {
        switch finiteInt(frameClass) {
        case 2, 5: return 6
        case 3, 4: return 8
        case 8, 9: return 6
        case 12: return 12
        case 14: return 10
        default: return 4
        }
    }

    /// Frames on which some test positions move a servo.
    static func servoNote(frameClass: Float?) -> String? {
        switch finiteInt(frameClass) {
        case 7: return "Tricopter: A front right, B rear motor, C rear tilt servo (no motor), D front left."
        case 8, 9: return "Single and coax: A to D move the four flap servos, E and F spin the two motors."
        case 10: return "Bicopter: A right motor, B right tilt servo, C left motor, D left tilt servo."
        default: return nil
        }
    }
}

struct MotorTestPage: View {
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var params: ParameterStore
    @EnvironmentObject private var calibration: CalibrationStore
    @Environment(\.gcsTheme) private var theme

    /// Never stored: off whenever the page opens.
    @State private var confirmed = false
    @State private var copterThrottle = 5
    @State private var roverThrottle = 10
    @State private var duration = 2.0

    private var family: SetupFamily { SetupFamily(vehicleType: vehicle.vehicleType) }
    private var isRover: Bool { family == .rover }
    private var ready: Bool { confirmed && !vehicle.armed && vehicle.heartbeatAlive }
    private var throttle: Int { isRover ? min(max(roverThrottle, -100), 100) : min(max(copterThrottle, 1), 30) }

    var body: some View {
        SetupForm {
            if family == .sub {
                Section("Thrusters") {
                    Text("The motor test of this app does not work with ArduSub, so there are no buttons here. "
                         + "Test the thrusters with the Motor Detect mode or another tool made for ArduSub.")
                }
            } else {
                safetySection
                settingsSection
                buttonSection
                Section {
                    Text("The answer appears at the top of the page. Refusals (safety switch, RC not calibrated, not landed) "
                         + "arrive in Messages. ArduPilot turns off its throttle and ground station failsafes during a test, "
                         + "and reports itself as armed until the test ends.")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
        }
        .onAppear { confirmed = false }
        .onDisappear { confirmed = false }
        .onChange(of: vehicle.heartbeatAlive) { alive in if !alive { confirmed = false } }
    }

    private var safetySection: some View {
        Section("Safety") {
            Label(isRover ? "Motors and wheels will spin. Keep people away." : "Motors will spin. Keep people away.",
                  systemImage: "exclamationmark.triangle.fill")
                .foregroundColor(theme.redText)
            Toggle(isOn: $confirmed) {
                Text(isRover ? "The vehicle is lifted: all wheels are OFF THE GROUND" : "I have REMOVED THE PROPELLERS")
                    .bold()
                    .foregroundColor(theme.redText)
            }
            .tint(GCSAccent.red)
            if !vehicle.heartbeatAlive {
                Text("No heartbeat from the vehicle: the test is disabled.").foregroundColor(theme.amberText)
            }
        }
    }

    private var settingsSection: some View {
        Section("Settings") {
            if isRover {
                Stepper(value: $roverThrottle, in: -100...100, step: 5) {
                    Text(verbatim: "Throttle: \(roverThrottle) % (negative = reverse, or steer left)")
                }
            } else {
                Stepper(value: $copterThrottle, in: 1...30, step: 1) {
                    Text(verbatim: "Throttle: \(copterThrottle) %")
                }
            }
            Stepper(value: $duration, in: 1...5, step: 0.5) {
                Text(verbatim: String(format: "Duration: %.1f s", duration))
            }
        }
    }

    @ViewBuilder
    private var buttonSection: some View {
        if isRover {
            roverButtons
        } else {
            copterButtons
        }
    }

    private var copterButtons: some View {
        let frameClass = params.params["FRAME_CLASS"]?.value
        let count = MotorTestOrder.positions(frameClass: frameClass)
        return Section("Test one position") {
            Text("Letters are ArduPilot's motor test order (clockwise, starting at the front or front right). They are not the motor numbers.")
                .font(.footnote)
            if let servo = MotorTestOrder.servoNote(frameClass: frameClass) {
                Text(verbatim: servo).font(.footnote).foregroundColor(theme.amberText)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 10)], spacing: 10) {
                ForEach(1...count, id: \.self) { position in
                    testButton(CalibrationStore.motorLetter(position), motor: position)
                }
            }
            testButton("All \(count) in sequence", motor: 1, count: count)
        }
    }

    @ViewBuilder
    private var roverButtons: some View {
        let skid = (1...16).contains { n in
            let function = finiteInt(params.params["SERVO\(n)_FUNCTION"]?.value)
            return function == 73 || function == 74
        }
        Section("Test one output") {
            if skid {
                HStack(spacing: 10) {
                    testButton("Left", motor: 3)
                    testButton("Right", motor: 4)
                }
            } else if case .complete = params.downloadState {
                HStack(spacing: 10) {
                    testButton("Throttle", motor: 1)
                    testButton("Steering", motor: 2)
                }
            } else {
                // Guessing would send numbers that move nothing on a skid-steer vehicle.
                Text("Waiting for all parameters, to know whether this vehicle steers with two motors.")
                    .foregroundColor(.secondary)
            }
        }
    }

    private func testButton(_ title: String, motor: Int, count: Int = 0) -> some View {
        Button {
            guard ready else { return }
            calibration.motorTest(motor: motor, throttle: Float(throttle), duration: Float(duration), count: count)
        } label: {
            Text(verbatim: title).frame(maxWidth: .infinity, minHeight: 30)
        }
        .buttonStyle(GCSButtonStyle(.amber))
        .disabled(!ready)
        .writeLocked()
    }
}
