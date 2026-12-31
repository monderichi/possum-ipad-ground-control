// Design source: prototype/ipad-gcs-ui.html (.bottom-dock / .drawer-pill / .drawer-pill.active, #fly-drawer /
// .fly-drawer / .drawer-hdr / .drawer-body) and gui.md §1.2. Replaces the old tab strip of the Flight Data column:
// each former tab (Quick, Actions, Checklist, Status, Servo, Control, Graph, Messages) is now a pill at the bottom
// centre that opens a floating drawer hosting the SAME view as before.
//
// The pills are real Buttons whose accessibility label is exactly the old tab title, because the UI tests tap
// `app.buttons[title]`.

import MAVLinkKit
import SwiftUI

enum FlyDrawerKind: String, CaseIterable, Identifiable {
    case quick = "Quick", actions = "Actions", checklist = "Checklist", messages = "Messages", status = "Status",
         servo = "Servo", graph = "Graph", control = "Control"
    var id: String { rawValue }

    /// Test automation `-MPTab status` (lower-case case name, like the old RootView.Tab).
    static func fromLaunchArgument(_ s: String) -> FlyDrawerKind? {
        let t = s.lowercased()
        for k in FlyDrawerKind.allCases where "\(k)" == t || k.rawValue.lowercased() == t { return k }
        return nil
    }
}

// MARK: - Pill row (`.bottom-dock`)

struct FlyPillRow: View {
    @Environment(\.gcsTheme) private var theme
    @EnvironmentObject var vehicle: VehicleModel
    @Binding var selected: FlyDrawerKind?

    /// Control only exists for Rover / Sub (prototype `#pill-control` is hidden otherwise); it stays visible while open.
    private var kinds: [FlyDrawerKind] {
        let fw = MAVType(rawValue: vehicle.vehicleType)?.firmware
        let manual = fw == .rover || fw == .sub
        return FlyDrawerKind.allCases.filter { $0 != .control || manual || selected == .control }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(inset: 13)
            // Upright iPads: tighter first, because nothing shows that the row scrolls.
            row(inset: 7)
            row(inset: 4, size: 11, gap: 2)
            ScrollView(.horizontal, showsIndicators: false) { row(inset: 13) }
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .frame(height: 44)
        .gcsPanel(radius: 14)
    }

    private func row(inset: CGFloat, size: CGFloat = 12, gap: CGFloat = 4) -> some View {
        HStack(spacing: gap) {
            ForEach(kinds) { k in
                pill(k, inset: inset, size: size)
            }
        }
    }

    private func pill(_ k: FlyDrawerKind, inset: CGFloat, size: CGFloat) -> some View {
        let active = selected == k
        return Button {
            selected = active ? nil : k
        } label: {
            HStack(spacing: 6) {
                Text(k.rawValue)
                if k == .messages { MessagesBadge() }
            }
            .font(.system(size: size, weight: .bold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, inset)
            .frame(height: 34)
            .foregroundColor(active ? .white : theme.text)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(active ? GCSAccent.sky : Color.clear))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        // The badge must not change the label: UI tests find the pill by its title.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(k.rawValue)
        .accessibilityAddTraits(active ? AccessibilityTraits([.isButton, .isSelected]) : AccessibilityTraits.isButton)
        .accessibilityIdentifier("pill.\(k.rawValue.lowercased())")
    }
}

/// Count of STATUSTEXT messages that arrived since the Messages drawer was last open (`#msg-badge`).
/// Low-rate: VehicleModel publishes STATUSTEXT at 2 Hz (BUG-037).
private struct MessagesBadge: View {
    @EnvironmentObject var vehicle: VehicleModel
    @AppStorage("fly.msgSeenSeq") private var seen = 0

    var body: some View {
        let total = vehicle.messageSequence
        let unread = total >= seen ? total - seen : total // the log was reset (new session): everything is unread
        if unread > 0 {
            Text("\(min(unread, 99))")
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .foregroundColor(GCSAccent.amberLight)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(Capsule().fill(GCSAccent.amber.opacity(0.25)))
        }
    }
}

// MARK: - Drawer (`.fly-drawer`)

struct FlyDrawer: View {
    @Environment(\.gcsTheme) private var theme
    @EnvironmentObject var vehicle: VehicleModel
    @AppStorage("fly.msgSeenSeq") private var seen = 0
    let kind: FlyDrawerKind
    let maxHeight: CGFloat
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(kind.rawValue).gcsCaption().foregroundColor(theme.text)
                Spacer()
                Button { close() } label: { Text("Close").fixedSize() }
                    .buttonStyle(GCSButtonStyle())
                    .accessibilityIdentifier("drawer.close")
            }
            .padding(.horizontal, 12).padding(.vertical, 5)
            Divider().overlay(theme.border)
            content
                .frame(maxWidth: .infinity, alignment: .top)
        }
        .frame(maxWidth: kind == .quick ? 400 : 560) // the map stays visible beside and above it
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)) // before the panel, so its shadow isn't clipped
        .gcsPanel()
        .onAppear { if kind == .messages { seen = vehicle.messageSequence } }
        .onChange(of: vehicle.messageSequence) { n in if kind == .messages { seen = n } }
        .accessibilityIdentifier("drawer.\(kind.rawValue.lowercased())")
    }

    /// Room for the page below the title row (about 45 pt).
    private var room: CGFloat { max(100, maxHeight - 45) }

    /// A List cannot report its height: no more than its rows need while there are only a few messages.
    private var messagesHeight: CGFloat {
        vehicle.messages.isEmpty ? 48 : min(room, CGFloat(vehicle.messages.count) * 48 + 12)
    }

    // The same views the old tab strip hosted, each only as tall as its content (user feedback, 2026-12-29).
    @ViewBuilder
    private var content: some View {
        switch kind {
        case .quick: FittingScroll(maxHeight: room) { QuickView() }
        case .actions: FittingScroll(maxHeight: room) { ActionsView() }
        case .servo: FittingScroll(maxHeight: room) { ServoView() }
        case .control: FittingScroll(maxHeight: room) { ControlView() }
        case .checklist: ChecklistView().scrollContentBackground(.hidden).frame(maxHeight: room)
        case .graph: GraphView().frame(maxHeight: min(room, 260))
        case .status: StatusListView().scrollContentBackground(.hidden).frame(maxHeight: room)
        case .messages: MessagesView().scrollContentBackground(.hidden).frame(maxHeight: messagesHeight)
        }
    }
}

/// A scroll view that is no taller than its content; a plain one always takes all the height it is offered.
private struct FittingScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: Content
    @State private var contentHeight: CGFloat?

    var body: some View {
        ScrollView {
            content
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(GeometryReader { geo in
                    Color.clear.preference(key: DrawerContentHeight.self, value: geo.size.height)
                })
        }
        .onPreferenceChange(DrawerContentHeight.self) { contentHeight = $0 }
        .frame(maxHeight: min(contentHeight ?? maxHeight, maxHeight))
    }
}

private struct DrawerContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
