// Design source: prototype/ipad-gcs-ui.html CSS (lines 67–200: cockpit theme variables, .top-bar, .panel,
// .card, .btn*, pills, .map-tool-btn) and gui.md §1.2. One design system for every screen.
//
// Use:
//   @Environment(\.gcsTheme) private var theme
//   .gcsPanel()            floating translucent card over the map (radius 16, border, shadow, blur)
//   .gcsCard()             inner card (radius 12)
//   .gcsPill(tint:)        36 pt status pill (link / mode / armed / pre-arm)
//   Button(...).buttonStyle(GCSButtonStyle(.primary))
//   Button(...).buttonStyle(GCSMapToolStyle())      38 pt map tool button (right column)
// RootView injects the theme with `.environment(\.gcsTheme, ...)`.

import SwiftUI

extension Color {
    /// 0xRRGGBB
    init(hex: UInt32, opacity: Double = 1) {
        let r = Double((hex >> 16) & 0xFF) / 255
        let g = Double((hex >> 8) & 0xFF) / 255
        let b = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

/// Fixed accent colours (same in both themes).
enum GCSAccent {
    static let sky = Color(hex: 0x0EA5E9)        // primary / active tab
    static let skyLight = Color(hex: 0x38BDF8)   // mode pill text
    static let green = Color(hex: 0x10B981)      // link ok / disarmed / success
    static let greenLight = Color(hex: 0x34D399) // novice
    static let amber = Color(hex: 0xF59E0B)      // warning / RTL
    static let amberLight = Color(hex: 0xFBBF24)
    static let red = Color(hex: 0xEF4444)        // armed / danger
    static let redDeep = Color(hex: 0xDC2626)    // leak banner
}

/// The cockpit theme variables (`#ipad-screen[data-cockpit=...]`).
struct GCSTheme {
    let bg: Color
    let bar: Color
    let panel: Color
    let panelSolid: Color
    let card: Color
    let border: Color
    let text: Color
    let muted: Color
    let chip: Color
    let input: Color
    let hover: Color
    let isDark: Bool

    // Theme-adaptive accent text colours (readable on dark panels and Field Daylight light panels).
    var skyText: Color { isDark ? GCSAccent.skyLight : Color(hex: 0x0284C7) }
    var greenText: Color { isDark ? GCSAccent.greenLight : Color(hex: 0x047857) }
    var amberText: Color { isDark ? GCSAccent.amberLight : Color(hex: 0xB45309) }
    var redText: Color { isDark ? Color(hex: 0xF87171) : Color(hex: 0xB91C1C) }

    /// "Cockpit dark" (default in the prototype).
    static let dark = GCSTheme(
        bg: Color(hex: 0x0B111A), bar: Color(hex: 0x0A101A, opacity: 0.95), panel: Color(hex: 0x0F1724, opacity: 0.92),
        panelSolid: Color(hex: 0x111927), card: Color(hex: 0x182234), border: Color(hex: 0x94A3B8, opacity: 0.24),
        text: Color(hex: 0xF1F5F9), muted: Color(hex: 0x94A3B8), chip: Color(hex: 0x1E293B, opacity: 0.92),
        input: Color(hex: 0x0F172A), hover: Color.white.opacity(0.08), isDark: true)

    /// "Field daylight": high-contrast outdoor theme.
    static let daylight = GCSTheme(
        bg: Color(hex: 0xE2E8F0), bar: Color.white.opacity(0.96), panel: Color(hex: 0xF8FAFC, opacity: 0.94),
        panelSolid: Color.white, card: Color(hex: 0xF1F5F9), border: Color(hex: 0x0F172A, opacity: 0.18),
        text: Color(hex: 0x0F172A), muted: Color(hex: 0x475569), chip: Color(hex: 0xE2E8F0, opacity: 0.92),
        input: Color.white, hover: Color(hex: 0x0F172A, opacity: 0.06), isDark: false)

    /// `ui.theme` AppStorage value ("dark" / "daylight" / "system") + the system scheme → theme.
    static func resolve(_ setting: String, system: ColorScheme) -> GCSTheme {
        switch setting {
        case "dark": return .dark
        case "daylight", "light": return .daylight
        default: return system == .dark ? .dark : .daylight
        }
    }
}

private struct GCSThemeKey: EnvironmentKey {
    static let defaultValue = GCSTheme.dark
}

extension EnvironmentValues {
    var gcsTheme: GCSTheme {
        get { self[GCSThemeKey.self] }
        set { self[GCSThemeKey.self] = newValue }
    }
}

// MARK: - Containers

/// `.panel`: translucent floating card over the map.
struct GCSPanelModifier: ViewModifier {
    @Environment(\.gcsTheme) private var theme
    var radius: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .foregroundColor(theme.text)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(theme.panel)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            )
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(theme.border, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.35), radius: 16, x: 0, y: 7)
    }
}

/// `.card`: inner card.
struct GCSCardModifier: ViewModifier {
    @Environment(\.gcsTheme) private var theme
    var radius: CGFloat = 12
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(theme.card))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(theme.border, lineWidth: 1))
    }
}

/// 36 pt tinted pill (`.link-pill`, `.mode-pill`, `.arm-pill`, `.prearm-pill`). `tint == nil` = neutral chip.
struct GCSPillModifier: ViewModifier {
    @Environment(\.gcsTheme) private var theme
    var tint: Color?

    private func resolvedTint(_ t: Color) -> Color {
        if theme.isDark { return t }
        if t == GCSAccent.skyLight || t == GCSAccent.sky { return theme.skyText }
        if t == GCSAccent.greenLight || t == GCSAccent.green { return theme.greenText }
        if t == GCSAccent.amberLight || t == GCSAccent.amber { return theme.amberText }
        if t == GCSAccent.red || t == GCSAccent.redDeep { return theme.redText }
        return t
    }

    func body(content: Content) -> some View {
        let ink = tint.map(resolvedTint)
        let fillAlpha: Double = theme.isDark ? 0.15 : 0.14
        let borderAlpha: Double = theme.isDark ? 0.5 : 0.55
        return content
            .font(.system(size: 12, weight: .bold))
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(height: 36)
            .foregroundColor(ink ?? theme.text)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(ink.map { $0.opacity(fillAlpha) } ?? theme.chip))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(ink.map { $0.opacity(borderAlpha) } ?? theme.border, lineWidth: 1))
    }
}

extension View {
    func gcsPanel(radius: CGFloat = 16) -> some View { modifier(GCSPanelModifier(radius: radius)) }
    func gcsCard(radius: CGFloat = 12) -> some View { modifier(GCSCardModifier(radius: radius)) }
    func gcsPill(tint: Color? = nil) -> some View { modifier(GCSPillModifier(tint: tint)) }
    /// Small uppercase section caption used inside panels ("SPEED & ALTITUDE", "PRIMARY FLIGHT DISPLAY").
    func gcsCaption() -> some View { modifier(GCSCaptionModifier()) }
}

struct GCSCaptionModifier: ViewModifier {
    @Environment(\.gcsTheme) private var theme
    func body(content: Content) -> some View {
        content.font(.system(size: 11, weight: .heavy)).textCase(.uppercase).foregroundColor(theme.muted)
    }
}

// MARK: - Buttons

/// `.btn`, `.btn-primary`, `.btn-danger`, `.btn-success`, `.btn-amber`.
/// Every button label needs `.contentShape(Rectangle())` (BUG-042): without it iOS 26 can give a tap to the next button in a
/// tight row. The shared styles here have it; a `.plain` button must set it on its own label.
struct GCSButtonStyle: ButtonStyle {
    enum Kind { case normal, primary, danger, success, amber }
    var kind: Kind
    init(_ kind: Kind = .normal) { self.kind = kind }

    func makeBody(configuration: Configuration) -> some View {
        GCSButtonBody(kind: kind, configuration: configuration)
    }
}

private struct GCSButtonBody: View {
    @Environment(\.gcsTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    let kind: GCSButtonStyle.Kind
    let configuration: ButtonStyle.Configuration

    // Not inside `body`: a switch with assignments inside a @ViewBuilder body would be parsed as view building.
    private var fill: Color {
        switch kind {
        case .normal: return theme.card
        case .primary: return GCSAccent.sky
        case .danger: return GCSAccent.red.opacity(0.22)
        case .success: return GCSAccent.green
        case .amber: return GCSAccent.amber
        }
    }
    private var stroke: Color {
        switch kind {
        case .normal: return theme.border
        case .primary: return GCSAccent.sky
        case .danger: return GCSAccent.red.opacity(0.6)
        case .success: return GCSAccent.green
        case .amber: return GCSAccent.amber
        }
    }
    private var fg: Color {
        switch kind {
        case .normal: return theme.text
        case .primary, .success: return .white
        case .danger: return GCSAccent.red
        case .amber: return .black
        }
    }

    var body: some View {
        configuration.label
            .font(.system(size: 12, weight: .bold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .frame(minHeight: 32)
            .foregroundColor(fg)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(stroke, lineWidth: 1))
            .contentShape(Rectangle())
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
    }
}

/// `.map-tool-btn`: right-hand map tools column (38 pt default; compact height on shorter iPads).
struct GCSMapToolStyle: ButtonStyle {
    var active: Bool = false
    var minWidth: CGFloat = 102
    var minHeight: CGFloat = 38
    func makeBody(configuration: Configuration) -> some View {
        GCSMapToolBody(active: active, minWidth: minWidth, minHeight: minHeight, configuration: configuration)
    }
}

private struct GCSMapToolBody: View {
    @Environment(\.gcsTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    let active: Bool
    let minWidth: CGFloat
    let minHeight: CGFloat
    let configuration: ButtonStyle.Configuration

    var body: some View {
        let activeColor = theme.skyText
        return configuration.label
            .font(.system(size: minHeight < 36 ? 11 : 12, weight: .bold))
            .padding(.horizontal, minWidth > 0 ? 12 : 0)
            .frame(minWidth: minWidth, minHeight: minHeight)
            .foregroundColor(active ? activeColor : theme.text)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(active ? GCSAccent.sky.opacity(theme.isDark ? 0.2 : 0.14) : theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(active ? activeColor.opacity(theme.isDark ? 0.6 : 0.55) : theme.border, lineWidth: 1))
            .contentShape(Rectangle())
            .shadow(color: Color.black.opacity(0.25), radius: 10, x: 0, y: 4)
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
    }
}
