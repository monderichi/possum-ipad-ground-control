// Design source: gui.md §1.3 (Novice / Pro pilot level) and §3.6 (beginner safety cap).
// A local, per-iPad UI preference. Nothing here is sent to the vehicle.

import Combine
import Foundation

/// The pilot level and the novice safety cap, shared by the top bar, the Fly overlays, Setup and Params.
/// Use it as `@ObservedObject private var pilot = PilotSettings.shared` (no environment injection needed).
final class PilotSettings: ObservableObject {
    static let shared = PilotSettings()

    /// Novice mode: same Fly layout, but raw Params are locked behind a shield, the guided coach bar is shown,
    /// and (with `beginnerCap`) speed/altitude setpoints are capped. Default is Pro, so existing users see no change.
    @Published var novice: Bool {
        didSet { UserDefaults.standard.set(novice, forKey: Self.noviceKey) }
    }
    /// Beginner cap (gui.md §3.6): Copter target altitude ≤ 30 m and speed ≤ 5 m/s; takeoff presets 3 / 5 / 10 m.
    /// Only applies while `novice` is on.
    @Published var beginnerCap: Bool {
        didSet { UserDefaults.standard.set(beginnerCap, forKey: Self.capKey) }
    }

    static let capAltitude = 30.0   // m
    static let capSpeed = 5.0       // m/s
    static let capTakeoffPresets: [Double] = [3, 5, 10]

    /// True when the beginner cap limits setpoints right now.
    var capActive: Bool { novice && beginnerCap }

    private static let noviceKey = "pilot.novice"
    private static let capKey = "pilot.beginnerCap"

    private init() {
        let d = UserDefaults.standard
        // AR-09: new installs of a release build start in Novice (beginner cap on); debug builds and existing users who
        // already chose keep their setting (UI tests expect Pro by default).
        #if DEBUG
        let firstRunDefault = false
        #else
        let firstRunDefault = true
        #endif
        novice = d.object(forKey: Self.noviceKey) == nil ? firstRunDefault : d.bool(forKey: Self.noviceKey)
        beginnerCap = d.object(forKey: Self.capKey) == nil ? true : d.bool(forKey: Self.capKey)
    }
}
