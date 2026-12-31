import Foundation

/// AR-15 / FA-05 (App Review 2.5.x, no hidden features): UI-automation launch arguments (`-MPScreen`, `-MPTab`,
/// `-MPSetupPage`, `-MPReadMission`, `-MPOpenLogReview`, `-MPShowDiagnostics`, `-MPShowInspector`, …) are read only in
/// debug builds. In a release build every hook reads as absent.
enum LaunchHook {
    static func string(_ key: String) -> String? {
        #if DEBUG
        return UserDefaults.standard.string(forKey: key)
        #else
        return nil
        #endif
    }

    static func bool(_ key: String) -> Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: key)
        #else
        return false
        #endif
    }
}
