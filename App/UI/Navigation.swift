// gui.md §2: tiny shared navigation request (top bar -> Setup page). Local UI state only.

import Combine
import Foundation

final class AppNavigation: ObservableObject {
    static let shared = AppNavigation()
    /// Raw name of the SetupPage to open ("prearm" = SetupPage.prearm). The consumer sets it back to nil after use.
    /// It is sticky, so SetupView sees it even when it is created after the request was made.
    @Published var requestedSetupPage: String?
    private init() {}
}
