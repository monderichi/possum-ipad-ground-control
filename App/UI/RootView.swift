// The app's window: top bar, the five screens, replay bar, launch order. Clean-room implementation from docs/cleanroom/Screen-RootView.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

enum RootScreen: CaseIterable {
    case fly, plan, setup, params, novice

    var title: String {
        switch self {
        case .fly: return "Fly"
        case .plan: return "Plan"
        case .setup: return "Setup"
        case .params: return "Params"
        case .novice: return "Novice"
        }
    }

    var symbol: String {
        switch self {
        case .fly: return "paperplane.fill"
        case .plan: return "map.fill"
        case .setup: return "wrench.and.screwdriver.fill"
        case .params: return "slider.horizontal.3"
        case .novice: return "graduationcap.fill"
        }
    }

    /// `-MPScreen` (debug builds only).
    static func named(_ name: String?) -> RootScreen? {
        switch name?.lowercased() {
        case "fly", "data": return .fly
        case "plan": return .plan
        case "setup": return .setup
        case "params", "config": return .params
        case "novice": return .novice
        default: return nil
        }
    }
}

struct RootView: View {
    /// BUG-040: a plain constant. Observing the link here rebuilt every open menu once a second.
    let link: LinkManager

    @State private var screen = RootScreen.named(LaunchHook.string("MPScreen")) ?? .fly
    @State private var academyTab: NoviceAcademyView.Tab?
    @State private var window = GCSWindow()
    @State private var showSplash = !SplashOverlay.shouldSkip
    @State private var showSafety = false
    @State private var showConnect = false
    @State private var showDiagnostics = false
    @State private var launched = false
    @State private var autoConnected = false
    @AppStorage("ui.theme") private var themeSetting = "dark"
    /// v2: you fly at your own risk. v3: it also covered the terms of use. v4: free software under the GPLv3. A new number shows the notice once more to everybody.
    @AppStorage("safety.ack.v4") private var safetyAccepted = false
    @Environment(\.colorScheme) private var systemScheme

    private var theme: GCSTheme { GCSTheme.resolve(themeSetting, system: systemScheme) }

    private var preferredScheme: ColorScheme? {
        switch themeSetting {
        case "dark": return .dark
        case "daylight", "light": return .light
        default: return nil
        }
    }

    var body: some View {
        layers
            .environment(\.gcsWindow, window)
            .environment(\.gcsTheme, theme)
            .background(windowProbe)
            .background(WindowSizeRestrictor())
            .preferredColorScheme(preferredScheme)
            .sheet(isPresented: $showConnect) {
                ConnectView().modifier(presented)
            }
            .sheet(isPresented: $showDiagnostics) {
                DiagnosticsView().modifier(presented)
            }
            .fullScreenCover(isPresented: $showSafety) {
                SafetyNoticeView(onAccept: acceptSafety).modifier(presented)
            }
            .onAppear(perform: launch)
    }

    /// Sheets and covers do not reliably inherit the theme.
    private var presented: PresentedTheme { PresentedTheme(theme: theme, scheme: preferredScheme) }

    private var layers: some View {
        ZStack {
            VStack(spacing: 0) {
                RootTopBar(link: link, screen: screen, themeSetting: $themeSetting, actions: barActions)
                content
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                RootReplaySlot(link: link)
            }
            .onPreferenceChange(ReplayBarHeight.self) { window.bottomBar = $0 }
            .accessibilityHidden(window.isTooSmall)
            // FA-01: covers every control and takes all touches; the link and the screen stay alive underneath.
            if window.isTooSmall {
                WindowTooSmallView()
                    .contentShape(Rectangle())
                    .background(theme.bg.ignoresSafeArea())
            }
            if showSplash {
                SplashOverlay(onFinish: {
                    showSplash = false
                    afterSplash()
                })
            }
        }
        .background(theme.bg.ignoresSafeArea())
    }

    private func resized(_ size: CGSize) {
        window.width = size.width
        window.height = size.height
    }

    /// The whole window, also the parts under the safe area and the keyboard.
    private var windowProbe: some View {
        GeometryReader { geo in
            Color.clear
                .onAppear { resized(geo.size) }
                .onChange(of: geo.size) { resized($0) }
        }
        .ignoresSafeArea()
    }

    @ViewBuilder private var content: some View {
        switch screen {
        case .fly:
            FlyScreen(onOpenNovice: { openAcademy(.guide) }, onOpenAutoTune: { openAcademy(.autotune) })
        case .plan:
            PlanView()
        case .setup:
            SetupView()
        case .params:
            ParametersView(onOpenNovice: { openAcademy(.guide) })
        case .novice:
            NoviceAcademyView(onOpenFly: openFlyAsNovice, initialTab: academyTab)
        }
    }

    // MARK: navigation

    private var barActions: RootBarActions {
        RootBarActions(
            connect: { showConnect = true },
            diagnostics: { showDiagnostics = true },
            open: { target in
                if target == .novice { academyTab = nil }
                screen = target
            },
            preArm: {
                // Sticky: Setup reads it even if it does not exist yet.
                AppNavigation.shared.requestedSetupPage = "prearm"
                screen = .setup
            })
    }

    private func openAcademy(_ tab: NoviceAcademyView.Tab) {
        academyTab = tab
        screen = .novice
    }

    private func openFlyAsNovice() {
        // A beginner never lands on Fly uncapped.
        PilotSettings.shared.novice = true
        screen = .fly
    }

    // MARK: launch order

    private func launch() {
        guard !launched else { return }
        launched = true
        // Without this there is no no-fly-zone warning on Fly at all.
        NFZFlyMonitor.shared.start(vehicle: link.vehicle, speech: link.speech)
        autoConnected = autoConnect()
        // Splash, notice and sheet follow each other: iPadOS drops one of two presentations made at the same moment.
        if !showSplash {
            DispatchQueue.main.async { afterSplash() }
        }
        if LaunchHook.bool("MPShowDiagnostics") || LaunchHook.bool("MPShowInspector") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { showDiagnostics = true }
        }
    }

    /// AR-09: in a release build nothing can be connected before the notice was accepted once.
    private var safetyDue: Bool {
        if safetyAccepted { return false }
        #if DEBUG
        return LaunchHook.bool("MPShowSafety")
        #else
        return true
        #endif
    }

    private func afterSplash() {
        if autoConnected { return }
        if safetyDue {
            showSafety = true
        } else if !link.state.isActive {
            showConnect = true
        }
    }

    private func acceptSafety() {
        safetyAccepted = true
        SafetyNoticeView.recordAcceptance()
        showSafety = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if !link.state.isActive { showConnect = true }
        }
    }

    /// `-MPAutoConnect <kind>:<host>:<port>` (debug builds only). True when it connected.
    private func autoConnect() -> Bool {
        guard let value = LaunchHook.string("MPAutoConnect"), !link.state.isActive else { return false }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, !parts[1].isEmpty, let port = UInt16(parts[2]) else { return false }
        let kind: LinkKind
        switch parts[0].lowercased() {
        case "udp": kind = .udpConnect
        case "4g": kind = .cellular4G
        default: kind = .tcp
        }
        var backup: BackupLink?
        if let text = LaunchHook.string("MPBackupPort"), let backupPort = UInt16(text) {
            backup = BackupLink(host: "127.0.0.1", port: backupPort, localPort: 14550)
        }
        link.connect(kind: kind, host: parts[1], port: port, bleDevice: nil, backup: backup)
        return true
    }
}

private struct PresentedTheme: ViewModifier {
    let theme: GCSTheme
    let scheme: ColorScheme?

    func body(content: Content) -> some View {
        content
            .environment(\.gcsTheme, theme)
            .preferredColorScheme(scheme)
    }
}
