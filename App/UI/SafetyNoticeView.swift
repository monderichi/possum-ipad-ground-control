import SwiftUI

/// AR-09 (physical harm): shown once on first launch (release builds) before anything can be
/// connected. website/safety.html has the same points (without Novice mode): change both. Keep it short and factual.
struct SafetyNoticeView: View {
    let onAccept: () -> Void
    @Environment(\.gcsTheme) private var theme

    private let points: [(String, String)] = [
        ("hand.raised.fill", LegalText.ownRisk),
        ("exclamationmark.triangle.fill", "This app can command a real vehicle to arm, spin motors, take off and move. It is not certified for safety-critical use."),
        ("person.fill.checkmark", "You are responsible for flying legally: registration, Remote ID, visual line of sight, height limits and no-fly zones where you fly."),
        ("dot.radiowaves.left.and.right", "Keep an RC transmitter as your primary control and be ready to take over at any time."),
        ("fanblades.fill", "Remove the propellers for motor tests, calibration and any setup on the bench."),
        ("lock.shield", "Internet (4G) links must only run inside a VPN: MAVLink has no encryption or authentication."),
        ("map.fill", "No-fly zones, ground hazards and weather in the app are advice only: they can be missing, wrong or old, and height is not checked against zones. Check the official sources where you fly."),
        ("clock.badge.exclamationmark", "Data over a radio link can be late, lost or wrong. Do not fly by the camera picture alone."),
        ("graduationcap.fill", "New to drones? Novice mode limits speed and altitude and explains each step. You can switch to Pro in the top bar."),
    ]

    /// When the text above was accepted on this iPad, for About & legal. A new text gets a new `safety.ack.vN` key in RootView.
    static var acceptedOn: Date? { UserDefaults.standard.object(forKey: "safety.ack.date") as? Date }
    static func recordAcceptance() { UserDefaults.standard.set(Date(), forKey: "safety.ack.date") }

    /// The text scrolls when the window is too small for it; the button always stays visible.
    var body: some View {
        VStack(spacing: 0) {
            ScrollView { notice }
            HStack(spacing: 16) {
                Text("Free software under the GNU GPL, version 3, without any warranty.").foregroundColor(theme.text)
                Link("Licence and liability", destination: LegalLinks.terms).accessibilityIdentifier("safety.terms")
                Link("Privacy policy", destination: LegalLinks.privacy).accessibilityIdentifier("safety.privacy")
            }
            .font(.footnote)
            .padding(.top, 12)
            Button(action: onAccept) {
                Text("I understand and accept the risk").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("safety.accept")
            .frame(maxWidth: 616)
            .padding(.horizontal, 32)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bg.ignoresSafeArea())
        .interactiveDismissDisabled(true)
    }

    private var notice: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Before you fly").font(.largeTitle.weight(.bold))
            Text("Possum Pilot is a ground control station for ArduPilot vehicles. Please read this once.")
                .foregroundColor(theme.muted)
            ForEach(points, id: \.1) { icon, text in
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: icon).font(.title3).foregroundColor(GCSAccent.amber).frame(width: 30)
                    Text(text).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("No vehicle at hand? Use \"Try the demo\" on the next screen: it replays a recorded simulator flight and sends nothing to any vehicle.")
                .font(.callout).foregroundColor(theme.muted)
        }
        .padding(.horizontal, 32)
        .padding(.top, 32)
        .padding(.bottom, 8)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
    }
}
