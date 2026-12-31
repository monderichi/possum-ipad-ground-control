// Clean-room reimplementation from docs/cleanroom/App-PlannerSettings.md and public sources (Foundation UserDefaults and String(format:) docs, UIKit UIApplication.isIdleTimerDisabled, Combine ObservableObject); see docs/CLEANROOM_LOG.md

import Foundation
import Combine
import UIKit

final class PlannerSettings: ObservableObject {
    static let shared = PlannerSettings()

    enum DistanceUnit: String, CaseIterable, Identifiable {
        case metric = "Metric (m, km)"
        case imperial = "Imperial (ft, mi)"
        var id: String { return rawValue }
    }

    enum SpeedUnit: String, CaseIterable, Identifiable {
        case mps = "m/s"
        case kmh = "km/h"
        case mph = "mph"
        case knots = "knots"
        var id: String { return rawValue }
    }

    enum AltitudeUnit: String, CaseIterable, Identifiable {
        case metres = "Metres"
        case feet = "Feet"
        var id: String { return rawValue }
    }

    private static let distanceKey = "planner.distanceUnit"
    private static let speedKey = "planner.speedUnit"
    private static let altitudeKey = "planner.altitudeUnit"
    private static let speechKey = "speech.enabled"
    private static let keepAwakeKey = "planner.keepAwake"
    private static let feetPerMetre = 3.280839895

    @Published var distanceUnit: DistanceUnit {
        didSet { UserDefaults.standard.set(distanceUnit.rawValue, forKey: PlannerSettings.distanceKey) }
    }
    @Published var speedUnit: SpeedUnit {
        didSet { UserDefaults.standard.set(speedUnit.rawValue, forKey: PlannerSettings.speedKey) }
    }
    @Published var altitudeUnit: AltitudeUnit {
        didSet { UserDefaults.standard.set(altitudeUnit.rawValue, forKey: PlannerSettings.altitudeKey) }
    }
    @Published var speechEnabled: Bool {
        didSet { UserDefaults.standard.set(speechEnabled, forKey: PlannerSettings.speechKey) }
    }
    @Published var keepScreenAwake: Bool {
        didSet {
            UserDefaults.standard.set(keepScreenAwake, forKey: PlannerSettings.keepAwakeKey)
            applyIdleTimer()
        }
    }
    private(set) var connected: Bool = false

    private init() {
        let defaults = UserDefaults.standard
        let dRaw = defaults.string(forKey: PlannerSettings.distanceKey) ?? ""
        self.distanceUnit = DistanceUnit(rawValue: dRaw) ?? .metric
        let sRaw = defaults.string(forKey: PlannerSettings.speedKey) ?? ""
        self.speedUnit = SpeedUnit(rawValue: sRaw) ?? .mps
        let aRaw = defaults.string(forKey: PlannerSettings.altitudeKey) ?? ""
        self.altitudeUnit = AltitudeUnit(rawValue: aRaw) ?? .metres
        if defaults.object(forKey: PlannerSettings.speechKey) == nil {
            self.speechEnabled = true
        } else {
            self.speechEnabled = defaults.bool(forKey: PlannerSettings.speechKey)
        }
        if defaults.object(forKey: PlannerSettings.keepAwakeKey) == nil {
            self.keepScreenAwake = false
        } else {
            self.keepScreenAwake = defaults.bool(forKey: PlannerSettings.keepAwakeKey)
        }
    }

    func setConnected(_ value: Bool) {
        connected = value
        applyIdleTimer()
    }

    private func applyIdleTimer() {
        let disabled = keepScreenAwake && connected
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = disabled
        }
    }

    func distance(_ metres: Double) -> String {
        switch distanceUnit {
        case .metric:
            if abs(metres) >= 1000 { return String(format: "%.2f km", metres / 1000) }
            return String(format: "%.0f m", metres)
        case .imperial:
            let feet = metres * PlannerSettings.feetPerMetre
            if abs(feet) >= 5280 { return String(format: "%.2f mi", feet / 5280) }
            return String(format: "%.0f ft", feet)
        }
    }

    func speed(_ mps: Double) -> String {
        switch speedUnit {
        case .mps: return String(format: "%.1f m/s", mps)
        case .kmh: return String(format: "%.0f km/h", mps * 3.6)
        case .mph: return String(format: "%.0f mph", mps * 2.236936292)
        case .knots: return String(format: "%.0f kt", mps * 1.943844492)
        }
    }

    func altitude(_ m: Double) -> String {
        switch altitudeUnit {
        case .metres: return String(format: "%.0f m", m)
        case .feet: return String(format: "%.0f ft", m * PlannerSettings.feetPerMetre)
        }
    }
}
