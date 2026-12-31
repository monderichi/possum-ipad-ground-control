// Editor sheet for every field of one mission, fence or rally item. Clean-room implementation from docs/cleanroom/Screen-PlanView.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

/// Edits a copy: Cancel drops it, Done stores it.
struct PlanItemEditor: View {
    @EnvironmentObject var vehicle: VehicleModel
    @EnvironmentObject var mission: MissionStore
    @Environment(\.gcsTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let type: MissionType
    let index: Int
    let original: MissionItem
    let onDeleted: () -> Void

    @State private var command: UInt16
    @State private var frame: UInt8
    @State private var params: [Double]
    @State private var latitude: Double
    @State private var longitude: Double
    @State private var altitude: Double
    @State private var paramValid = [true, true, true, true]
    @State private var latitudeValid = true
    @State private var longitudeValid = true
    @State private var altitudeValid = true
    @State private var problem: String?
    @State private var askFlyTo = false

    init(type: MissionType, index: Int, original: MissionItem, onDeleted: @escaping () -> Void) {
        self.type = type
        self.index = index
        self.original = original
        self.onDeleted = onDeleted
        _command = State(initialValue: original.command)
        _frame = State(initialValue: original.frame)
        _params = State(initialValue: PlanItemEditor.parameters(original))
        _latitude = State(initialValue: original.latitude)
        _longitude = State(initialValue: original.longitude)
        _altitude = State(initialValue: Double(original.z))
    }

    private static func parameters(_ item: MissionItem) -> [Double] {
        [Double(item.param1), Double(item.param2), Double(item.param3), Double(item.param4)]
    }

    private var isHome: Bool { type == .mission && index == 0 }

    private var title: String {
        if isHome { return "Home" }
        switch type {
        case .mission: return "Mission item \(index)"
        case .fence: return "Fence item \(index + 1)"
        case .rally: return "Rally point \(index + 1)"
        }
    }

    /// Labels of parameters 1-4; an empty one is hidden and its value kept.
    private var labels: [String] {
        if let info = MissionCommandCatalog.info(command, vehicleType: vehicle.vehicleType), info.p.count >= 4 {
            return Array(info.p.prefix(4))
        }
        switch command {
        case MissionCmd.fencePolygonInclusion, MissionCmd.fencePolygonExclusion: return ["Vertex count", "", "", ""]
        case MissionCmd.fenceCircleInclusion, MissionCmd.fenceCircleExclusion: return ["Radius (m)", "", "", ""]
        default: return ["Parameter 1", "Parameter 2", "Parameter 3", "Parameter 4"]
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                commandSection
                parameterSection
                positionSection
                actionSection
            }
            .gcsFormStyle()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { done() }
                }
            }
            .alert("Not stored", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } }),
                   presenting: problem) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
        }
    }

    @ViewBuilder
    private var commandSection: some View {
        if !isHome {
            Section {
                if type == .mission {
                    PlanCommandPicker(vehicleType: vehicle.vehicleType, command: command, index: index) { command = $0 }
                } else {
                    Text(MissionCommandCatalog.name(command, vehicleType: vehicle.vehicleType))
                }
                LabeledContent("Altitude frame") { PlanFramePicker(frame: $frame) }
            }
        }
    }

    private var parameterSection: some View {
        let names = labels
        return Section {
            ForEach(0..<4, id: \.self) { i in
                if !names[i].isEmpty {
                    field(names[i], value: $params[i], digits: 2, valid: $paramValid[i])
                }
            }
        }
    }

    private var positionSection: some View {
        Section {
            field("Latitude", value: $latitude, digits: 7, valid: $latitudeValid)
            field("Longitude", value: $longitude, digits: 7, valid: $longitudeValid)
            field("Altitude (m)", value: $altitude, digits: 1, valid: $altitudeValid)
            if vehicle.position != nil {
                Button("Use the vehicle's position") {
                    // Read at the moment of the tap, not when the sheet opened.
                    guard let p = vehicle.position,
                          MissionItem.isValidCoordinate(latitude: p.latitude, longitude: p.longitude) else {
                        problem = "The vehicle's position is not known."
                        return
                    }
                    latitude = p.latitude
                    longitude = p.longitude
                }
            }
        }
    }

    private func field(_ label: String, value: Binding<Double>, digits: Int, valid: Binding<Bool>) -> some View {
        // Not LabeledContent: it makes one element of both, and a tap in its middle misses the field.
        HStack {
            Text(label).accessibilityHidden(true)
            DecimalField(label, value: value, maxFractionDigits: digits, isValid: valid)
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(label)
        }
    }

    @ViewBuilder
    private var actionSection: some View {
        if !isHome {
            Section {
                if type == .mission && mission.isAttached {
                    Button("Fly to this waypoint now") { askFlyTo = true }
                        .disabled(mission.busy != nil)
                        .alert("Fly to waypoint \(index)?", isPresented: $askFlyTo) {
                            Button("Fly to waypoint") { flyTo() }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text(flyToMessage)
                        }
                    Text("The vehicle continues the mission from there when it is in AUTO.")
                        .font(.system(size: 12))
                        .foregroundColor(theme.muted)
                }
                Button("Delete", role: .destructive) { delete() }
            }
        }
    }

    private var flyToMessage: String {
        var text = "The vehicle jumps to mission item \(index) and continues from there."
        if !mission.matchesVehicle(.mission) {
            text += " The mission on this iPad differs from the one last read from or written to the vehicle: "
                + "the vehicle may hold another mission, so its item \(index) may be somewhere else."
        }
        if original.hasLocation {
            let from = vehicle.positionStale ? nil : vehicle.position
            let target = GeoPoint(latitude: original.latitude, longitude: original.longitude)
            if let zones = NFZChecks.stillLoading ?? NFZChecks.flyHereWarning(from: from, to: target) {
                text += "\n\nNo-fly zones: " + zones
            }
        }
        return text
    }

    /// The list can change under the open sheet (a Read finishing): never touch another item.
    private var unchanged: Bool {
        let list = mission.items(type)
        return list.indices.contains(index) && planSameItem(list[index], original)
    }

    private static let listChanged = "The list changed while this editor was open. Close it and open the item again."

    private func flyTo() {
        guard unchanged else {
            problem = PlanItemEditor.listChanged
            return
        }
        mission.setCurrent(index)
        dismiss()
    }

    private func delete() {
        guard unchanged else {
            problem = PlanItemEditor.listChanged
            return
        }
        onDeleted()
        mission.delete(type, at: IndexSet(integer: index))
        dismiss()
    }

    private func done() {
        guard unchanged else {
            problem = PlanItemEditor.listChanged
            return
        }
        // BUG-007: 214.75 degrees and more used to crash, 90...214 was stored and uploaded.
        if MissionCmd.hasLocation(command) && !MissionItem.isValidCoordinate(latitude: latitude, longitude: longitude) {
            problem = "This position does not exist: latitude goes from -90 to 90, longitude from -180 to 180."
            return
        }
        let z = Float(altitude)
        guard z.isFinite, MissionStore.altitudeRange.contains(z) else {
            problem = PlanText.altitudeRange
            return
        }
        let before = PlanItemEditor.parameters(original)
        let names = labels
        for i in 0..<4 where !names[i].isEmpty {
            // An untouched NaN ("use the default") is kept; a typed value must be usable.
            let touched = params[i].bitPattern != before[i].bitPattern
            if (touched && !Float(params[i]).isFinite) || (!paramValid[i] && before[i].isFinite) {
                problem = "\(names[i]) is not a number."
                return
            }
        }
        guard latitudeValid, longitudeValid, altitudeValid else {
            problem = "Correct the marked field."
            return
        }
        // Only changed values are written, so that opening and closing rounds nothing.
        var item = original
        item.command = command
        item.frame = frame
        if params[0].bitPattern != before[0].bitPattern { item.param1 = Float(params[0]) }
        if params[1].bitPattern != before[1].bitPattern { item.param2 = Float(params[1]) }
        if params[2].bitPattern != before[2].bitPattern { item.param3 = Float(params[2]) }
        if params[3].bitPattern != before[3].bitPattern { item.param4 = Float(params[3]) }
        if latitude != original.latitude { item.latitude = latitude }
        if longitude != original.longitude { item.longitude = longitude }
        if altitude != Double(original.z) { item.z = z }
        mission.update(type, index: index, item)
        dismiss()
    }
}
