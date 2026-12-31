// The camera and gimbal card of the Actions drawer. Clean-room implementation from docs/cleanroom/Screen-GimbalView.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

struct GimbalView: View {
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var commands: CommandCenter
    @Environment(\.gcsTheme) private var theme

    @State private var pitch = 0.0
    @State private var yaw = 0.0
    @State private var recording = false // what was last asked for; the camera does not report it

    private static let mountControl: UInt16 = 205
    private static let digicamControl: UInt16 = 203
    private static let videoStart: UInt16 = 2500
    private static let videoStop: UInt16 = 2501

    private var ready: Bool { commands.isAttached && vehicle.heartbeatAlive }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Camera and gimbal").gcsCaption()
            angle("Pitch", value: $pitch, range: -90...30)
            angle("Yaw", value: $yaw, range: -180...180)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], spacing: 6) {
                button("Centre", symbol: "scope") {
                    pitch = 0
                    yaw = 0
                    point(pitch: 0, yaw: 0)
                }
                button("Straight down", symbol: "arrow.down.to.line") {
                    pitch = -90
                    point(pitch: -90, yaw: yaw)
                }
                button("Photo", symbol: "camera") {
                    commands.command(Self.digicamControl, params: [0, 0, 0, 0, 1, 0, 0], label: "Photo")
                }
                button(recording ? "Stop video" : "Start video", symbol: recording ? "stop.circle" : "record.circle") {
                    toggleVideo()
                }
            }
            Text("Angles are sent when you let go of a slider. A long press on the map can point the camera at a place.")
                .font(.system(size: 11))
                .foregroundColor(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .gcsCard()
    }

    private func angle(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        let degrees = String(format: "%.0f", value.wrappedValue)
        return HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).frame(width: 40, alignment: .leading)
            // Sent once, on release: a stream of commands would block a narrow link.
            Slider(value: value, in: range, step: 1) { editing in
                if !editing { point(pitch: pitch, yaw: yaw) }
            }
            .accessibilityLabel("Gimbal \(title.lowercased())")
            .accessibilityValue("\(degrees) degrees")
            Text(verbatim: "\(degrees)°").font(.system(size: 12).monospacedDigit()).frame(width: 40, alignment: .trailing)
        }
    }

    private func button(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
        }
        .buttonStyle(GCSButtonStyle())
        .disabled(!ready)
    }

    private func point(pitch: Double, yaw: Double) {
        guard ready else { return }
        // p7 = 2: MAV_MOUNT_MODE_MAVLINK_TARGETING, angles in degrees.
        commands.command(Self.mountControl, params: [Float(pitch), 0, Float(yaw), 0, 0, 0, 2],
                         label: "Gimbal pitch \(String(format: "%.0f", pitch))° yaw \(String(format: "%.0f", yaw))°")
    }

    private func toggleVideo() {
        guard ready else { return }
        let accepted = commands.blockedReason() == nil
        if recording {
            commands.command(Self.videoStop, params: [0, 0, 0, 0, 0, 0, 0], label: "Stop video")
        } else {
            commands.command(Self.videoStart, params: [0, 0, 0, 0, 0, 0, 0], label: "Start video")
        }
        if accepted { recording.toggle() }
    }
}
