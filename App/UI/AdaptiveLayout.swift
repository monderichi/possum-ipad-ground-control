// FA-01 (resizable windows): with the iPadOS 27 SDK `UIRequiresFullScreen` is ignored, so the app can be shown in Split View,
// Slide Over or a Stage Manager window of any size. Layout therefore follows the window, never the device:
// RootView measures its window once and publishes it as `\.gcsWindow`; screens read the breakpoints below.
//
//   width  >= 1000 pt  design size (iPad Air 11" / Pro 13" full screen): nothing changes.
//   width  <  1000 pt  `isNarrow`:  Fly collapses HUD + setpoint card, smaller dock, shorter reserves.
//   width  <   900 pt  `isCompact`: Plan card narrower + collapsible, Setup rail icon-only, Params group list in a menu.
//   width  <   780 pt  `isTight`:   top bar uses icon-only nav pills and drops the telemetry strip.
//   height <   700 pt  `isShort`:   Fly dock aligns to the bottom, HUD card drops its tiles, setpoint card is shorter.
//   width < 480 or height < 400     `isTooSmall`: a "make the window larger" cover (controls are hidden, never clipped).

import SwiftUI
import UIKit

/// The size of the app window (including the top bar). The default is the design size, so previews and sheets that do not
/// get the value from RootView behave exactly as before.
struct GCSWindow: Equatable {
    var width: CGFloat = 1194
    var height: CGFloat = 834
    /// The replay bar under the screen takes this much of the height.
    var bottomBar: CGFloat = 0

    var isNarrow: Bool { width < 1000 }
    var isCompact: Bool { width < 900 }
    var isTight: Bool { width < 780 }
    var isShort: Bool { height - bottomBar < 700 }
    var isTooSmall: Bool { width < 480 || height < 400 }
}

private struct GCSWindowKey: EnvironmentKey {
    static let defaultValue = GCSWindow()
}

extension EnvironmentValues {
    var gcsWindow: GCSWindow {
        get { self[GCSWindowKey.self] }
        set { self[GCSWindowKey.self] = newValue }
    }
}

/// Fly-screen sizes that more than one view must agree on (the bottom stack's reserves depend on the HUD and dock widths).
enum FlyMetrics {
    /// HUD pill in a narrow window.
    static let hudPillWidth: CGFloat = 220
    /// Full HUD card (348) + 12 margin + 12 gap.
    static let hudCardReserve: CGFloat = 372
    /// Narrow window with the pill: 12 margin + pill + 8 gap.
    static let hudPillReserve: CGFloat = 240
    /// Apple's logo and "Legal" link stand right of the HUD card; an open panel starts after them (they must stay visible).
    static let mapLogoWidth: CGFloat = 108
    /// Dock: design width 114, narrow windows 96, with 12 margin + 12 gap.
    static let dockWidthWide: CGFloat = 114
    static let dockWidthNarrow: CGFloat = 96
    static let dockReserveWide: CGFloat = 138
    static let dockReserveNarrow: CGFloat = 120
}

/// Minimum window size. 700 x 600 pt is the smallest window in which the Fly screen (top bar, the narrow HUD pill, the
/// 96 pt dock, the pill row and a 300 pt drawer) and the Plan card still fit without overlapping. The system honours it for
/// Stage Manager / Mac windows; Split View and Slide Over ignore it (they can be narrower), which is why the layouts above
/// keep working below it and RootView shows a cover under `isTooSmall`.
enum WindowLimits {
    static let minimum = CGSize(width: 700, height: 600)
}

/// Invisible probe that applies `WindowLimits.minimum` to the window scene it ends up in.
struct WindowSizeRestrictor: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let v = RestrictorView()
        v.isUserInteractionEnabled = false
        v.isHidden = true
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {}

    final class RestrictorView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let scene = window?.windowScene else { return }
            // iOS 16+: nil on platforms/modes that don't support it, so this is a no-op there.
            scene.sizeRestrictions?.minimumSize = WindowLimits.minimum
            // UI tests on the Mac: `-MPWindow 700x600` opens the app in a window of exactly that size (debug builds only).
            let size = (LaunchHook.string("MPWindow") ?? "").split(separator: "x").compactMap { Double($0) }
            if size.count == 2 {
                scene.sizeRestrictions?.minimumSize = CGSize(width: size[0], height: size[1])
                scene.sizeRestrictions?.maximumSize = CGSize(width: size[0], height: size[1])
            }
        }
    }
}

/// Shown over everything when the window is far below the minimum (a 1/3 Split View on a small iPad, or a tiny Slide Over).
/// No control is shown, so nothing can be clipped or hit by accident; the link and the vehicle are not affected.
struct WindowTooSmallView: View {
    @Environment(\.gcsTheme) private var theme

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 28, weight: .bold)).foregroundColor(GCSAccent.skyLight)
            Text("Window too small")
                .font(.system(size: 16, weight: .heavy)).foregroundColor(theme.text)
            Text("Make this window larger to use Possum Pilot. The link to the vehicle stays connected.")
                .font(.system(size: 12)).foregroundColor(theme.muted).multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bg)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("window.tooSmall")
    }
}

/// Toolbar buttons made with `Label` keep their words in a wide window and shrink to the icon in a narrow one
/// (the label stays the accessibility name).
struct IconOnlyWhenNarrow: ViewModifier {
    var on: Bool

    func body(content: Content) -> some View {
        if on {
            content.labelStyle(.iconOnly)
        } else {
            content.labelStyle(.automatic)
        }
    }
}
