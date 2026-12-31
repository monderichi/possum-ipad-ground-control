// The survey grid and circle generators of the Plan screen. Clean-room implementation from docs/cleanroom/Screen-PlanView.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

private func planField(_ label: String, value: Binding<Double>, valid: Binding<Bool>) -> some View {
    // One element for label and field would put a tap in its middle beside the field.
    HStack {
        Text(label).accessibilityHidden(true)
        DecimalField(label, value: value, maxFractionDigits: 2, isValid: valid)
            .keyboardType(.numbersAndPunctuation)
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: .infinity)
            .accessibilityLabel(label)
    }
}

private func altitudeInRange(_ value: Double) -> Bool {
    let z = Float(value)
    return z.isFinite && MissionStore.altitudeRange.contains(z)
}

private struct SurveyShape: Equatable {
    let corners: [GeoPoint]
    let spacing: Double
    let angle: Double
    let overshoot: Double
}

private struct SurveyPreview: Equatable {
    var hectares = 0.0
    var points = 0
    var tooLarge = false
}

struct PlanSurveyPanel: View {
    @EnvironmentObject var mission: MissionStore
    @Environment(\.gcsTheme) private var theme

    @AppStorage("survey.spacing") private var spacing = 20.0
    @AppStorage("survey.angle") private var angle = 0.0
    @AppStorage("survey.alt") private var altitude = 50.0
    @AppStorage("survey.overshoot") private var overshoot = 0.0
    @AppStorage("survey.trigger") private var trigger = 0.0
    @State private var spacingValid = true
    @State private var angleValid = true
    @State private var altitudeValid = true
    @State private var overshootValid = true
    @State private var triggerValid = true
    /// Kept, because a large area with narrow lines is expensive and this view redraws with telemetry.
    @State private var preview = SurveyPreview()
    @State private var note: String?

    private var shape: SurveyShape {
        SurveyShape(corners: mission.surveyPolygon, spacing: spacing, angle: angle, overshoot: overshoot)
    }

    private var fieldsValid: Bool {
        spacingValid && angleValid && altitudeValid && overshootValid && triggerValid
            && altitudeInRange(altitude) && overshoot >= 0 && trigger >= 0
    }

    var body: some View {
        Form {
            outlineSection
            settingsSection
            generateSection
        }
        .gcsFormStyle()
        .scrollContentBackground(.hidden)
        .onAppear { preview = PlanSurveyPanel.measure(shape) }
        .onChange(of: shape) { preview = PlanSurveyPanel.measure($0) }
    }

    private var outlineSection: some View {
        Section {
            Text("\(mission.surveyPolygon.count) corners \u{00B7} \(String(format: "%.2f", preview.hectares)) ha")
            Button("Remove last corner") {
                if !mission.surveyPolygon.isEmpty { mission.surveyPolygon.removeLast() }
            }
            .disabled(mission.surveyPolygon.isEmpty)
        }
    }

    private var settingsSection: some View {
        Section {
            planField("Line spacing (m)", value: $spacing, valid: $spacingValid)
            planField("Line angle (deg)", value: $angle, valid: $angleValid)
            Slider(value: Binding(get: { min(max(angle, 0), 180) }, set: { angle = $0 }), in: 0...180, step: 5)
                .accessibilityLabel("Line angle")
            planField("Altitude (m)", value: $altitude, valid: $altitudeValid)
            if !altitudeInRange(altitude) { PlanProblemText(PlanText.altitudeRange) }
            planField("Overshoot (m)", value: $overshoot, valid: $overshootValid)
            planField("Camera trigger (m, 0 = off)", value: $trigger, valid: $triggerValid)
            if overshoot < 0 || trigger < 0 { PlanProblemText("Overshoot and trigger distance must be 0 or more.") }
            Text("Altitude is \(PlanText.frameName(mission.defaultFrame).lowercased()) (chosen under Mission).")
                .font(.system(size: 11))
                .foregroundColor(theme.muted)
        }
    }

    private var generateSection: some View {
        Section {
            if preview.tooLarge {
                PlanProblemText("Too many lines: increase the line spacing or shrink the area.")
            } else {
                Text("\(preview.points) waypoints on \(preview.points / 2) lines")
            }
            Button("Generate into mission") { generate() }
                .disabled(mission.surveyPolygon.count < 3 || !fieldsValid || preview.tooLarge)
            if let note {
                Text(note).font(.system(size: 12, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func generate() {
        guard spacing > 0.5 else {
            note = "Nothing added: the line spacing must be more than 0.5 m."
            return
        }
        var options = SurveyGrid.Options()
        options.spacing = spacing
        options.angle = angle
        options.overshoot = overshoot
        options.altitude = Float(altitude)
        let added = mission.addSurvey(options: options, cameraTriggerDistance: Float(trigger))
        if added > 0 {
            note = "Added \(added) waypoints. Review them under Mission, then Write."
        } else if preview.points == 0 {
            note = "Nothing added: no line fits inside this outline."
        } else {
            note = "Nothing added. See the message on the map."
        }
    }

    private static func measure(_ shape: SurveyShape) -> SurveyPreview {
        var out = SurveyPreview()
        guard shape.corners.count >= 3, let origin = shape.corners.first else { return out }
        let local = shape.corners.map { Geo.toLocal($0, origin: origin) }
        var twice = 0.0
        for i in local.indices {
            let a = local[i], b = local[(i + 1) % local.count]
            twice += a.x * b.y - b.x * a.y
        }
        out.hectares = abs(twice) / 2 / 10_000
        guard shape.spacing > 0.5 else { return out }
        // Width across the lines, so that a huge outline cannot freeze the app while it is measured.
        let turn = shape.angle * .pi / 180
        let across = local.map { $0.x * cos(turn) - $0.y * sin(turn) }
        let width = (across.max() ?? 0) - (across.min() ?? 0)
        if width / shape.spacing > Double(WaypointFile.maxItems / 2) {
            out.tooLarge = true
            return out
        }
        var options = SurveyGrid.Options()
        options.spacing = shape.spacing
        options.angle = shape.angle
        options.overshoot = shape.overshoot
        out.points = SurveyGrid.generate(polygon: shape.corners, options: options).count
        return out
    }
}

struct PlanCirclePanel: View {
    @EnvironmentObject var mission: MissionStore
    @Environment(\.gcsTheme) private var theme
    @Binding var circle: PlanCircle

    @AppStorage("circle.alt") private var altitude = 50.0
    @AppStorage("circle.clockwise") private var clockwise = true
    @AppStorage("circle.turns") private var turns = 1
    @AppStorage("circle.points") private var points = 12
    @AppStorage("circle.loiter") private var loiter = false
    @State private var altitudeValid = true
    @State private var note: String?

    /// Keeps a mistyped radius from placing points around the globe.
    private static let largestRadius = 100_000.0

    private var turnCount: Int { min(max(turns, 1), 5) }
    private var pointCount: Int { min(max(points, 4), 36) }
    private var radiusUsable: Bool {
        circle.radiusValid && circle.radius > 0 && circle.radius <= PlanCirclePanel.largestRadius
    }

    var body: some View {
        Form {
            settingsSection
            generateSection
        }
        .gcsFormStyle()
        .scrollContentBackground(.hidden)
    }

    private var settingsSection: some View {
        Section {
            Text(circle.center.map { String(format: "Centre %.6f, %.6f", $0.latitude, $0.longitude) }
                 ?? "Tap the map to set the centre.")
                .font(.system(size: 12).monospacedDigit())
            planField("Radius (m)", value: $circle.radius, valid: $circle.radiusValid)
            if circle.radiusValid && !radiusUsable {
                PlanProblemText("The radius must be above 0 and at most 100 km.")
            }
            planField("Altitude (m)", value: $altitude, valid: $altitudeValid)
            if !altitudeInRange(altitude) { PlanProblemText(PlanText.altitudeRange) }
            Picker("Direction", selection: $clockwise) {
                Text("Clockwise").tag(true)
                Text("Anticlockwise").tag(false)
            }
            .pickerStyle(.segmented)
            Stepper("Turns: \(turnCount)", value: $turns, in: 1...5)
            Toggle("One loiter item instead of waypoints", isOn: $loiter)
            if !loiter {
                Stepper("Points per turn: \(pointCount)", value: $points, in: 4...36)
            }
            Text("Altitude is \(PlanText.frameName(mission.defaultFrame).lowercased()) (chosen under Mission).")
                .font(.system(size: 11))
                .foregroundColor(theme.muted)
        }
    }

    private var generateSection: some View {
        Section {
            Text("Adds \(loiter ? 1 : pointCount * turnCount) items")
            Button("Generate into mission") { generate() }
                .disabled(circle.center == nil || !radiusUsable || !altitudeValid || !altitudeInRange(altitude))
            if let note {
                Text(note).font(.system(size: 12, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func generate() {
        guard let center = circle.center else { return }
        let added = mission.addCircle(center: center, radius: circle.radius, points: pointCount, altitude: Float(altitude),
                                      clockwise: clockwise, turns: turnCount, asLoiterTurns: loiter)
        note = added > 0 ? "Added \(added) items. Review them under Mission, then Write."
            : "Nothing added. See the message on the map."
    }
}
