// Design source: gui.md §3.6 (Top 5-step guided flight coach). It only explains
// and highlights: it never sends a command. Steps tick from live state (mode, armed, relative altitude).
// Look: prototype/ipad-gcs-ui.html `#novice-coach-bar` (.panel.coach-bar, green border, COACH badge, `.coach-step`
// cells done / cur) and `#coach-pill` ("Novice Coach (Show)").

import MAVLinkKit
import SwiftUI

struct NoviceCoachBar: View {
    @EnvironmentObject var vehicle: VehicleModel
    @ObservedObject private var pilot = PilotSettings.shared
    @Environment(\.gcsTheme) private var theme
    var onOpenNovice: () -> Void = {}
    @State private var hidden = false

    var body: some View {
        if pilot.novice && MAVType(rawValue: vehicle.vehicleType)?.firmware == .copter {
            if hidden {
                Button { hidden = false } label: {
                    Text("Novice Coach (Show)")
                        .font(.system(size: 12, weight: .heavy)).foregroundColor(theme.greenText)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .gcsPanel(radius: 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show coach")
                .accessibilityIdentifier("coach.pill")
            } else {
                CoachSteps(onOpenNovice: onOpenNovice, hide: { hidden = true })
            }
        }
    }
}

private struct CoachSteps: View {
    @Environment(\.gcsTheme) private var theme
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var fast: FastTelemetry
    let onOpenNovice: () -> Void
    let hide: () -> Void
    @State private var checklistTicked = false

    private let titles = ["Checklist", "Loiter", "Takeoff 5 m", "Fly Here", "RTL"]
    private let hints = [
        "Run the Checklist tab and check the area is clear.",
        "Switch to LOITER (the vehicle holds position).",
        "Arm, then take off to 5 m.",
        "Long-press the map and choose Fly here.",
        "Press RTL to bring it home.",
    ]

    private var done: [Bool] {
        let airborne = vehicle.armed && fast.relativeAltitude > 3
        let rtl = vehicle.customMode == 6
        let guided = vehicle.customMode == 4
        var d = [Bool](repeating: false, count: 5)
        d[0] = checklistTicked || vehicle.armed
        d[1] = vehicle.customMode == 5 || vehicle.armed
        d[2] = airborne || rtl
        d[3] = (guided && airborne) || rtl
        d[4] = rtl
        return d
    }

    var body: some View {
        let d = done
        let allDone = d.allSatisfy { $0 }
        let current = d.firstIndex(of: false) ?? 4
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("COACH").font(.system(size: 11, weight: .heavy)).foregroundColor(.white)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Capsule().fill(GCSAccent.green))
                if allDone {
                    Text("Lesson Complete!")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(theme.greenText)
                        .lineLimit(1)
                } else {
                    Text("Step \(current + 1)/5: \(titles[current])")
                        .font(.system(size: 12, weight: .bold))
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    onOpenNovice()
                } label: {
                    Text("Open Lesson")
                        .foregroundColor(theme.greenText)
                }
                .buttonStyle(GCSButtonStyle())
                .accessibilityIdentifier("coach.openLesson")
                if !allDone && current == 0 {
                    Button("Done") { checklistTicked = true }
                        .buttonStyle(GCSButtonStyle())
                }
                Button("Reset") { checklistTicked = false }
                    .buttonStyle(GCSButtonStyle())
                Button("Hide", action: hide)
                    .buttonStyle(GCSButtonStyle())
            }
            Text(allDone ? "All 5 guided steps completed. Tap Open Lesson to review or Reset to practice again." : hints[current])
                .font(.system(size: 11))
                .foregroundColor(theme.muted)
            HStack(spacing: 6) {
                ForEach(0..<5, id: \.self) { i in
                    step(i, done: d[i], current: !allDone && i == current)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: 640, alignment: .leading)
        .gcsPanel()
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(GCSAccent.green.opacity(0.55), lineWidth: 1))
        .accessibilityElement(children: .contain) // otherwise the name replaces those of the buttons inside
        .accessibilityIdentifier("coach.bar")
    }

    /// `.coach-step`, `.coach-step.done` (green), `.coach-step.cur` (sky).
    private func step(_ i: Int, done: Bool, current: Bool) -> some View {
        let fg: Color = done ? theme.greenText : (current ? theme.skyText : theme.muted)
        let bg: Color = done ? GCSAccent.green.opacity(theme.isDark ? 0.18 : 0.14) : (current ? GCSAccent.sky.opacity(theme.isDark ? 0.22 : 0.14) : theme.card)
        let line: Color = done ? (theme.isDark ? GCSAccent.green : theme.greenText.opacity(0.55)) : (current ? theme.skyText : theme.border)
        return HStack(spacing: 3) {
            if done { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)) }
            Text(titles[i]).lineLimit(1).minimumScaleFactor(0.7)
        }
        .font(.system(size: 11, weight: .bold))
        .foregroundColor(fg)
        .padding(.horizontal, 6).padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(bg))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(line, lineWidth: 1))
    }
}
