// ArduSub setup: live depth, water temperature and leak warning, and the ROV parameters. Clean-room implementation from docs/cleanroom/Screen-SubSetupPage.md; see docs/CLEANROOM_LOG.md.

import SwiftUI

struct SubSetupPage: View {
    @EnvironmentObject private var params: ParameterStore

    private struct ParamGroup: Identifiable {
        let title: String
        let names: [String]
        var id: String { title }
    }

    private static let groups = [
        ParamGroup(title: "Frame", names: ["FRAME_CONFIG"]),
        ParamGroup(title: "Pilot gains", names: ["JS_GAIN_DEFAULT", "JS_GAIN_MAX", "JS_GAIN_MIN", "JS_GAIN_STEPS",
                                             "JS_THR_GAIN", "JS_LIGHTS_STEPS"]),
        ParamGroup(title: "Depth and speed", names: ["SURFACE_DEPTH", "PILOT_SPEED_UP", "PILOT_SPEED_DN", "WP_SPD_DN",
                                                 "WPNAV_SPEED_DN"]),
        ParamGroup(title: "Failsafes", names: ["FS_LEAK_ENABLE", "FS_PRESS_ENABLE", "FS_PRESS_MAX", "FS_TEMP_ENABLE",
                                           "FS_TEMP_MAX", "FS_PILOT_INPUT", "FS_PILOT_TIMEOUT", "FS_GCS_ENABLE",
                                           "FS_EKF_ACTION"]),
        ParamGroup(title: "Leak detectors", names: ["LEAK1_PIN", "LEAK1_LOGIC", "LEAK2_PIN", "LEAK2_LOGIC", "LEAK3_PIN",
                                                "LEAK3_LOGIC"]),
        ParamGroup(title: "Buttons, short press", names: (0...15).map { "BTN\($0)_FUNCTION" }),
        ParamGroup(title: "Buttons while shift is on", names: (0...15).map { "BTN\($0)_SFUNCTION" }),
    ]

    var body: some View {
        SetupForm {
            SubLiveSection()
            if params.params["FRAME_CONFIG"] == nil {
                Section {
                    Text("The parameters must be loaded first. Only the ones the vehicle has are shown.")
                        .foregroundColor(.secondary)
                }
            }
            ForEach(Self.groups) { group in
                if group.names.contains(where: { params.params[$0] != nil }) {
                    Section(group.title) {
                        ForEach(group.names, id: \.self) { ParamAutoRow(name: $0) }
                    }
                }
            }
            SetupDocsFooter()
        }
    }
}

/// Its own view, so that depth updates do not redraw the parameter rows and their menus (BUG-037, BUG-040).
private struct SubLiveSection: View {
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var fast: FastTelemetry
    @Environment(\.gcsTheme) private var theme

    var body: some View {
        Section("Live") {
            LabeledContent("Depth", value: String(format: "%.2f m", vehicle.depth))
            LabeledContent("Water temperature",
                           value: vehicle.waterTemperature.map { String(format: "%.1f °C", $0) } ?? "–")
            if vehicle.leakDetected {
                HStack {
                    Label("LEAK DETECTED", systemImage: "drop.triangle.fill")
                        .font(.headline)
                        .foregroundColor(theme.redText)
                    Spacer()
                    // Only clears the display, so it works while armed too.
                    Button("Clear warning") { vehicle.clearLeak() }
                        .buttonStyle(GCSButtonStyle(.danger))
                }
            } else {
                Text("No leak reported.").foregroundColor(.secondary)
            }
        }
    }
}
