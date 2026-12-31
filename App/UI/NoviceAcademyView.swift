// Novice Pilot Academy: drone anatomy, iPad guide, flight modes, quiz, AutoTune and AI check. The Build & PIDs tab is in
// AcademyBuildTab.swift. Education screen: it never changes the flight mode and never arms. Parameter writes need a confirmation.

import SwiftUI
import UIKit
import MAVLinkKit

struct NoviceAcademyView: View {
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var params: ParameterStore
    @EnvironmentObject var link: LinkManager
    @Environment(\.gcsTheme) private var theme
    @Environment(\.horizontalSizeClass) private var sizeClass

    enum AcademyTab: Int, CaseIterable, Identifiable {
        case anatomy, guide, modes, quiz, autotune, build
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .anatomy: return "1. Anatomy"
            case .guide: return "2. iPad guide"
            case .modes: return "3. Flight modes"
            case .quiz: return "4. Quiz"
            case .autotune: return "5. AutoTune & AI"
            case .build: return "6. Build & PIDs"
            }
        }
    }

    typealias Tab = AcademyTab

    var onOpenFly: () -> Void
    var initialTab: Tab?

    @State private var tab: AcademyTab

    init(onOpenFly: @escaping () -> Void = {}, initialTab: Tab? = nil) {
        self.onOpenFly = onOpenFly
        self.initialTab = initialTab
        _tab = State(initialValue: initialTab ?? .anatomy)
    }

    /// Prototype `.novice-header` + `.novice-tabs` (active tab = green) + `.novice-body`.
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(AcademyTab.allCases) { t in
                        Button {
                            tab = t
                        } label: {
                            Text(t.title)
                                .font(.system(size: 12, weight: .bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(tab == t ? GCSAccent.green : Color.clear))
                                .foregroundColor(tab == t ? Color.white : theme.muted)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.panelSolid))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(theme.border, lineWidth: 1))
            .accessibilityIdentifier("academy.tabs")
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch tab {
                    case .anatomy: AnatomyTab()
                    case .guide: GuideTab()
                    case .modes: ModesTab()
                    case .quiz: QuizTab()
                    case .autotune: AutoTuneTab()
                    case .build: AcademyBuildTab()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 20)
            }
        }
        .padding(.horizontal, 26).padding(.top, 20)
        .groupBoxStyle(AcademyGroupBoxStyle())
        .tint(GCSAccent.green) // borderedProminent buttons, steppers, sliders: the novice accent
        .foregroundColor(theme.text)
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
        .background(theme.bg)
        .onChange(of: initialTab) { next in
            if let next { tab = next }
        }
    }

    private var header: some View {
        Group {
            if sizeClass == .regular {
                HStack(alignment: .center, spacing: 12) {
                    headerTitle
                    Spacer(minLength: 12)
                    coachButton
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    headerTitle
                    coachButton
                }
            }
        }
    }

    private var headerTitle: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Text("Novice Pilot Academy").font(.system(size: 22, weight: .heavy))
                Text("Interactive Drone & GCS Guide")
                    .font(.system(size: 11, weight: .heavy)).foregroundColor(theme.greenText)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(GCSAccent.green.opacity(0.18)))
            }
            Text("Tap any part of the drone, test the artificial horizon, read the safe flight modes and pass the pre-flight quiz.")
                .font(.system(size: 12)).foregroundColor(theme.muted)
        }
    }

    private var coachButton: some View {
        Button("Start Guided Flight Coach") {
            onOpenFly()
        }
        .buttonStyle(GCSButtonStyle(.success))
        .accessibilityIdentifier("academy.openFly")
    }
}

/// Prototype `.card` for every GroupBox in the academy tabs (title = small bold heading).
struct AcademyGroupBoxStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        AcademyGroupBoxBody(configuration: configuration)
    }
}

private struct AcademyGroupBoxBody: View {
    @Environment(\.gcsTheme) private var theme
    let configuration: GroupBoxStyleConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            configuration.label
                .font(.system(size: 13, weight: .heavy))
                .foregroundColor(theme.greenText)
            configuration.content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .gcsCard()
    }
}

// MARK: - Tab 1: anatomy

private struct AnatomyHotspot: Identifiable {
    let id: Int
    let title: String
    let text: String
    let watch: String
    let mistake: String
    let x: Double
    let y: Double
}

private func anatomyHotspots() -> [AnatomyHotspot] {
    var h: [AnatomyHotspot] = []
    h.append(AnatomyHotspot(
        id: 1,
        title: "Flight controller and gyro (IMU)",
        text: "The brain. It reads the gyro and accelerometer hundreds of times a second and adjusts the motors to keep the drone level. ArduPilot runs here.",
        watch: "Check the top avionics bar for Mode (e.g. LOITER) and Pre-Arm OK, and confirm the Artificial Horizon (HUD) tilts smoothly with the frame.",
        mistake: "Never arm if the drone moved during bootup or if Pre-Arm shows an EKF/gyro warning — keep it still for a few seconds after plugging in the battery.",
        x: 0.50, y: 0.46))
    h.append(AnatomyHotspot(
        id: 2,
        title: "GPS and compass",
        text: "Tells the drone where it is and which way it points. Needed for Loiter, RTL and Auto. Mount it away from power wires, with a clear view of the sky.",
        watch: "Check the top-right telemetry strip for a GPS 3D Fix (10+ satellites, low HDOP) before taking off outdoors in LOITER or RTL.",
        mistake: "Mounting the GPS/compass right next to thick battery wires — magnetic interference can cause circling ('toilet bowling') in LOITER.",
        x: 0.50, y: 0.22))
    h.append(AnatomyHotspot(
        id: 3,
        title: "ExpressLRS receiver (telemetry)",
        text: "Receives your stick commands and sends telemetry back. In MAVLink mode the same link carries this iPad's data over the radio's Wi-Fi backpack.",
        watch: "Keep an eye on the top-left Link pill staying green. If telemetry pauses or warns of link loss, fly closer and check antenna orientation.",
        mistake: "Expecting live internet map tiles while joined to an ExpressLRS Wi-Fi hotspot — pre-download offline maps at home, and keep ELRS Wi-Fi for bench setup only.",
        x: 0.30, y: 0.52))
    h.append(AnatomyHotspot(
        id: 4,
        title: "LiPo battery",
        text: "The fuel. Never fly it flat: a low battery failsafe (BATT_LOW_VOLT, BATT_CRT_VOLT) should be set. A swollen or damaged pack must not be flown.",
        watch: "Watch battery voltage and percentage in the top-right telemetry strip, and land promptly at the first low-battery warning.",
        mistake: "Taking off with a half-charged pack or flying past low-voltage warnings until critical failsafe triggers.",
        x: 0.50, y: 0.72))
    h.append(AnatomyHotspot(
        id: 5,
        title: "4-in-1 ESC",
        text: "Electronic speed controller. It turns the flight controller's commands into power for the four motors. DShot gives the most reliable signal.",
        watch: "In Setup › Motor Test (with propellers removed), verify each motor spins in the correct ArduPilot order and direction.",
        mistake: "Running Motor Test on the bench with propellers installed — always remove every propeller before testing motors.",
        x: 0.70, y: 0.52))
    h.append(AnatomyHotspot(
        id: 6,
        title: "Propellers and frame",
        text: "Props make the thrust and the frame holds everything. Check that the props are the right way round (CW / CCW), tight, and not chipped before every flight.",
        watch: "Use the pre-flight checklist before arming: verify all 4 prop nuts are snug, blades have no cracks, and CW/CCW props match motor spin.",
        mistake: "Installing a CW propeller on a CCW motor — the drone will flip immediately as soon as you raise the throttle.",
        x: 0.18, y: 0.18))
    return h
}

private struct AnatomyTab: View {
    @Environment(\.gcsTheme) private var theme
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var selected = 1
    private let spots = anatomyHotspots()

    var body: some View {
        Group {
            if sizeClass == .regular {
                HStack(alignment: .top, spacing: 16) {
                    diagramCard
                        .frame(maxWidth: .infinity)
                    detailCard
                        .frame(maxWidth: .infinity)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    diagramCard
                    detailCard
                }
            }
        }
    }

    private var diagramCard: some View {
        GroupBox("Tap a numbered dot to learn what each part does") {
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { geo in
                    let w = geo.size.width
                    let h = geo.size.height
                    ZStack {
                        RoundedRectangle(cornerRadius: 14).fill(theme.input)
                        Path { p in
                            p.move(to: CGPoint(x: w * 0.18, y: h * 0.18))
                            p.addLine(to: CGPoint(x: w * 0.82, y: h * 0.82))
                            p.move(to: CGPoint(x: w * 0.82, y: h * 0.18))
                            p.addLine(to: CGPoint(x: w * 0.18, y: h * 0.82))
                        }
                        .stroke(Color.gray, lineWidth: 8)
                        ForEach(0..<4, id: \.self) { i in
                            Circle()
                                .stroke(GCSAccent.sky.opacity(0.6), lineWidth: 3)
                                .frame(width: 56, height: 56)
                                .position(x: w * (i % 2 == 0 ? 0.18 : 0.82), y: h * (i < 2 ? 0.18 : 0.82))
                        }
                        RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.6))
                            .frame(width: w * 0.22, height: h * 0.34)
                            .position(x: w * 0.5, y: h * 0.5)
                        ForEach(spots) { s in
                            Button {
                                selected = s.id
                            } label: {
                                Text("\(s.id)")
                                    .font(.headline)
                                    .frame(width: 32, height: 32)
                                    .background(selected == s.id ? GCSAccent.green : GCSAccent.sky)
                                    .foregroundColor(.white)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                                    .scaleEffect(selected == s.id ? 1.18 : 1)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .position(x: w * s.x, y: h * s.y)
                        }
                    }
                }
                .frame(height: 280)
                Text("Tip: The front of the drone points up toward GPS and compass (2).")
                    .font(.caption)
                    .foregroundColor(theme.muted)
            }
        }
    }

    @ViewBuilder
    private var detailCard: some View {
        if let s = spots.first(where: { $0.id == selected }) {
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(s.id). \(s.title)")
                        .font(.headline)
                        .foregroundColor(theme.skyText)
                    Text(s.text)
                        .font(.subheadline)
                    calloutBox(
                        title: "What to watch on this iPad",
                        body: s.watch,
                        tint: GCSAccent.green,
                        titleColor: theme.greenText
                    )
                    calloutBox(
                        title: "Beginner mistake to avoid",
                        body: s.mistake,
                        tint: GCSAccent.amber,
                        titleColor: theme.amberText
                    )
                    HStack {
                        Text("Part \(s.id) of \(spots.count)")
                            .font(.caption)
                            .foregroundColor(theme.muted)
                        Spacer()
                        Button("Next Part →") {
                            selectNextPart()
                        }
                        .buttonStyle(GCSButtonStyle(.primary))
                        .accessibilityIdentifier("academy.anatomy.nextPart")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func calloutBox(title: String, body: String, tint: Color, titleColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .heavy))
                .foregroundColor(titleColor)
            Text(body)
                .font(.subheadline)
                .foregroundColor(theme.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(tint.opacity(0.35), lineWidth: 1))
    }

    private func selectNextPart() {
        guard let idx = spots.firstIndex(where: { $0.id == selected }) else {
            if let first = spots.first { selected = first.id }
            return
        }
        selected = spots[(idx + 1) % spots.count].id
    }
}

// MARK: - Tab 2: iPad GCS guide

private struct InstructorCheckItem: Identifiable {
    let id: Int
    let title: String
    let detail: String
}

private func instructorChecklistItems() -> [InstructorCheckItem] {
    [
        InstructorCheckItem(
            id: 1,
            title: "Pre-arm & GPS 3D Fix",
            detail: "Confirm green Link pill, healthy battery voltage, Pre-Arm OK, open green airspace, and GPS 3D Fix (10+ sats)."
        ),
        InstructorCheckItem(
            id: 2,
            title: "LOITER air-brake check",
            detail: "Switch to LOITER, take off to 5 m, release both sticks, and verify the drone stops and holds position & altitude."
        ),
        InstructorCheckItem(
            id: 3,
            title: "D / H / H.S. / V.S. readout",
            detail: "Fly gentle squares inside 30 m while watching Distance (D), Height (H), Horizontal Speed (H.S.), and Vertical Speed (V.S.) on the HUD."
        ),
        InstructorCheckItem(
            id: 4,
            title: "RTL safety check",
            detail: "Verify the blue Home (H) pin and confirm the RTL altitude clears nearby trees and buildings before flying."
        )
    ]
}

private struct GuideTab: View {
    @Environment(\.gcsTheme) private var theme
    @ObservedObject private var pilot = PilotSettings.shared
    @State private var pitch = 0.0
    @State private var roll = 0.0
    @State private var checkedSteps: Set<Int> = []
    private let checklist = instructorChecklistItems()

    var body: some View {
        Text("Move the sliders: the artificial horizon tilts like the real one in flight.")
            .font(.subheadline).foregroundColor(theme.muted)
        HUDView(roll: roll, pitch: pitch, heading: 0, airspeed: 0, groundspeed: 0, altitude: 0, climbRate: 0,
                armed: false, mode: "STABILIZE", linkAlive: true)
            .frame(height: 240)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Pitch \(Int(pitch))°") {
                    Slider(value: $pitch, in: -25...25)
                }
                LabeledContent("Roll \(Int(roll))°") {
                    Slider(value: $roll, in: -35...35)
                }
            }
            Button("Level Horizon") {
                pitch = 0
                roll = 0
            }
            .buttonStyle(GCSButtonStyle())
            .disabled(pitch == 0 && roll == 0)
            .accessibilityIdentifier("academy.guide.levelHorizon")
        }
        GroupBox("Reading the horizon") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Brown is the ground, blue is the sky. If the right end of the horizon line goes up, the drone is banking right.")
                Text("Nose up moves the horizon down, nose down moves it up.")
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        GroupBox("Mode 2 sticks (most common)") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Left stick up / down: throttle (climb / descend). Left stick left / right: yaw (turn on the spot).")
                Text("Right stick up / down: pitch (forward / backward). Right stick left / right: roll (slide left / right).")
                Text("Let go of both sticks in Loiter and the drone holds its position.")
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        beginnerCapCard
        speedLadderCard
        instructorChecklistCard
    }

    private var beginnerCapCard: some View {
        GroupBox("Beginner Safety Cap (30 m / 5 m/s)") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Beginner Safety Cap (30 m / 5 m/s)", isOn: $pilot.beginnerCap)
                    .accessibilityIdentifier("academy.guide.beginnerCap")
                Text(pilot.capActive
                     ? "Active: Copter altitude is capped at 30 m, speed at 5.0 m/s, and Guided Takeoff presets at 3 / 5 / 10 m."
                     : (pilot.novice
                        ? "Cap is OFF: full Copter altitude (120 m) and speed (20 m/s) limits are unlocked."
                        : "Enable Novice Mode in the top bar for the 30 m / 5 m/s safety cap to take effect."))
                    .font(.subheadline)
                    .foregroundColor(pilot.capActive ? theme.greenText : theme.amberText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var speedLadderCard: some View {
        GroupBox("Speed Ladder") {
            VStack(alignment: .leading, spacing: 8) {
                speedTierRow(
                    name: "Cine (2 m/s)",
                    badge: "Novice OK",
                    badgeColor: theme.greenText,
                    detail: "Smooth, slow positioning for first hovers, tight spaces, and steady video."
                )
                speedTierRow(
                    name: "Normal (5 m/s)",
                    badge: "Cap Max",
                    badgeColor: theme.skyText,
                    detail: "Everyday cruise speed. Maximum speed allowed while Beginner Safety Cap is active."
                )
                speedTierRow(
                    name: "Sport (12 m/s — Pro only)",
                    badge: pilot.capActive ? "Locked by Cap" : "Pro / Cap OFF",
                    badgeColor: pilot.capActive ? theme.amberText : theme.skyText,
                    detail: "Fast transit for experienced pilots in open airspace. Blocked when Beginner Cap is active."
                )
                Text(pilot.capActive
                     ? "Beginner Cap status: Active — Fly setpoints are capped at 30 m / 5.0 m/s."
                     : "Beginner Cap status: Off — full Pro speed range is available on Fly.")
                    .font(.caption)
                    .foregroundColor(pilot.capActive ? theme.greenText : theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func speedTierRow(name: String, badge: String, badgeColor: Color, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(name).font(.subheadline.weight(.bold))
                Spacer()
                Text(badge)
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundColor(badgeColor)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(badgeColor.opacity(0.14)))
            }
            Text(detail)
                .font(.caption)
                .foregroundColor(theme.muted)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.input))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(theme.border, lineWidth: 1))
    }

    private var instructorChecklistCard: some View {
        GroupBox("5-Minute Instructor Checklist") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(checklist) { item in
                    let done = checkedSteps.contains(item.id)
                    Button {
                        if done { checkedSteps.remove(item.id) } else { checkedSteps.insert(item.id) }
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(done ? theme.greenText : theme.muted)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(item.id). \(item.title)")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(done ? theme.greenText : theme.text)
                                Text(item.detail)
                                    .font(.caption)
                                    .foregroundColor(theme.muted)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer()
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.input))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(done ? GCSAccent.green.opacity(0.45) : theme.border, lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                HStack {
                    Text("\(checkedSteps.count) of \(checklist.count) verified")
                        .font(.caption)
                        .foregroundColor(checkedSteps.count == checklist.count ? theme.greenText : theme.muted)
                    Spacer()
                    if !checkedSteps.isEmpty {
                        Button("Reset checklist") { checkedSteps.removeAll() }
                            .buttonStyle(GCSButtonStyle())
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Tab 3: flight modes

private struct ModeCard: Identifiable {
    let id: String
    let when: String
    let text: String
}

private func modeCards() -> [ModeCard] {
    var c: [ModeCard] = []
    c.append(ModeCard(id: "STABILIZE", when: "Manual, no GPS needed",
        text: "You control the tilt, the drone holds its angle but drifts with the wind and does not hold altitude by itself. Harder to fly, a good fallback."))
    c.append(ModeCard(id: "LOITER", when: "Best first mode",
        text: "Needs a good GPS lock. The drone holds position and altitude when you release the sticks. Use this for your first flights."))
    c.append(ModeCard(id: "GUIDED", when: "Fly-to commands from the iPad",
        text: "The drone obeys commands from this app (takeoff, fly to a point). Check the target and the area is clear before you send it."))
    c.append(ModeCard(id: "RTL", when: "Return to launch",
        text: "The drone climbs to the RTL altitude, flies home and lands. Make sure the home point is right and that altitude is above the trees and buildings."))
    c.append(ModeCard(id: "LAND", when: "Controlled landing",
        text: "The drone descends and lands where it is, then disarms. Use it when the area below is clear."))
    c.append(ModeCard(id: "AUTO", when: "Run a planned mission",
        text: "Flies the waypoints you planned. Always review the mission on the map first and stay ready to switch to LOITER or RTL."))
    c.append(ModeCard(id: "AUTOTUNE", when: "Improves the PID gains",
        text: "The drone twitches each axis to learn the best gains. Fly it in calm wind, at a safe height, with plenty of battery. Land and disarm in AUTOTUNE to save the gains."))
    return c
}

private struct ModesTab: View {
    private let cards = modeCards()

    var body: some View {
        Text("Read-only guide. This screen never changes the mode of your drone. Use the Fly screen for that.")
            .font(.subheadline).foregroundColor(.secondary)
        ForEach(cards) { c in
            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(c.id).font(.headline)
                        Spacer()
                        Text(c.when).font(.caption).foregroundColor(.secondary)
                    }
                    Text(c.text).font(.subheadline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: - Tab 4: quiz

private struct QuizQuestion {
    let text: String
    let options: [String]
    let answer: Int
    let why: String
}

private func quizQuestions() -> [QuizQuestion] {
    var q: [QuizQuestion] = []
    q.append(QuizQuestion(
        text: "Before takeoff, what must you check first?",
        options: ["Props are tight and the area is clear", "The drone is as loud as possible", "Nothing, the drone checks itself"],
        answer: 0, why: "Loose props and people nearby are the most common causes of injury. Look before every flight."))
    q.append(QuizQuestion(
        text: "The drone drifts away and you are not sure what to do. What is the safest action?",
        options: ["Push the throttle to maximum", "Switch to RTL or LOITER", "Turn the radio off"],
        answer: 1, why: "RTL brings it home and LOITER holds position, both with GPS. Turning the radio off triggers the failsafe, which is a last resort."))
    q.append(QuizQuestion(
        text: "When should you land because of the battery?",
        options: ["When the low battery warning appears", "When the motors sound weak", "Only when it stops flying"],
        answer: 0, why: "Land at the first low-battery warning. A deeply discharged LiPo is damaged and the drone may fall."))
    q.append(QuizQuestion(
        text: "After AutoTune finishes, how do you keep the new gains?",
        options: ["Switch to LOITER, then land", "Land and disarm while still in AUTOTUNE", "Reboot in the air"],
        answer: 1, why: "ArduPilot saves the tuned gains when you disarm in AUTOTUNE. Changing mode before landing discards them."))
    q.append(QuizQuestion(
        text: "Where is it safe to arm and test the motors?",
        options: ["On the desk with props on", "With props removed, or outdoors in an open field", "Inside near other people"],
        answer: 1, why: "Spinning props cause serious cuts. Remove the props on the bench, and keep people away when they are on."))
    return q
}

private struct QuizTab: View {
    @Environment(\.gcsTheme) private var theme
    private let questions = quizQuestions()
    @State private var picks: [Int: Int] = [:]

    private var score: Int {
        var s = 0
        for (i, q) in questions.enumerated() {
            if picks[i] == q.answer { s += 1 }
        }
        return s
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(0..<questions.count, id: \.self) { i in
                questionBox(i)
            }
            Text("Score: \(score) / \(questions.count)").font(.headline)
            if picks.count == questions.count && score >= 4 {
                Label("Ready to fly!", systemImage: "checkmark.seal.fill")
                    .font(.title3.weight(.bold))
                    .foregroundColor(theme.greenText)
            } else if picks.count == questions.count {
                Text("Read the explanations and try again: you need 4 of 5.").foregroundColor(theme.amberText)
            }
            Button("Restart quiz") { picks = [:] }
                .buttonStyle(GCSButtonStyle())
        }
        .accessibilityIdentifier("academy.quiz")
    }

    private func questionBox(_ i: Int) -> some View {
        let q = questions[i]
        return GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(i + 1). \(q.text)").font(.headline)
                ForEach(0..<q.options.count, id: \.self) { o in
                    optionRow(i, o, q)
                }
                if picks[i] != nil {
                    Text(q.why).font(.footnote).foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func optionRow(_ i: Int, _ o: Int, _ q: QuizQuestion) -> some View {
        let picked = picks[i]
        let color: Color
        if let p = picked {
            if o == q.answer { color = theme.greenText } else if p == o { color = theme.redText } else { color = .primary }
        } else {
            color = .primary
        }
        return Button {
            if picks[i] == nil { picks[i] = o }
        } label: {
            HStack {
                Text(q.options[o]).foregroundColor(color)
                Spacer()
                if picked == o { Image(systemName: o == q.answer ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundColor(color) }
            }
            .padding(8)
            .background(theme.input)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Shared helpers for the parameter tabs

private func paramsReady(_ store: ParameterStore) -> Bool {
    if case .complete = store.downloadState { return true }
    return false
}

private func formatValue(_ v: Float?) -> String {
    guard let v = v else { return "-" }
    return AgentReportExporter.fmt(v)
}

// MARK: - Tab 5: AutoTune and AI check

private struct AutoTuneTab: View {
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var params: ParameterStore
    @EnvironmentObject var link: LinkManager
    @Environment(\.gcsTheme) private var theme

    @State private var axes = 7
    @State private var aggr = 0.1
    @State private var confirmWrite = false
    @State private var before: [String: Float]?
    @State private var reportURL: URL?
    @State private var reportError: String?
    @State private var copied = false

    private let axesChoices: [Int] = [7, 3, 1, 2, 4]

    private func axesName(_ v: Int) -> String {
        switch v {
        case 7: return "All (roll, pitch, yaw)"
        case 3: return "Roll + pitch"
        case 1: return "Roll"
        case 2: return "Pitch"
        case 4: return "Yaw"
        default: return "\(v)"
        }
    }

    private var isCopter: Bool { MAVType(rawValue: vehicle.vehicleType)?.firmware == .copter }
    private var locked: Bool { vehicle.armed || !paramsReady(params) || !isCopter }

    private func loadFromParams() {
        // P-09: finiteInt, so a NaN / inf AUTOTUNE_AXES can't trap.
        if let a = finiteInt(params.params["AUTOTUNE_AXES"]?.value), axesChoices.contains(a) { axes = a }
        if let g = params.params["AUTOTUNE_AGGR"]?.value {
            aggr = min(0.10, max(0.05, (Double(g) * 100).rounded() / 100))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            rules
            settings
            gains
            agent
        }
        .onAppear { loadFromParams() }
        .onChange(of: params.downloadState) { _ in loadFromParams() }
    }

    private var rules: some View {
        GroupBox("How AutoTune saves") {
            VStack(alignment: .leading, spacing: 6) {
                Text("1. Take off in LOITER, climb to a safe height, switch to AUTOTUNE.")
                Text("2. Leave the sticks centred. The drone twitches roll, then pitch, then yaw.")
                Text("3. To KEEP the new gains: land and disarm while still in AUTOTUNE.")
                Text("4. To DISCARD them: switch to another mode (for example LOITER) before landing.")
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var settings: some View {
        GroupBox("AutoTune settings") {
            VStack(alignment: .leading, spacing: 10) {
                if params.params["AUTOTUNE_AXES"] == nil && params.params["AUTOTUNE_AGGR"] == nil {
                    Text("Parameters are not downloaded yet, so the current values are not known.")
                        .font(.footnote).foregroundColor(.secondary)
                }
                LabeledContent("Axes") {
                    Steady(key: [axes, axesChoices]) { // BUG-040
                        Picker("Axes", selection: $axes) {
                            ForEach(axesChoices, id: \.self) { Text(axesName($0)).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                    .equatable()
                }
                Text("AUTOTUNE_AXES now: \(formatValue(params.params["AUTOTUNE_AXES"]?.value))")
                    .font(.caption).foregroundColor(.secondary)
                Stepper("Aggressiveness \(String(format: "%.2f", aggr))", value: $aggr, in: 0.05...0.10, step: 0.01)
                Text("AUTOTUNE_AGGR now: \(formatValue(params.params["AUTOTUNE_AGGR"]?.value)). Lower is gentler (0.05), 0.10 is the default.")
                    .font(.caption).foregroundColor(.secondary)
                Button("Write AutoTune settings...") { confirmWrite = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(locked)
                if vehicle.armed {
                    Text("Locked while armed.").font(.caption).foregroundColor(theme.amberText)
                } else if vehicle.systemID != nil && !isCopter {
                    Text("AutoTune parameters apply to ArduCopter only.").font(.caption).foregroundColor(theme.amberText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog("Write AUTOTUNE_AXES = \(axes) and AUTOTUNE_AGGR = \(String(format: "%.2f", aggr)) to the vehicle?",
                            isPresented: $confirmWrite, titleVisibility: .visible) {
            Button("Write 2 parameters") {
                // P-11: the vehicle may have armed while the dialog was open; setMany refuses and sets the banner.
                if vehicle.armed { return }
                params.setMany(["AUTOTUNE_AXES": Float(axes), "AUTOTUNE_AGGR": Float(aggr)])
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var gains: some View {
        GroupBox("Current rate gains") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(AgentReportExporter.autoTuneGainNames, id: \.self) { n in
                    HStack {
                        Text(n).font(.system(.footnote, design: .monospaced))
                        Spacer()
                        Text(formatValue(params.params[n]?.value)).font(.system(.footnote, design: .monospaced))
                        if let b = before?[n], let c = params.params[n]?.value, b != c {
                            Text(AgentReportExporter.deltaPercent(Double(b), Double(c)) + " %")
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
                Button("Snapshot gains now (as the 'before')") {
                    var snap: [String: Float] = [:]
                    for n in AgentReportExporter.autoTuneGainNames {
                        if let v = params.params[n]?.value { snap[n] = v }
                    }
                    before = snap
                }
                .disabled(!paramsReady(params))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var agent: some View {
        GroupBox("AI check: report for an agent") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Creates a Markdown file with your setup, gains, telemetry summary, messages and all parameters. Share it, with the flight log, with an AI agent for a second opinion.")
                    .font(.footnote).foregroundColor(.secondary)
                HStack(spacing: 10) {
                    Button("Create agent report") { createReport() }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("academy.report.create")
                    Button(copied ? "Copied" : "Copy .md") { copyReport() }
                        .buttonStyle(GCSButtonStyle())
                        .accessibilityIdentifier("academy.report.copy")
                }
                if let err = reportError { Text(err).font(.footnote).foregroundColor(theme.redText) }
                if let url = reportURL {
                    Text(url.lastPathComponent).font(.caption)
                    ShareLink(item: url) { Label("Share .md", systemImage: "square.and.arrow.up") }
                }
                if let t = AgentReportExporter.latestTlog(current: link.tlogURL) {
                    ShareLink(item: t) { Label("Share flight log (\(t.lastPathComponent))", systemImage: "doc") }
                } else {
                    Text("No .tlog recorded yet.").font(.caption).foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func createReport() {
        reportError = nil
        copied = false
        do {
            reportURL = try AgentReportExporter.create(vehicle: vehicle, params: params, history: link.history, before: before)
        } catch {
            reportError = "Could not write the report: \(error.localizedDescription)"
        }
    }

    private func copyReport() {
        let text = AgentReportExporter.markdown(vehicle: vehicle, params: params, history: link.history, before: before)
        UIPasteboard.general.string = text
        copied = true
    }
}
