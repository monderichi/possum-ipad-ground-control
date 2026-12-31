// Rover and boat setup: frame, drive outputs, motor limits and checks before the first drive. Clean-room implementation from docs/cleanroom/Screen-RoverSetupPage.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

struct RoverSetupPage: View {
    @EnvironmentObject private var params: ParameterStore
    @Environment(\.gcsWindow) private var window
    @Environment(\.gcsTheme) private var theme

    private struct Drive: Identifiable {
        let output: Int
        let meaning: String
        let reversed: Float?
        var id: Int { output }
    }

    private static let meanings = [26: "Ground steering", 70: "Throttle", 73: "Throttle left (skid steering)",
                                   74: "Throttle right (skid steering)"]

    private var drives: [Drive] {
        (1...16).compactMap { n in
            // BUG-005: the value may be NaN or huge.
            guard let function = finiteInt(params.params["SERVO\(n)_FUNCTION"]?.value),
                  let meaning = Self.meanings[function] else { return nil }
            return Drive(output: n, meaning: meaning, reversed: params.params["SERVO\(n)_REVERSED"]?.value)
        }
    }

    var body: some View {
        SetupForm {
            Section("Frame") {
                if params.params.isEmpty { Text("Waiting for parameters…").foregroundColor(.secondary) }
                ParamOptionRow(name: "FRAME_CLASS")
                ParamOptionRow(name: "FRAME_TYPE", showsHint: false)
                Text("A frame change needs a reboot (Params screen).").font(.footnote).foregroundColor(.secondary)
            }
            Section("Drive outputs") {
                let found = drives
                if found.isEmpty && !params.params.isEmpty {
                    Label("No output drives the wheels or steers. Assign one on the Servo output page.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundColor(theme.amberText)
                }
                ForEach(found) { driveRow($0) }
                Text("A skid-steer vehicle uses functions 73 and 74 and no steering output.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            Section("Motors") {
                ForEach(["MOT_PWM_TYPE", "MOT_THR_MIN", "MOT_THR_MAX"], id: \.self) { ParamAutoRow(name: $0) }
            }
            Section("Checks before the first drive") {
                Text("1. Lift the wheels off the ground. Press the safety switch, if there is one. Then arm, in MANUAL.")
                Text("2. Steering stick right: the wheels or rudder turn right. If not, reverse the steering output (SERVOn_REVERSED).")
                Text("3. Throttle forward: the wheels turn forward. If not, reverse the throttle output or swap two motor wires.")
                Text("4. Skid steering: stick right moves the left wheel forward and the right wheel backward. Correct each side (73, 74) by itself.")
                Text("5. Spin each output alone on the Motor test page. Calibrate the radio and set the failsafe before driving.")
                Text("Disarm before you change a direction: settings are locked while armed.").bold()
            }
            SetupDocsFooter()
        }
    }

    @ViewBuilder
    private func driveRow(_ drive: Drive) -> some View {
        let label = VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "Output \(drive.output): \(drive.meaning)")
            Text(verbatim: "Reversed: " + (drive.reversed.map { $0 != 0 ? "yes" : "no" } ?? "–"))
                .font(.caption).foregroundColor(.secondary)
        }
        if window.isCompact {
            VStack(alignment: .leading, spacing: 4) {
                label
                ServoOutputBar(output: drive.output)
            }
        } else {
            HStack {
                label.frame(width: 260, alignment: .leading)
                ServoOutputBar(output: drive.output)
            }
        }
    }
}
