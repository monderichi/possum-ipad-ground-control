// Motor direction: spin one motor at a time and reverse single ESCs. Clean-room implementation from docs/cleanroom/Screen-SetupMotorDirPage.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

struct MotorDirectionPage: View {
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var params: ParameterStore
    @EnvironmentObject private var calibration: CalibrationStore
    @Environment(\.gcsTheme) private var theme

    /// Never stored: off whenever the page opens.
    @State private var confirmed = false
    /// Collected changes: reversed or not, by output number.
    @State private var staged: [Int: Bool] = [:]
    @State private var pendingWrite: PendingWrite?
    @State private var note: String?

    private static let maskName = "SERVO_BLH_RVMASK"

    private struct Motor: Identifiable {
        let position: Int
        let number: Int
        let place: String
        let direction: String
        var id: Int { position }
    }

    /// The only built-in layout (FRAME_CLASS 1, FRAME_TYPE 1), seen from above.
    private static let quadX = [
        Motor(position: 1, number: 1, place: "front right", direction: "counter-clockwise (CCW)"),
        Motor(position: 2, number: 4, place: "rear right", direction: "clockwise (CW)"),
        Motor(position: 3, number: 2, place: "rear left", direction: "counter-clockwise (CCW)"),
        Motor(position: 4, number: 3, place: "front left", direction: "clockwise (CW)"),
    ]

    private struct PendingWrite {
        let old: UInt32
        let new: UInt32
    }

    private var frameClass: Int? { finiteInt(params.params["FRAME_CLASS"]?.value) }
    private var frameType: Int? { finiteInt(params.params["FRAME_TYPE"]?.value) }
    private var isQuadX: Bool { frameClass == 1 && frameType == 1 }
    private var unlocked: Bool { confirmed && !vehicle.armed && vehicle.heartbeatAlive }
    private var mask: UInt32? { finiteUInt32(params.params[Self.maskName]?.value) }

    private func newMask(from old: UInt32) -> UInt32 {
        staged.reduce(old) { result, change in
            let bit: UInt32 = 1 << (change.key - 1)
            return change.value ? result | bit : result & ~bit
        }
    }

    var body: some View {
        SetupForm {
            confirmationSection
            directionSection
            spinSection
            reverseSection
        }
        .onAppear { confirmed = false }
        .onDisappear { confirmed = false }
        .onChange(of: vehicle.heartbeatAlive) { alive in if !alive { confirmed = false } }
        .onChange(of: params.params.isEmpty) { empty in if empty { staged = [:] } }
        .alert("Write the motor directions?", isPresented: Binding(
            get: { pendingWrite != nil }, set: { if !$0 { pendingWrite = nil } }
        ), presenting: pendingWrite) { change in
            Button("Write", role: .destructive) { write(change) }
            Button("Cancel", role: .cancel) {}
        } message: { change in
            Text(verbatim: "\(Self.maskName) changes from \(String(change.old)) to \(String(change.new)). "
                 + "A backup of the parameters is saved first.")
        }
    }

    private var confirmationSection: some View {
        Section {
            Text("Motor direction").font(.headline).accessibilityIdentifier("setup.motordir")
            Toggle(isOn: $confirmed) {
                Text("All PROPELLERS are removed").bold().foregroundColor(theme.redText)
            }
            .tint(GCSAccent.red)
            if vehicle.armed {
                Text("Disarm the vehicle first.").foregroundColor(theme.redText)
            }
            if !vehicle.heartbeatAlive {
                Text("No heartbeat from the vehicle: motors cannot be tested.").foregroundColor(theme.amberText)
            }
        }
    }

    private var directionSection: some View {
        Section("Expected directions (seen from above)") {
            if isQuadX {
                ForEach(Self.quadX) { motor in
                    Text(verbatim: "\(CalibrationStore.motorLetter(motor.position)) (test position \(motor.position)): motor M\(motor.number), "
                         + "\(motor.place), \(motor.direction)")
                }
            } else {
                if let frameClass, let frameType {
                    Text(verbatim: "There is no built-in diagram for FRAME_CLASS \(frameClass), FRAME_TYPE \(frameType).")
                } else {
                    Text("The frame is not known (FRAME_CLASS and FRAME_TYPE have not arrived or are not valid).")
                }
                Text("Compare with ArduPilot's frame diagram for your frame.").foregroundColor(.secondary)
            }
        }
    }

    private var spinPositions: [Int] {
        if isQuadX { return [1, 2, 3, 4] }
        let known = frameClass != nil && frameType != nil
        return Array(1...MotorTestOrder.positions(frameClass: known ? params.params["FRAME_CLASS"]?.value : nil))
    }

    private var spinSection: some View {
        Section("Spin one motor") {
            if frameType != nil, let servo = MotorTestOrder.servoNote(frameClass: params.params["FRAME_CLASS"]?.value) {
                Text(verbatim: servo).font(.footnote).foregroundColor(theme.amberText)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(spinPositions, id: \.self) { position in
                    Button {
                        if unlocked { calibration.motorTest(motor: position, throttle: 5, duration: 2) }
                    } label: {
                        Text(verbatim: "Spin \(CalibrationStore.motorLetter(position)) (5 %, 2 s)")
                            .frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .buttonStyle(GCSButtonStyle(.amber))
                    .disabled(!unlocked)
                    .writeLocked()
                }
            }
        }
    }

    private var reverseSection: some View {
        Section("Reverse a motor") {
            if params.params[Self.maskName] == nil {
                Text("This vehicle has no \(Self.maskName). Swap two of the three motor wires, or change the direction in the "
                     + "ESC's configurator (BLHeli, AM32).")
            } else if !isQuadX {
                Text("For this frame, set \(Self.maskName) on the Params screen.")
            } else if let mask {
                ForEach(Self.quadX) { reverseRow($0, mask: mask) }
                HStack(spacing: 10) {
                    Button("Write") {
                        note = nil
                        pendingWrite = PendingWrite(old: mask, new: newMask(from: mask))
                    }
                    .buttonStyle(GCSButtonStyle(.primary))
                    .disabled(!unlocked || staged.isEmpty || newMask(from: mask) == mask)
                    .writeLocked()
                    Button("Discard") { staged = [:]; note = nil }
                        .buttonStyle(GCSButtonStyle())
                        .disabled(staged.isEmpty)
                }
                Text("This reverses single motors in DShot / BLHeli ESCs. A reboot is needed afterwards.")
                    .font(.footnote).foregroundColor(.secondary)
            } else {
                Text(verbatim: "\(Self.maskName) has no valid value, so no motor can be reversed here.")
            }
            if let note { Text(verbatim: note).font(.footnote) }
        }
    }

    /// The single output that carries the motor's function. No guess: motor and output numbers often differ.
    private func output(of motor: Int) -> Int? {
        let function = motor <= 8 ? 32 + motor : 73 + motor
        let outputs = (1...32).filter { finiteInt(params.params["SERVO\($0)_FUNCTION"]?.value) == function }
        return outputs.count == 1 ? outputs.first : nil
    }

    @ViewBuilder
    private func reverseRow(_ motor: Motor, mask: UInt32) -> some View {
        if let output = output(of: motor.number) {
            let current = mask & (1 << (output - 1)) != 0
            Toggle(isOn: Binding(
                get: { staged[output] ?? current },
                set: { staged[output] = $0 == current ? nil : $0 }
            )) {
                Text(verbatim: "Reverse M\(motor.number), \(motor.place) (output \(output))")
            }
            .disabled(!unlocked)
            .writeLocked()
        } else {
            Text(verbatim: "M\(motor.number), \(motor.place): its output is not known, so it cannot be reversed here.")
                .foregroundColor(.secondary)
        }
    }

    private func write(_ change: PendingWrite) {
        // P-11: the vehicle can be armed from the transmitter while the dialog is open.
        guard !vehicle.armed else { note = "Nothing was written: the vehicle is armed. Disarm first."; return }
        guard mask == change.old else { note = "Nothing was written: the mask on the vehicle changed. Check and write again."; return }
        guard UInt32(exactly: Float(change.new)) == change.new else {
            note = "Nothing was written: the mask \(String(change.new)) cannot be sent exactly as a parameter value."
            return
        }
        guard params.setMany([Self.maskName: Float(change.new)], reason: "motor-direction") else {
            note = "Nothing was written (vehicle armed, or demo / replay)."
            return
        }
        staged = [:]
        note = "Writing \(Self.maskName) = \(String(change.new)). Reboot the flight controller, then test the motors again."
    }
}
