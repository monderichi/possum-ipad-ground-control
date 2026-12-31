// The Plan screen's card: mode, list, quick editor, Read / Write / File. Clean-room implementation from docs/cleanroom/Screen-PlanView.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

struct PlanCard: View {
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var mission: MissionStore
    @ObservedObject private var pilot = PilotSettings.shared
    @Environment(\.gcsTheme) private var theme

    @Binding var mode: PlanMode
    @Binding var selection: PlanSelection?
    @Binding var circle: PlanCircle
    /// Mission index -> in a red zone.
    let flagged: [Int: Bool]
    let onOpen: (Int) -> Void
    let onRead: () -> Void
    let onWrite: () -> Void
    let onClear: () -> Void
    let onSave: () -> Void
    let onLoad: () -> Void
    /// nil where the card is always there.
    let onHide: (() -> Void)?

    @State private var editMode = EditMode.inactive

    var body: some View {
        VStack(spacing: 8) {
            header
            if mode == .mission { quickInserts }
            toolRow
            content
            if mode.hasList, let selection, selection.type == mode.listType, selection.item != nil {
                PlanQuickEditor(type: selection.type, index: selection.index,
                                onOpen: { onOpen(selection.index) },
                                onDelete: { delete(IndexSet(integer: selection.index)) })
                    .id("\(selection.type.rawValue)-\(selection.index)")
            }
            progressRow
            actionRow
        }
        .padding(10)
        .onChange(of: mode) { _ in editMode = .inactive }
    }

    private var header: some View {
        Picker("Mode", selection: $mode) {
            ForEach(PlanMode.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    /// Not in the header: five segments need the whole width of the narrow card.
    @ViewBuilder
    private var hideButton: some View {
        if let onHide {
            Button(action: onHide) {
                Image(systemName: "chevron.right.2")
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hide plan card")
            .accessibilityIdentifier("plan.hideCard")
        }
    }

    // MARK: quick inserts

    /// SIM-5: the labels never wrap; when one row is too narrow there are two.
    private var quickInserts: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                takeoffButton
                gridButton
                rtlButton
                landButton
            }
            VStack(spacing: 6) {
                HStack(spacing: 6) { takeoffButton; gridButton }
                HStack(spacing: 6) { rtlButton; landButton }
            }
        }
    }

    private func insertButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).lineLimit(1).fixedSize()
        }
        .buttonStyle(GCSButtonStyle())
    }

    private var takeoffButton: some View {
        insertButton("+ Takeoff") { insert(MissionCmd.takeoff, altitude: mission.defaultAltitude, atStart: true) }
    }
    private var gridButton: some View { insertButton("+ Grid") { mode = .survey } }
    private var rtlButton: some View {
        insertButton("+ RTL") { insert(MissionCmd.returnToLaunch, altitude: 0, atStart: false) }
    }
    private var landButton: some View { insertButton("+ Land") { insert(MissionCmd.land, altitude: 0, atStart: false) } }

    private func insert(_ command: UInt16, altitude: Float, atStart: Bool) {
        var fallback = vehicle.position
        if let p = fallback, !MissionItem.isValidCoordinate(latitude: p.latitude, longitude: p.longitude) { fallback = nil }
        mission.ensureHome(fallback: fallback)
        let item = MissionItem(frame: mission.defaultFrame, command: command, altitude: altitude, missionType: .mission)
        mission.insert(.mission, item, at: atStart ? 1 : mission.mission.count)
    }

    private var toolRow: some View {
        HStack {
            if mode.hasList {
                Button {
                    editMode = editMode == .active ? .inactive : .active
                } label: {
                    Text(editMode == .active ? "Finish" : "Reorder")
                }
                .buttonStyle(GCSButtonStyle())
            }
            hideButton
            Spacer(minLength: 16)
            Button(action: onClear) { Text("Clear") }
                .buttonStyle(GCSButtonStyle(.danger))
        }
    }

    // MARK: list or generator

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .mission, .rally:
            defaultsRow
            list
        case .fence:
            list
        case .survey:
            PlanSurveyPanel().frame(maxHeight: 860) // about its content; a Form cannot say how tall it is
        case .circle:
            PlanCirclePanel(circle: $circle).frame(maxHeight: 690)
        }
    }

    private var defaultsRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("New").gcsCaption().lineLimit(1).fixedSize()
                Spacer(minLength: 0)
                DecimalField("Altitude", value: Binding(get: { Double(mission.defaultAltitude) },
                                                        set: { mission.defaultAltitude = Float($0) }), maxFractionDigits: 1)
                    .keyboardType(.numbersAndPunctuation)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 60)
                    .accessibilityLabel("Default altitude")
                Text("m").font(.system(size: 12))
                PlanFramePicker(frame: $mission.defaultFrame)
            }
            if !MissionStore.altitudeRange.contains(mission.defaultAltitude) {
                PlanProblemText(PlanText.altitudeRange)
            }
        }
    }

    /// The cap limits what Fly and Actions send, not a mission, and a new pilot has to know that.
    private var aboveBeginnerCap: Bool {
        guard pilot.capActive, MAVType(rawValue: vehicle.vehicleType)?.firmware == .copter else { return false }
        let cap = Float(PilotSettings.capAltitude)
        func above(_ z: Float, _ frame: UInt8) -> Bool { frame != MAVFrame.global && z > cap }
        return above(mission.defaultAltitude, mission.defaultFrame)
            || mission.mission.dropFirst().contains { ($0.hasLocation || $0.command == MissionCmd.takeoff) && above($0.z, $0.frame) }
    }

    private static let rowHeight: CGFloat = 34

    private var list: some View {
        let type = mode.listType
        let items = mission.items(type)
        return List {
            ForEach(Array(items.enumerated()), id: \.offset) { entry in
                row(type, entry.offset, entry.element)
                    .deleteDisabled(type == .mission && entry.offset == 0)
                    .moveDisabled(type == .mission && entry.offset == 0)
                    .listRowInsets(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
                    .listRowBackground(isSelected(type, entry.offset) ? GCSAccent.sky.opacity(0.25) : theme.card)
            }
            .onDelete { delete($0) }
            .onMove { mission.moveItems(type, from: $0, to: $1) }
            if items.count <= (type == .mission ? 1 : 0) {
                Text("Nothing planned yet. Tap the map to add points, or press Read to get the vehicle's list.")
                    .font(.system(size: 12))
                    .foregroundColor(theme.muted)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, Self.rowHeight)
        .environment(\.editMode, $editMode)
        // A List takes all the height it gets. No more than its rows need, so that the map shows below a short list.
        .frame(maxHeight: CGFloat(items.count) * (Self.rowHeight + 1) + (items.count <= (type == .mission ? 1 : 0) ? 76 : 4))
    }

    private func isSelected(_ type: MissionType, _ index: Int) -> Bool {
        selection?.type == type && selection?.index == index
    }

    private func delete(_ offsets: IndexSet) {
        // Cleared first: otherwise it would point at the next item, which Delete would then remove.
        selection = nil
        mission.delete(mode.listType, at: offsets)
    }

    // Not merged into one accessibility element: each command name stays its own text (UI tests count them).
    private func row(_ type: MissionType, _ index: Int, _ item: MissionItem) -> some View {
        let isHome = type == .mission && index == 0
        let isCurrent = type == .mission && index > 0 && vehicle.currentWaypoint == index
        let number = type == .mission ? index : index + 1
        return HStack(spacing: 6) {
            Circle()
                .fill(isCurrent ? GCSAccent.green : Color.clear)
                .frame(width: 8, height: 8)
                .accessibilityLabel(isCurrent ? "Vehicle is flying to this item" : "")
                .accessibilityHidden(!isCurrent)
            Group {
                if isHome { Image(systemName: "house.fill") } else { Text("\(number)") }
            }
            // The action sits here, because it makes its element a button and the command name has to stay a text.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isHome ? "Edit home" : "Edit item \(number)")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onOpen(index) }
            .font(.system(size: 12, weight: .bold).monospacedDigit())
            .frame(width: 30, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) {
                Text(isHome ? "Home" : MissionCommandCatalog.name(item.command, vehicleType: vehicle.vehicleType))
                    .font(.system(size: 13, weight: .semibold))
                if item.hasLocation {
                    Text(String(format: "%.6f, %.6f", item.latitude, item.longitude))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundColor(theme.muted)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if item.hasLocation || item.command == MissionCmd.takeoff {
                Text(String(format: "%.0f m", Double(item.z)))
                    .font(.system(size: 12).monospacedDigit())
                    .lineLimit(1)
            }
            if type == .mission, let red = flagged[index] {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(red ? theme.redText : theme.amberText)
                    .accessibilityLabel(red ? "In a no-fly zone" : "In caution airspace")
            }
        }
        .frame(minHeight: 30)
        .foregroundColor(theme.text)
        .contentShape(Rectangle())
        .onTapGesture {
            if editMode != .active { onOpen(index) }
        }
    }

    // MARK: transfer

    @ViewBuilder
    private var progressRow: some View {
        if let type = mission.busy {
            VStack(alignment: .leading, spacing: 4) {
                if let p = mission.progress, p.total > 0 {
                    let done = min(max(p.done, 0), p.total)
                    Text("Transferring \(type.label.lowercased()): \(done) / \(p.total) (\(done * 100 / p.total) %)")
                    ProgressView(value: Double(done), total: Double(p.total))
                } else {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Transferring \(type.label.lowercased())\u{2026}")
                    }
                }
            }
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var actionRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Beside Write in every mode that writes the mission, also after a survey or circle was generated.
            if mode.listType == .mission && aboveBeginnerCap {
                Text(String(format: "Above the beginner cap of %.0f m. The cap does not limit planned altitudes.",
                            PilotSettings.capAltitude))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(theme.amberText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("plan.capNote")
            }
            if !mode.hasList {
                Text("Read and Write act on the mission.").font(.system(size: 11)).foregroundColor(theme.muted)
            }
            HStack(spacing: 8) {
                Button(action: onRead) { Text("Read").frame(maxWidth: .infinity) }
                    .buttonStyle(GCSButtonStyle())
                    .disabled(!mission.isAttached || mission.busy != nil)
                Button(action: onWrite) { Text("Write").frame(maxWidth: .infinity) }
                    .buttonStyle(GCSButtonStyle(.primary))
                    .disabled(!mission.isAttached || mission.busy != nil)
                if mode == .mission { fileMenu }
            }
        }
    }

    private var fileMenu: some View {
        let canSave = mission.mission.count >= 2
        return Steady(key: [canSave, theme.isDark]) {
            Menu {
                Button {
                    onSave()
                } label: {
                    Label("Save .waypoints", systemImage: "square.and.arrow.down")
                }
                .disabled(!canSave)
                Button {
                    onLoad()
                } label: {
                    Label("Load\u{2026}", systemImage: "folder")
                }
            } label: {
                Image(systemName: "doc")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(theme.text)
                    .frame(width: 40, height: 32)
                    .gcsCard(radius: 10)
                    .contentShape(Rectangle())
            }
        }
        .equatable()
        .accessibilityLabel("File") // BUG-035
        .accessibilityIdentifier("plan.file") // TEST-031
    }
}

enum PlanText {
    static var altitudeRange: String {
        String(format: "Altitude must be between %.0f and %.0f m.", Double(MissionStore.altitudeRange.lowerBound),
               Double(MissionStore.altitudeRange.upperBound))
    }

    static func frameName(_ frame: UInt8) -> String {
        switch frame {
        case MAVFrame.globalRelativeAlt: return "Above home"
        case MAVFrame.global: return "Above sea level"
        case MAVFrame.globalTerrainAlt: return "Above terrain"
        default: return "Frame \(frame)"
        }
    }

    /// The offered frames, plus the item's own when it is another one.
    static func frames(including frame: UInt8) -> [UInt8] {
        let offered = [MAVFrame.globalRelativeAlt, MAVFrame.global, MAVFrame.globalTerrainAlt]
        return offered.contains(frame) ? offered : offered + [frame]
    }
}

struct PlanProblemText: View {
    @Environment(\.gcsTheme) private var theme
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(theme.redText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Altitude frame menu, held still while telemetry redraws the screen (BUG-040).
struct PlanFramePicker: View {
    @Environment(\.gcsTheme) private var theme
    @Binding var frame: UInt8

    var body: some View {
        Steady(key: [frame, theme.isDark]) {
            Picker("Altitude frame", selection: $frame) {
                ForEach(PlanText.frames(including: frame), id: \.self) { Text(PlanText.frameName($0)).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .lineLimit(1)
            .fixedSize() // never broken inside a word (SIM-5)
        }
        .equatable()
    }
}

/// Command menu from the vehicle type's catalogue; an unknown command stays selectable and unchanged.
struct PlanCommandPicker: View {
    @Environment(\.gcsTheme) private var theme
    let vehicleType: UInt8
    let command: UInt16
    /// Part of the menu's key: which item the choice is applied to.
    let index: Int
    let onChange: (UInt16) -> Void

    var body: some View {
        Steady(key: [command, vehicleType, index, theme.isDark]) {
            Picker("Command", selection: Binding(get: { command }, set: onChange)) {
                let catalogue = MissionCommandCatalog.commands(vehicleType: vehicleType)
                if !catalogue.contains(where: { $0.id == command }) {
                    Text(MissionCommandCatalog.name(command, vehicleType: vehicleType)).tag(command)
                }
                ForEach(catalogue) { Text($0.title).tag($0.id) }
            }
            .pickerStyle(.menu)
        }
        .equatable()
    }
}

/// The selected item's altitude and command, changed in the plan at once.
private struct PlanQuickEditor: View {
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var mission: MissionStore
    let type: MissionType
    let index: Int
    let onOpen: () -> Void
    let onDelete: () -> Void

    /// The last altitude that stood for a moment: what an out-of-range entry goes back to.
    @State private var entry: Float?
    /// What the field shows while the typed altitude is out of range.
    @State private var refused: Double?

    private var item: MissionItem? {
        let list = mission.items(type)
        return list.indices.contains(index) ? list[index] : nil
    }

    private var isHome: Bool { type == .mission && index == 0 }

    var body: some View {
        if let item {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(isHome ? "Home" : "Item \(type == .mission ? index : index + 1)")
                        .font(.system(size: 12, weight: .heavy))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    DecimalField("Altitude", value: altitude, maxFractionDigits: 1)
                        .keyboardType(.numbersAndPunctuation)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                        .accessibilityLabel("Item altitude")
                    Text("m").font(.system(size: 12))
                }
                if refused != nil { PlanProblemText(PlanText.altitudeRange) }
                if type == .mission && !isHome {
                    PlanCommandPicker(vehicleType: vehicle.vehicleType, command: item.command, index: index) { command in
                        guard var next = self.item else { return }
                        next.command = command
                        mission.update(type, index: index, next)
                    }
                }
                HStack {
                    Button(action: onOpen) { Text("All fields\u{2026}") }
                        .buttonStyle(GCSButtonStyle())
                    Spacer()
                    if !isHome {
                        Button(action: onDelete) { Text("Delete") }
                            .buttonStyle(GCSButtonStyle(.danger))
                    }
                }
            }
            .padding(8)
            .gcsCard()
            .onAppear { entry = item.z }
            // Not at every key: typing "20000" passes through 2000.
            .task(id: item.z.bitPattern) {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if !Task.isCancelled, refused == nil { entry = self.item?.z }
            }
        }
    }

    private var altitude: Binding<Double> {
        Binding(get: { refused ?? Double(item?.z ?? 0) },
                set: { value in
                    guard var next = item else { return }
                    let typed = Float(value)
                    if typed.isFinite && MissionStore.altitudeRange.contains(typed) {
                        refused = nil
                        next.z = typed
                        mission.update(type, index: index, next)
                        return
                    }
                    refused = value
                    // Typing "20000" passes through 2000: put the old altitude back, then let the store say why.
                    if let entry, entry != next.z {
                        var old = next
                        old.z = entry
                        mission.update(type, index: index, old)
                    }
                    next.z = typed
                    mission.update(type, index: index, next)
                })
    }
}
