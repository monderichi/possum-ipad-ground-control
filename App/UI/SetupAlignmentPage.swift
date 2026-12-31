// Design source: gui.md §5.2 `alignment` ("3D Model & Alignment", INAV / Betaflight style) and
// ArduPilot AHRS_ORIENTATION / COMPASS_ORIENT (AP_Math/rotations.cpp).
// Edits are staged on the iPad and written together with one confirmed "Write alignment".

import MAVLinkKit
import SwiftUI

struct AlignmentPage: View {
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var fast: FastTelemetry
    @EnvironmentObject var params: ParameterStore
    @Environment(\.gcsTheme) private var theme

    @State private var benchPreview = false
    @State private var benchRoll = 0.0
    @State private var benchPitch = 0.0
    @State private var benchYaw = 0.0

    @State private var staging = ParamStaging()
    @State private var confirmWrite = false
    @State private var note: String?

    private struct RotationOption: Identifiable {
        let code: Int
        let label: String
        var id: Int { code }
    }

    private static let rotations: [RotationOption] = [
        RotationOption(code: 0, label: "None (0°)"),
        RotationOption(code: 2, label: "Yaw 90°"),
        RotationOption(code: 4, label: "Yaw 180°"),
        RotationOption(code: 6, label: "Yaw 270°"),
        RotationOption(code: 8, label: "Roll 180°"),
        RotationOption(code: 10, label: "Roll 180° Yaw 90°"),
        RotationOption(code: 12, label: "Roll 180° Yaw 180°"),
        RotationOption(code: 14, label: "Roll 180° Yaw 270°"),
        RotationOption(code: 24, label: "Pitch 90°"),
        RotationOption(code: 25, label: "Pitch 270°"),
    ]

    private var hasAnyParam: Bool { params.params["AHRS_ORIENTATION"] != nil || params.params["COMPASS_ORIENT"] != nil }

    private func vehicleValue(_ name: String) -> Float? { params.params[name]?.value }

    /// Staged edit, else the vehicle's value; nil while the parameter has not been received.
    private func shown(_ name: String) -> Int? { finiteInt(staging.value(name, vehicle: vehicleValue(name))) }

    private var activeRoll: Double {
        let raw = benchPreview ? benchRoll : fast.roll
        return raw.isFinite ? min(max(raw, -180), 180) : 0
    }

    private var activePitch: Double {
        let raw = benchPreview ? benchPitch : fast.pitch
        return raw.isFinite ? min(max(raw, -90), 90) : 0
    }

    private var activeYaw: Double {
        let raw = benchPreview ? benchYaw : fast.yaw
        guard raw.isFinite else { return 0 }
        let mod = raw.truncatingRemainder(dividingBy: 360)
        return mod < 0 ? mod + 360 : mod
    }

    private func loadFromVehicle() {
        staging = ParamStaging()
        note = nil
    }

    private func rotationOptions(including current: Int) -> [RotationOption] {
        if Self.rotations.contains(where: { $0.code == current }) {
            return Self.rotations
        }
        return Self.rotations + [RotationOption(code: current, label: "Custom (\(current))")]
    }

    /// Orientation parameters the user changed (and the vehicle has reported).
    private var staged: [String: Float] { staging.changes(vehicleValue) }

    @ViewBuilder
    private func rotationRow(_ name: String) -> some View {
        if let current = shown(name) {
            Steady(key: [name, current]) {
                Picker(name, selection: Binding(
                    get: { current },
                    set: { staging.edit(name, Float($0), vehicle: vehicleValue(name)) }
                )) {
                    ForEach(rotationOptions(including: current)) { opt in
                        Text("\(opt.code): \(opt.label)").tag(opt.code)
                    }
                }
            }
            .equatable()
        } else {
            LabeledContent(name, value: "Not loaded")
                .foregroundColor(theme.muted)
        }
    }

    var body: some View {
        Form {
            Section {
                Text("3D model & alignment")
                    .font(.headline)
                    .accessibilityIdentifier("setup.alignment")
                if params.params.isEmpty {
                    Text("Waiting for parameters…")
                        .foregroundColor(theme.muted)
                } else if !hasAnyParam {
                    Text("AHRS_ORIENTATION and COMPASS_ORIENT are not present on this vehicle.")
                        .foregroundColor(theme.amberText)
                }
            }

            Section("3D Quadcopter Digital Twin") {
                Toggle("Bench preview (manual angles)", isOn: $benchPreview)
                    .tint(GCSAccent.sky)

                DigitalTwinCanvas(
                    rollDeg: activeRoll,
                    pitchDeg: activePitch,
                    yawDeg: activeYaw,
                    boardRotation: shown("AHRS_ORIENTATION") ?? 0,
                    isDark: theme.isDark
                )
                .frame(height: 260)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(theme.border, lineWidth: 1)
                )
                .padding(.vertical, 4)

                HStack(spacing: 12) {
                    angleBadge("Roll", activeRoll)
                    angleBadge("Pitch", activePitch)
                    angleBadge("Yaw", activeYaw)
                }

                if benchPreview {
                    sliderRow("Roll", $benchRoll, -180...180, 1)
                    sliderRow("Pitch", $benchPitch, -90...90, 1)
                    sliderRow("Yaw", $benchYaw, 0...360, 1)
                    Button("Reset level") {
                        benchRoll = 0
                        benchPitch = 0
                        benchYaw = 0
                    }
                }
            }

            if hasAnyParam {
                Section("Board & Compass Orientation (staged)") {
                    rotationRow("AHRS_ORIENTATION")
                    rotationRow("COMPASS_ORIENT")
                    Text("Verify on the workbench: tilt the nose up and the 3D nose must rise; roll right and the right arms must dip down. The center board shows the staged AHRS_ORIENTATION.")
                        .font(.footnote)
                        .foregroundColor(theme.muted)
                }

                Section {
                    Button {
                        confirmWrite = true
                    } label: {
                        Label("Write alignment", systemImage: "square.and.arrow.down")
                    }
                    .disabled(staged.isEmpty || vehicle.armed)
                    .writeLocked()

                    Button("Reload from vehicle") { loadFromVehicle() }

                    if let note {
                        Text(note)
                            .font(.footnote)
                            .foregroundColor(theme.muted)
                    }
                } footer: {
                    Text("A reboot is required after changing AHRS_ORIENTATION or COMPASS_ORIENT. Re-verify attitude on the HUD and re-run accelerometer or compass calibration if orientation changed.")
                }
            }
        }
        .onReceive(params.$params) { latest in
            let next = staging.synced(isEmpty: latest.isEmpty) { latest[$0]?.value }
            if next != staging { staging = next }
        }
        .onChange(of: vehicle.systemID) { _ in loadFromVehicle() }
        .confirmationDialog("Write \(staged.count) alignment parameter\(staged.count == 1 ? "" : "s")?", isPresented: $confirmWrite, titleVisibility: .visible) {
            Button("Write") {
                guard !vehicle.armed else {
                    note = "Not written: the vehicle is armed. Disarm first."
                    return
                }
                let count = staged.count
                guard params.setMany(staged, reason: "alignment") else {
                    note = "Not written: the vehicle is armed. Disarm first."
                    return
                }
                note = "Queued \(count) alignment parameter\(count == 1 ? "" : "s"). Reboot the flight controller to apply."
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A backup snapshot will be saved first. Reboot the flight controller after writing so the new board/compass orientation takes effect.")
        }
    }

    private func angleBadge(_ label: String, _ deg: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.caption2.bold())
                .foregroundColor(theme.muted)
            Text(String(format: "%.1f°", deg))
                .font(.system(.callout, design: .monospaced).bold())
                .monospacedDigit()
                .foregroundColor(theme.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(theme.input.opacity(theme.isDark ? 0.85 : 1.0))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        )
    }

    private func sliderRow(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%.0f°", value.wrappedValue))
                    .font(.system(.body, design: .monospaced))
                    .monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
        }
    }
}

// MARK: - 3D Quadcopter Digital Twin Canvas

private struct DigitalTwinCanvas: View {
    let rollDeg: Double
    let pitchDeg: Double
    let yawDeg: Double
    let boardRotation: Int
    let isDark: Bool

    private struct Vec3 {
        var x: Double
        var y: Double
        var z: Double
    }

    private struct Projected {
        let point: CGPoint
        let depth: Double
    }

    private struct ArmDef {
        let label: String
        let tip: Vec3
        let color: Color
    }

    var body: some View {
        Canvas { context, size in
            let bgColor = isDark ? Color(hex: 0x09111F) : Color(hex: 0x0F172A)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(bgColor))

            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.52)
            let scale = min(size.width, size.height) / 255.0

            let rRad = rollDeg * .pi / 180.0
            let pRad = pitchDeg * .pi / 180.0
            let yRad = yawDeg * .pi / 180.0

            // Intrinsic ZYX Euler rotation in NED body coordinates (X=Forward, Y=Right, Z=Down):
            // Roll around X, Pitch around Y, Yaw around Z.
            func rotateAttitude(_ v: Vec3) -> Vec3 {
                // 1. Roll around X
                let cr = cos(rRad), sr = sin(rRad)
                let y1 = v.y * cr - v.z * sr
                let z1 = v.y * sr + v.z * cr
                let x1 = v.x
                // 2. Pitch around Y
                let cp = cos(pRad), sp = sin(pRad)
                let x2 = x1 * cp + z1 * sp
                let z2 = -x1 * sp + z1 * cp
                let y2 = y1
                // 3. Yaw around Z
                let cy = cos(yRad), sy = sin(yRad)
                let x3 = x2 * cy - y2 * sy
                let y3 = x2 * sy + y2 * cy
                return Vec3(x: x3, y: y3, z: z2)
            }

            // Camera projection: elevated 3/4 rear-left view so nose & all 4 arms separate cleanly.
            let camAz = -0.42
            let camEl = 0.44
            let caz = cos(camAz), saz = sin(camAz)
            let cel = cos(camEl), sel = sin(camEl)
            let focal = 420.0

            func projectWorld(_ w: Vec3) -> Projected {
                let wx = w.x * caz - w.y * saz
                let wy = w.x * saz + w.y * caz
                let cx = wy
                let cy0 = -w.z
                let cz0 = wx
                let cy = cy0 * cel + cz0 * sel
                let cz = -cy0 * sel + cz0 * cel
                let persp = focal / max(90.0, focal + cz)
                return Projected(
                    point: CGPoint(x: center.x + cx * persp * scale, y: center.y - cy * persp * scale),
                    depth: cz
                )
            }

            func projectBody(_ b: Vec3) -> Projected {
                projectWorld(rotateAttitude(b))
            }

            // 1. Subtle horizon ground grid at world z = +48
            let gridColor = GCSAccent.sky.opacity(0.16)
            for g in stride(from: -100.0, through: 100.0, by: 40.0) {
                let a = projectWorld(Vec3(x: g, y: -100, z: 48))
                let b = projectWorld(Vec3(x: g, y: 100, z: 48))
                var p1 = Path()
                p1.move(to: a.point)
                p1.addLine(to: b.point)
                context.stroke(p1, with: .color(gridColor), lineWidth: 1)

                let c = projectWorld(Vec3(x: -100, y: g, z: 48))
                let d = projectWorld(Vec3(x: 100, y: g, z: 48))
                var p2 = Path()
                p2.move(to: c.point)
                p2.addLine(to: d.point)
                context.stroke(p2, with: .color(gridColor), lineWidth: 1)
            }

            // 2. World XYZ reference axes (X red, Y green, Z sky) anchored in the bottom-left corner
            let triadOrigin = CGPoint(x: 42, y: size.height - 40)
            func drawTriadAxis(_ dir: Vec3, color: Color, name: String) {
                let wx = dir.x * caz - dir.y * saz
                let wy = dir.x * saz + dir.y * caz
                let cx = wy
                let cy0 = -dir.z
                let cz0 = wx
                let cy = cy0 * cel + cz0 * sel
                let tip = CGPoint(x: triadOrigin.x + cx * 26, y: triadOrigin.y - cy * 26)
                var line = Path()
                line.move(to: triadOrigin)
                line.addLine(to: tip)
                context.stroke(line, with: .color(color), lineWidth: 2)
                context.draw(
                    Text(name).font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundColor(color),
                    at: CGPoint(x: tip.x + (cx >= 0 ? 7 : -7), y: tip.y + (cy >= 0 ? -6 : 6))
                )
            }
            drawTriadAxis(Vec3(x: 1, y: 0, z: 0), color: GCSAccent.red, name: "X")
            drawTriadAxis(Vec3(x: 0, y: 1, z: 0), color: GCSAccent.green, name: "Y")
            drawTriadAxis(Vec3(x: 0, y: 0, z: 1), color: GCSAccent.skyLight, name: "Z")

            // 3. Quad X arms + motor rings (sorted back-to-front by projected depth)
            let armReach = 74.0
            let arms: [ArmDef] = [
                ArmDef(label: "M1", tip: Vec3(x: armReach, y: armReach, z: 0), color: GCSAccent.amber),
                ArmDef(label: "M2", tip: Vec3(x: -armReach, y: -armReach, z: 0), color: GCSAccent.skyLight),
                ArmDef(label: "M3", tip: Vec3(x: armReach, y: -armReach, z: 0), color: GCSAccent.amber),
                ArmDef(label: "M4", tip: Vec3(x: -armReach, y: armReach, z: 0), color: GCSAccent.skyLight),
            ]
            let bodyCenter = projectBody(Vec3(x: 0, y: 0, z: 0))
            let sortedArms = arms
                .map { arm in (arm: arm, tipProj: projectBody(arm.tip)) }
                .sorted { $0.tipProj.depth > $1.tipProj.depth }

            for item in sortedArms {
                let arm = item.arm
                let tipProj = item.tipProj

                var armPath = Path()
                armPath.move(to: bodyCenter.point)
                armPath.addLine(to: tipProj.point)
                context.stroke(armPath, with: .color(arm.color), style: StrokeStyle(lineWidth: 5, lineCap: .round))

                // 3D motor prop ring in body XY plane
                var ringPath = Path()
                let ringR = 23.0
                let steps = 20
                for i in 0...steps {
                    let a = (Double(i) / Double(steps)) * .pi * 2.0
                    let pt = projectBody(Vec3(
                        x: arm.tip.x + ringR * cos(a),
                        y: arm.tip.y + ringR * sin(a),
                        z: arm.tip.z
                    ))
                    if i == 0 { ringPath.move(to: pt.point) } else { ringPath.addLine(to: pt.point) }
                }
                context.stroke(ringPath, with: .color(arm.color.opacity(0.85)), lineWidth: 2)
                context.fill(ringPath, with: .color(arm.color.opacity(0.10)))

                context.draw(
                    Text(arm.label).font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundColor(.white),
                    at: CGPoint(x: tipProj.point.x, y: tipProj.point.y - 16)
                )
            }

            // 4. Airframe front nose chevron (FWD)
            let noseTip = projectBody(Vec3(x: 64, y: 0, z: 0))
            let noseLeft = projectBody(Vec3(x: 42, y: -12, z: 0))
            let noseRight = projectBody(Vec3(x: 42, y: 12, z: 0))
            var noseStem = Path()
            noseStem.move(to: bodyCenter.point)
            noseStem.addLine(to: noseTip.point)
            context.stroke(noseStem, with: .color(GCSAccent.greenLight), lineWidth: 3)

            var chevron = Path()
            chevron.move(to: noseLeft.point)
            chevron.addLine(to: noseTip.point)
            chevron.addLine(to: noseRight.point)
            chevron.closeSubpath()
            context.fill(chevron, with: .color(GCSAccent.greenLight))
            context.draw(
                Text("FWD").font(.system(size: 10, weight: .heavy, design: .monospaced)).foregroundColor(GCSAccent.greenLight),
                at: CGPoint(x: noseTip.point.x, y: noseTip.point.y - 12)
            )

            // 5. Center FC board oriented by AHRS_ORIENTATION
            let fcCorners = [
                Vec3(x: 20, y: -20, z: -2),
                Vec3(x: 20, y: 20, z: -2),
                Vec3(x: -20, y: 20, z: -2),
                Vec3(x: -20, y: -20, z: -2),
            ]
            var fcPoly = Path()
            for (idx, corner) in fcCorners.enumerated() {
                let p = projectBody(Self.applyBoardRotation(corner, code: boardRotation))
                if idx == 0 { fcPoly.move(to: p.point) } else { fcPoly.addLine(to: p.point) }
            }
            fcPoly.closeSubpath()

            // Normal vector of FC top face (+Z up in board frame is -Z in NED)
            let fcCenterTop = rotateAttitude(Self.applyBoardRotation(Vec3(x: 0, y: 0, z: -2), code: boardRotation))
            let fcNormalTip = rotateAttitude(Self.applyBoardRotation(Vec3(x: 0, y: 0, z: -12), code: boardRotation))
            let isInverted = (fcNormalTip.z - fcCenterTop.z) > 0
            let fcFill = isInverted ? Color(hex: 0x7C2D12, opacity: 0.92) : Color(hex: 0x1E293B, opacity: 0.95)
            let fcStroke = isInverted ? GCSAccent.amber : GCSAccent.skyLight

            context.fill(fcPoly, with: .color(fcFill))
            context.stroke(fcPoly, with: .color(fcStroke), lineWidth: 2)

            // FC arrow showing mounted board forward direction
            let fcTail = projectBody(Self.applyBoardRotation(Vec3(x: -10, y: 0, z: -2), code: boardRotation))
            let fcHead = projectBody(Self.applyBoardRotation(Vec3(x: 15, y: 0, z: -2), code: boardRotation))
            let fcWingL = projectBody(Self.applyBoardRotation(Vec3(x: 6, y: -6, z: -2), code: boardRotation))
            let fcWingR = projectBody(Self.applyBoardRotation(Vec3(x: 6, y: 6, z: -2), code: boardRotation))

            var fcArrow = Path()
            fcArrow.move(to: fcTail.point)
            fcArrow.addLine(to: fcHead.point)
            fcArrow.move(to: fcWingL.point)
            fcArrow.addLine(to: fcHead.point)
            fcArrow.addLine(to: fcWingR.point)
            context.stroke(fcArrow, with: .color(fcStroke), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))

            if isInverted {
                context.draw(
                    Text("FC INV").font(.system(size: 9, weight: .heavy, design: .monospaced)).foregroundColor(GCSAccent.amberLight),
                    at: CGPoint(x: bodyCenter.point.x, y: bodyCenter.point.y + 22)
                )
            }
        }
    }

    /// Applies ArduPilot ROTATION_* transforms (AP_Math/rotations.cpp) in NED coordinates (X=Fwd, Y=Right, Z=Down).
    private static func applyBoardRotation(_ v: Vec3, code: Int) -> Vec3 {
        func rotX180(_ p: Vec3) -> Vec3 { Vec3(x: p.x, y: -p.y, z: -p.z) }
        func rotZ90(_ p: Vec3) -> Vec3 { Vec3(x: -p.y, y: p.x, z: p.z) }
        func rotZ180(_ p: Vec3) -> Vec3 { Vec3(x: -p.x, y: -p.y, z: p.z) }
        func rotZ270(_ p: Vec3) -> Vec3 { Vec3(x: p.y, y: -p.x, z: p.z) }
        func rotY90(_ p: Vec3) -> Vec3 { Vec3(x: p.z, y: p.y, z: -p.x) }
        func rotY270(_ p: Vec3) -> Vec3 { Vec3(x: -p.z, y: p.y, z: p.x) }

        switch code {
        case 0: return v
        case 2: return rotZ90(v)
        case 4: return rotZ180(v)
        case 6: return rotZ270(v)
        case 8: return rotX180(v)
        case 10: return rotZ90(rotX180(v))
        case 12: return rotZ180(rotX180(v))
        case 14: return rotZ270(rotX180(v))
        case 24: return rotY90(v)
        case 25: return rotY270(v)
        default: return v
        }
    }
}
