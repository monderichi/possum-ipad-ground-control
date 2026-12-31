// Design source: prototype/ipad-gcs-ui.html #screen-fly (full-screen map; everything else floats on top as
// `.panel` cards) and gui.md §1.2 (no columns, no modal alerts over the map).
//
//   map ............ FlightMapView (map + badges, setpoint card, banners, map tools: top edge / right column)
//   bottom-left .... HUDCard       (.hud-card, collapses to #hud-pill)
//   right edge ..... FlyDock       (.thumb-dock: ARM / TAKEOFF / HOLD / RTL / LAND)
//   bottom centre .. FlyPillRow    (.bottom-dock) -> FlyDrawer (.fly-drawer) hosting Quick, Actions, Checklist,
//                    Messages, Status, Servo, Graph, Control
//   above the pills  slide-to-confirm bar (ARM / DISARM / RTL) or the takeoff bar, plus a result toast
//
// BUG-037 (round 3): this view observes nothing at all (no VehicleModel, no FastTelemetry); every live value is read
// inside its own small leaf view.

import SwiftUI

struct FlyScreen: View {
    var onOpenNovice: () -> Void = {}
    var onOpenAutoTune: () -> Void = {}
    @State private var drawer: FlyDrawerKind?
    @State private var confirm: FlyConfirm?
    @State private var showTakeoff = false

    /// `-MPTab` is a launch argument for test automation: apply it once per launch, not every time Fly reappears.
    private static var launchTabApplied = false

    // FA-01: the bottom stack (confirm bar, drawer, pill row) sits between the HUD (card 348 pt, or the pill in a narrow
    // window) and the dock (114 pt, or 96 pt narrow), each with a 12 pt margin; see FlyMetrics.
    @Environment(\.gcsWindow) private var window
    @AppStorage("fly.hudHidden") private var hudHiddenWide = false
    @AppStorage("fly.hudHiddenNarrow") private var hudHiddenNarrow = true

    private var hudHidden: Bool { window.isNarrow ? hudHiddenNarrow : hudHiddenWide }
    private var leftReserve: CGFloat { hudHidden ? FlyMetrics.hudPillReserve : FlyMetrics.hudCardReserve }
    private var rightReserve: CGFloat { window.isNarrow ? FlyMetrics.dockReserveNarrow : FlyMetrics.dockReserveWide }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                FlightMapView(onOpenNovice: onOpenNovice, onOpenAutoTune: onOpenAutoTune)

                HUDCard()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(12)

                // prototype `.thumb-dock { right: 12px; bottom: 72px; }` — stays clear of the top-right map tools on 11" iPads.
                FlyDock(confirm: $confirm, showTakeoff: $showTakeoff)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 12)
                    .padding(.bottom, window.isShort ? 12 : 72) // FA-01: a short window has no room above

                VStack(spacing: 8) {
                    Spacer(minLength: 0)
                    FlyResultToast()
                    if let c = confirm {
                        FlyConfirmBar(kind: c, dismiss: { confirm = nil })
                            .id(c)
                    }
                    if showTakeoff {
                        FlyTakeoffBar(dismiss: { showTakeoff = false })
                    }
                    if let d = drawer {
                        FlyDrawer(kind: d, maxHeight: drawerHeight(geo.size.height, d), close: { drawer = nil })
                            .id(d)
                            .padding(.leading, hudHidden || window.isNarrow ? 0 : FlyMetrics.mapLogoWidth)
                    }
                    FlyPillRow(selected: $drawer)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.leading, leftReserve)
                .padding(.trailing, rightReserve)
                .padding(.bottom, 12)
            }
        }
        .onAppear { applyLaunchTab() }
        .onChange(of: confirm != nil) { open in
            if open && window.isNarrow && !hudHiddenNarrow { hudHiddenNarrow = true }
        }
        .onChange(of: drawer != nil) { open in
            if open && window.isNarrow && !hudHiddenNarrow { hudHiddenNarrow = true }
        }
    }

    /// Low enough that a followed vehicle in the middle of the map stays visible; Control is taller for its sticks. Most
    /// pages need less (FlyDrawer).
    private func drawerHeight(_ available: CGFloat, _ kind: FlyDrawerKind) -> CGFloat {
        // FA-01: short windows allow a smaller floor so the drawer never pushes the pill row off-screen.
        let room = kind == .control ? available - 230 : available / 2 - 82
        return min(kind == .control ? 420 : 285, max(window.isShort ? 160 : 220, room))
    }

    private func applyLaunchTab() {
        guard !Self.launchTabApplied else { return }
        Self.launchTabApplied = true
        if let t = LaunchHook.string("MPTab"), let k = FlyDrawerKind.fromLaunchArgument(t) {
            drawer = k
        }
    }
}
