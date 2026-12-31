// Possum Pilot 1.0 s launch / splash screen overlay (Cockpit Dark theme, auto-dismisses <= 1.0 s).

import SwiftUI

struct SplashOverlay: View {
    let onFinish: () -> Void

    @State private var progress: CGFloat = 0
    @State private var opacity: Double = 1
    @State private var dismissed = false

    static var shouldSkip: Bool {
        if LaunchHook.string("MPAutoConnect") != nil || LaunchHook.string("MPScreen") != nil {
            return true
        }
        return ProcessInfo.processInfo.arguments.contains("-link.kind")
    }

    private var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    var body: some View {
        ZStack {
            Color(red: 10.0 / 255.0, green: 16.0 / 255.0, blue: 26.0 / 255.0)
                .ignoresSafeArea()

            RadialGradient(
                gradient: Gradient(colors: [
                    Color(red: 14.0 / 255.0, green: 165.0 / 255.0, blue: 233.0 / 255.0).opacity(0.22),
                    Color.clear
                ]),
                center: .center,
                startRadius: 20,
                endRadius: 360
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                ZStack {
                    Circle()
                        .stroke(Color(red: 56.0 / 255.0, green: 189.0 / 255.0, blue: 248.0 / 255.0).opacity(0.30), lineWidth: 2)
                        .frame(width: 244, height: 244)
                    Circle()
                        .stroke(Color(red: 249.0 / 255.0, green: 115.0 / 255.0, blue: 22.0 / 255.0).opacity(0.65), lineWidth: 2.5)
                        .frame(width: 230, height: 230)
                    Image("PossumPilotLogo")
                        .resizable()
                        .scaledToFill()
                        .frame(width: 220, height: 220)
                        .clipShape(Circle())
                }
                .padding(.bottom, 26)

                Text("POSSUM PILOT")
                    .font(.system(size: 40, weight: .heavy, design: .rounded))
                    .tracking(2)
                    .foregroundColor(Color(red: 248.0 / 255.0, green: 250.0 / 255.0, blue: 252.0 / 255.0))

                Text("iPad Ground Control Station \u{2022} for ArduPilot vehicles")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(Color(red: 148.0 / 255.0, green: 163.0 / 255.0, blue: 184.0 / 255.0))
                    .padding(.top, 8)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color(red: 30.0 / 255.0, green: 41.0 / 255.0, blue: 59.0 / 255.0))
                        .frame(width: 220, height: 4)
                    Capsule()
                        .fill(Color(red: 14.0 / 255.0, green: 165.0 / 255.0, blue: 233.0 / 255.0))
                        .frame(width: 220 * progress, height: 4)
                }
                .padding(.top, 22)

                Spacer()

                VStack(spacing: 8) {
                    Text("Made by EliaKr & monder")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Color(red: 226.0 / 255.0, green: 232.0 / 255.0, blue: 240.0 / 255.0))
                        .padding(.horizontal, 26)
                        .padding(.vertical, 10)
                        .background(
                            Capsule()
                                .fill(Color(red: 17.0 / 255.0, green: 25.0 / 255.0, blue: 39.0 / 255.0).opacity(0.9))
                                .overlay(Capsule().stroke(Color(red: 148.0 / 255.0, green: 163.0 / 255.0, blue: 184.0 / 255.0).opacity(0.25), lineWidth: 1))
                        )

                    Text("v\(appVersion)")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(Color(red: 100.0 / 255.0, green: 116.0 / 255.0, blue: 139.0 / 255.0))
                }
                .padding(.bottom, 34)
            }
        }
        .opacity(opacity)
        .contentShape(Rectangle())
        .onTapGesture { dismissNow() }
        .onAppear {
            withAnimation(.easeOut(duration: 0.85)) {
                progress = 1.0
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) {
                dismissNow()
            }
        }
        .accessibilityIdentifier("splash.overlay")
    }

    private func dismissNow() {
        guard !dismissed else { return }
        dismissed = true
        withAnimation(.easeOut(duration: 0.15)) {
            opacity = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            onFinish()
        }
    }
}
