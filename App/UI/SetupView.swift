// Setup workspace: page catalogue, page rail and screen shell. Clean-room implementation from docs/cleanroom/Screen-SetupView.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

/// Vehicle family as far as Setup cares.
enum SetupFamily: Equatable {
    case copter, plane, rover, sub, tracker, unknown

    init(vehicleType: UInt8) {
        switch MAVType(rawValue: vehicleType)?.firmware {
        case .copter?: self = .copter
        case .plane?: self = .plane
        case .rover?: self = .rover
        case .sub?: self = .sub
        case .tracker?: self = .tracker
        default: self = .unknown
        }
    }
}

/// Case names are used by `MPSetupPage` and `AppNavigation.requestedSetupPage`; titles by the UI tests.
private enum SetupPage: String, CaseIterable, Identifiable {
    case prearm, conditions, easyconfig, fence, battery, failsafe
    case alignment, accel, compass, radio, modes, motors, motordir, servo, othercal, serial
    case frame, roversetup, subsetup, tuning, rates, osd, vtx, gps, compasscfg, rangefinder, airspeed, flow
    case logs, backups, cli, planner, claude

    var id: String { rawValue }

    var title: String {
        switch self {
        case .prearm: return "Pre-arm & sensors"
        case .conditions: return "Conditions & NFZ"
        case .easyconfig: return "Easy configuration"
        case .fence: return "Geofence & max altitude"
        case .battery: return "Battery monitor"
        case .failsafe: return "Failsafe"
        case .alignment: return "3D alignment"
        case .accel: return "Accelerometer"
        case .compass: return "Compass"
        case .radio: return "Radio calibration"
        case .modes: return "Flight modes"
        case .motors: return "Motor test"
        case .motordir: return "Motor direction"
        case .servo: return "Servo output"
        case .othercal: return "Other calibrations"
        case .serial: return "Serial ports"
        case .frame: return "Frame type"
        case .roversetup: return "Rover setup"
        case .subsetup: return "ROV setup"
        case .tuning: return "Tuning"
        case .rates: return "Rates & expo"
        case .osd: return "FPV OSD"
        case .vtx: return "VTX band & power"
        case .gps: return "GPS"
        case .compasscfg: return "Compass config"
        case .rangefinder: return "Rangefinder"
        case .airspeed: return "Airspeed sensor"
        case .flow: return "Optical flow"
        case .logs: return "DataFlash logs"
        case .backups: return "Backups & diff"
        case .cli: return "Field CLI"
        case .planner: return "Planner settings"
        case .claude: return "Claude access"
        }
    }

    var icon: String {
        switch self {
        case .prearm: return "checklist"
        case .conditions: return "cloud.sun"
        case .easyconfig: return "wand.and.stars"
        case .fence: return "square.dashed"
        case .battery: return "battery.75"
        case .failsafe: return "shield"
        case .alignment: return "move.3d"
        case .accel: return "level"
        case .compass: return "safari"
        case .radio: return "antenna.radiowaves.left.and.right"
        case .modes: return "switch.2"
        case .motors: return "fanblades"
        case .motordir: return "arrow.triangle.2.circlepath"
        case .servo: return "slider.horizontal.3"
        case .othercal: return "wrench"
        case .serial: return "cable.connector"
        case .frame: return "square.grid.2x2"
        case .roversetup: return "car"
        case .subsetup: return "drop"
        case .tuning: return "speedometer"
        case .rates: return "chart.xyaxis.line"
        case .osd: return "tv"
        case .vtx: return "dot.radiowaves.right"
        case .gps: return "location"
        case .compasscfg: return "location.north.circle"
        case .rangefinder: return "ruler"
        case .airspeed: return "wind"
        case .flow: return "eye"
        case .logs: return "doc.text"
        case .backups: return "clock.arrow.circlepath"
        case .cli: return "terminal"
        case .planner: return "gearshape"
        case .claude: return "text.magnifyingglass"
        }
    }

    var stage: Int {
        switch self {
        case .prearm, .conditions, .easyconfig, .fence, .battery, .failsafe: return 1
        case .alignment, .accel, .compass, .radio, .modes, .motors, .motordir, .servo, .othercal, .serial: return 2
        case .frame, .roversetup, .subsetup, .tuning, .rates, .osd, .vtx, .gps, .compasscfg, .rangefinder, .airspeed,
             .flow:
            return 3
        case .logs, .backups, .cli, .planner, .claude: return 4
        }
    }

    static let stageNames: [Int: String] = [1: "Pre-flight", 2: "Calibrate", 3: "Vehicle", 4: "Logs & app"]

    func isShown(for family: SetupFamily) -> Bool {
        switch self {
        case .fence, .failsafe, .modes, .tuning, .osd, .vtx, .flow:
            return [.copter, .plane, .rover, .unknown].contains(family)
        case .motors: return [.copter, .rover, .sub, .unknown].contains(family)
        case .motordir, .frame, .rates: return family == .copter || family == .unknown
        case .roversetup: return family == .rover
        case .subsetup: return family == .sub
        case .rangefinder: return family != .tracker
        case .airspeed: return family == .plane || family == .unknown
        default: return true
        }
    }

    /// The servo page is deliberately locked: it moves outputs to other functions.
    var lockedWhileArmed: Bool {
        switch self {
        case .prearm, .conditions, .logs, .cli, .planner, .claude: return false
        default: return true
        }
    }

    var needsVehicle: Bool { self != .planner && self != .conditions && self != .claude }

    /// Pages that show `ParameterStore.banner`, so that a failed write does not look like a success.
    var writesParameters: Bool {
        switch self {
        case .prearm, .conditions, .accel, .compass, .motors, .othercal, .logs, .planner, .claude: return false
        default: return true
        }
    }
}

struct SetupView: View {
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var params: ParameterStore
    @EnvironmentObject private var commands: CommandCenter
    @Environment(\.gcsTheme) private var theme
    @Environment(\.gcsWindow) private var window

    private static let launchPage = LaunchHook.string("MPSetupPage").flatMap { SetupPage(rawValue: $0) }
    @State private var selection: SetupPage = SetupView.launchPage ?? .prearm

    private var family: SetupFamily { SetupFamily(vehicleType: vehicle.vehicleType) }
    /// The selection is kept when the connected firmware lacks the page: it returns with a matching vehicle.
    private var page: SetupPage { selection.isShown(for: family) ? selection : .prearm }

    var body: some View {
        HStack(spacing: 0) {
            rail
            Rectangle().fill(theme.border).frame(width: 1)
            detail
        }
        .background(theme.bg)
        .foregroundColor(theme.text)
        // A publisher also delivers the value that was set before this view existed.
        .onReceive(AppNavigation.shared.$requestedSetupPage) { name in
            guard let name else { return }
            if let requested = SetupPage(rawValue: name) { selection = requested }
            DispatchQueue.main.async { AppNavigation.shared.requestedSetupPage = nil }
        }
    }

    // MARK: rail

    private var rail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(1...4, id: \.self) { stage in
                    stageGroup(stage)
                }
            }
            .padding(6)
        }
        .frame(width: window.isCompact ? 60 : 230)
        .background(theme.panelSolid)
    }

    @ViewBuilder
    private func stageGroup(_ stage: Int) -> some View {
        let pages = SetupPage.allCases.filter { $0.stage == stage && $0.isShown(for: family) }
        if !pages.isEmpty {
            if window.isCompact {
                if stage > 1 { Divider().padding(.vertical, 6) }
            } else {
                Text(SetupPage.stageNames[stage] ?? "").gcsCaption().padding(.horizontal, 8).padding(.top, 10)
            }
            ForEach(pages) { railRow($0) }
        }
    }

    private func railRow(_ item: SetupPage) -> some View {
        let selected = item == page
        return Button {
            selection = item
        } label: {
            HStack(spacing: 8) {
                Image(systemName: item.icon).frame(width: 24)
                if !window.isCompact {
                    Text(item.title).font(.system(size: 13, weight: selected ? .bold : .regular))
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundColor(selected ? theme.skyText : theme.text)
            .background(RoundedRectangle(cornerRadius: 9).fill(selected ? GCSAccent.sky.opacity(0.18) : Color.clear))
            .contentShape(Rectangle()) // BUG-042
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title) // BUG-035: never the symbol name
        .accessibilityIdentifier("setup.\(item.title)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: page

    private var detail: some View {
        VStack(alignment: .leading, spacing: 0) {
            resultStrip
            HStack(alignment: .firstTextBaseline) {
                Text(page.title).font(.system(size: 18, weight: .heavy))
                Spacer()
                Text(SetupPage.stageNames[page.stage] ?? "").gcsCaption()
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            if page.lockedWhileArmed && vehicle.armed {
                SetupArmedBanner()
            }
            pageArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bg)
    }

    @ViewBuilder
    private var resultStrip: some View {
        if let result = commands.lastResult {
            strip(result, symbol: commands.lastResultOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                  color: commands.lastResultOK ? theme.greenText : theme.amberText)
        }
        if page.writesParameters, let banner = params.banner {
            strip(banner, symbol: "slider.horizontal.3", color: theme.muted)
        }
    }

    private func strip(_ text: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
            Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundColor(color)
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(theme.card)
    }

    @ViewBuilder
    private var pageArea: some View {
        if page.needsVehicle && !commands.isAttached {
            connectCard
        } else {
            pageContent
                // New page or other vehicle: confirmations, captures and typed values start over.
                .id("\(page.rawValue)-\(vehicle.systemID.map { String($0) } ?? "none")")
                .gcsFormStyle()
                .environment(\.setupWriteLocked, page.lockedWhileArmed && vehicle.armed)
        }
    }

    private var connectCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "bolt.horizontal.circle").font(.system(size: 28)).foregroundColor(theme.skyText)
            Text("Connect a vehicle").font(.headline)
            Text("This page needs a connected vehicle.").font(.callout).foregroundColor(theme.muted)
        }
        .padding(24)
        .gcsCard()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var pageContent: some View {
        switch page.stage {
        case 1: preflightPage
        case 2: calibrationPage
        case 3: vehiclePage
        default: appPage
        }
    }

    @ViewBuilder
    private var preflightPage: some View {
        switch page {
        case .conditions: SetupFlightConditionsPage()
        case .easyconfig: EasyConfigPage()
        case .fence: FencePage()
        case .battery: BatteryPage()
        case .failsafe: ParamListPage(list: .failsafe(family))
        default: PrearmPage()
        }
    }

    @ViewBuilder
    private var calibrationPage: some View {
        switch page {
        case .alignment: AlignmentPage()
        case .accel: AccelCalPage()
        case .compass: CompassCalPage()
        case .radio: RadioCalPage()
        case .modes: FlightModesPage()
        case .motors: MotorTestPage()
        case .motordir: MotorDirectionPage()
        case .servo: ServoPage()
        case .othercal: OtherCalPage()
        default: ParamListPage(list: .serial)
        }
    }

    @ViewBuilder
    private var vehiclePage: some View {
        switch page {
        case .frame: FramePage()
        case .roversetup: RoverSetupPage()
        case .subsetup: SubSetupPage()
        case .tuning: ParamListPage(list: .tuning(family))
        case .rates: RatesPage()
        case .osd: OSDPage()
        case .vtx: VTXPage()
        case .gps: ParamListPage(list: .gps)
        case .compasscfg: ParamListPage(list: .compassConfig)
        case .rangefinder: ParamListPage(list: .rangefinder)
        case .airspeed: ParamListPage(list: .airspeed)
        default: ParamListPage(list: .opticalFlow)
        }
    }

    @ViewBuilder
    private var appPage: some View {
        switch page {
        case .logs: LogsPage()
        case .backups: BackupsPage()
        case .cli: FieldCLIPage()
        case .claude: ClaudeAccessPage()
        default: PlannerSettingsPage()
        }
    }
}
