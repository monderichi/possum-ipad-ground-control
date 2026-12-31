// The top bar: its width variants, screen buttons, voice, diagnostics and pilot menu. Clean-room implementation from docs/cleanroom/Screen-RootView.md; see docs/CLEANROOM_LOG.md.

import SwiftUI

enum RootBarVariant {
    case full, compact, tight
}

struct RootBarActions {
    let connect: () -> Void
    let diagnostics: () -> Void
    let open: (RootScreen) -> Void
    let preArm: () -> Void
}

/// Where the mode pill of the variant on screen is.
struct ModePillAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// Observes neither vehicle nor link: each element is its own small view (BUG-037, BUG-040).
struct RootTopBar: View {
    let link: LinkManager
    let screen: RootScreen
    @Binding var themeSetting: String
    let actions: RootBarActions

    @State private var showModes = false
    @Environment(\.gcsTheme) private var theme
    @Environment(\.gcsWindow) private var window

    var body: some View {
        // The richest variant that fits: mode names and the Novice badge change the space needed.
        ViewThatFits(in: .horizontal) {
            row(.full)
            row(.compact)
            row(.tight)
            ScrollView(.horizontal, showsIndicators: false) { row(.tight) }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(theme.bar.ignoresSafeArea(edges: [.top, .horizontal]))
        .overlay(Rectangle().fill(theme.border).frame(height: 1), alignment: .bottom)
        // The popover hangs outside the variants, so that a change of variant does not close it.
        .overlayPreferenceValue(ModePillAnchorKey.self) { anchor in
            popoverAnchor(anchor)
        }
        .onChange(of: window.isTooSmall) { tooSmall in
            if tooSmall { showModes = false }
        }
    }

    private func popoverAnchor(_ anchor: Anchor<CGRect>?) -> some View {
        GeometryReader { proxy in
            let rect: CGRect = anchor.map { proxy[$0] } ?? .zero
            Color.clear
                .frame(width: rect.width, height: rect.height)
                .allowsHitTesting(false)
                .popover(isPresented: $showModes, arrowEdge: .top) {
                    RootModeGrid(close: { showModes = false })
                        .environment(\.gcsTheme, theme)
                }
                .position(x: rect.midX, y: rect.midY)
        }
    }

    private func row(_ variant: RootBarVariant) -> some View {
        HStack(spacing: 6) {
            status(variant)
            Spacer(minLength: 2)
            RootScreenButtons(screen: screen, variant: variant, open: actions.open)
            Spacer(minLength: 2)
            tools(variant)
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
    }

    private func status(_ variant: RootBarVariant) -> some View {
        HStack(spacing: 6) {
            RootLinkPill(link: link, vehicle: link.vehicle, variant: variant, action: actions.connect)
            RootNoviceBadge(variant: variant)
            RootModePill(variant: variant, action: { showModes = true })
            RootArmPill()
            RootPreArmPill(variant: variant, action: actions.preArm)
        }
    }

    private func tools(_ variant: RootBarVariant) -> some View {
        HStack(spacing: 6) {
            if variant != .tight {
                RootTelemetryStrip(variant: variant)
                RootVoiceButton()
            }
            Button(action: actions.diagnostics) {
                Image(systemName: "info.circle")
                    .frame(width: 14)
                    .gcsPill()
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Diagnostics and feedback")
            RootPilotMenu(variant: variant, themeSetting: $themeSetting)
        }
    }
}

private struct RootScreenButtons: View {
    let screen: RootScreen
    let variant: RootBarVariant
    let open: (RootScreen) -> Void
    @ObservedObject private var pilot = PilotSettings.shared
    @Environment(\.gcsTheme) private var theme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(RootScreen.allCases, id: \.self) { item in
                button(item)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.chip))
    }

    private func button(_ item: RootScreen) -> some View {
        let selected = item == screen
        // Params stays tappable in Novice: the screen itself explains the lock.
        let locked = item == .params && pilot.novice
        let accent: Color = item == .novice ? GCSAccent.green : GCSAccent.sky
        let resting: Color = item == .novice ? theme.greenText : theme.text
        return Button {
            open(item)
        } label: {
            label(item, locked: locked)
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(selected ? .white : resting)
                .opacity(locked && !selected ? 0.55 : 1)
                .padding(.horizontal, variant == .full ? 10 : 7)
                .frame(minWidth: 34, minHeight: 32)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(selected ? accent : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("screen.\(item.title.lowercased())")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func label(_ item: RootScreen, locked: Bool) -> some View {
        HStack(spacing: 4) {
            if locked {
                Image(systemName: "lock.fill")
            }
            if variant == .tight ? !locked : variant == .full && !locked {
                Image(systemName: item.symbol)
            }
            if variant != .tight {
                Text(item.title).lineLimit(1).fixedSize()
            }
        }
    }
}

private struct RootVoiceButton: View {
    @EnvironmentObject var speech: SpeechAlerts

    var body: some View {
        Button {
            speech.enabled.toggle()
        } label: {
            Image(systemName: speech.enabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .frame(width: 14)
                .gcsPill()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(speech.enabled ? "Voice alerts on" : "Voice alerts off")
    }
}

private struct RootPilotMenu: View {
    let variant: RootBarVariant
    @Binding var themeSetting: String
    @ObservedObject private var pilot = PilotSettings.shared
    @EnvironmentObject var speech: SpeechAlerts
    @Environment(\.gcsTheme) private var theme

    /// The narrow bar has no voice button.
    private var includesVoice: Bool { variant == .tight }

    var body: some View {
        // BUG-040: the key holds everything the menu shows or captures.
        Steady(key: [pilot.novice, pilot.beginnerCap, themeSetting, variant, theme.isDark, includesVoice, speech.enabled]) {
            menu
        }
        .equatable()
    }

    private var menu: some View {
        Menu {
            if includesVoice {
                Toggle("Voice alerts", isOn: $speech.enabled)
            }
            Picker("Pilot level", selection: $pilot.novice) {
                Text("Novice").tag(true)
                Text("Pro").tag(false)
            }
            .pickerStyle(.inline)
            if pilot.novice {
                Toggle(capTitle, isOn: $pilot.beginnerCap)
            }
            Picker("Appearance", selection: themeChoice) {
                Text("Cockpit dark").tag("dark")
                Text("Field daylight").tag("daylight")
                Text("Follow the system").tag("system")
            }
            .pickerStyle(.inline)
        } label: {
            menuLabel
        }
        .accessibilityLabel("Pilot level: \(pilot.novice ? "Novice" : "Pro")")
        .accessibilityIdentifier("topbar.pilot")
    }

    private var menuLabel: some View {
        HStack(spacing: 4) {
            Image(systemName: pilot.novice ? "graduationcap.fill" : "person.fill")
            if variant != .tight {
                Text(pilot.novice ? "Novice" : "Pro").fixedSize()
            }
        }
        .gcsPill()
        .contentShape(Rectangle())
    }

    private var capTitle: String {
        "Beginner cap: \(Int(PilotSettings.capAltitude)) m, \(Int(PilotSettings.capSpeed)) m/s"
    }

    /// The old value "light" means daylight and is ticked as such.
    private var themeChoice: Binding<String> {
        Binding(get: { themeSetting == "light" ? "daylight" : themeSetting }, set: { themeSetting = $0 })
    }
}
