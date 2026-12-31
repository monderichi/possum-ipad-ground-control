import SwiftUI

@main
struct PossumPilotApp: App {
    /// BUG-040: `@State`, not `@StateObject`: nothing here may watch the link. Its byte counters change every second, and each
    /// time the whole app would get its shared objects again, which refreshes every open menu.
    @State private var link = LinkManager()
    /// The switch of the read-only MCP server (Setup › Claude access). Off at every launch.
    @State private var claudeAccess = ClaudeAccessController()

    init() {
        FlightConditionsService.shared.mayLookUp = { await LookupConsent.shared.ask() }
        _ = DocumentsStore.shared // create Documents/logs, params, missions, tiles on first launch
    }

    var body: some Scene {
        WindowGroup {
            RootView(link: link)
                .environmentObject(link)
                .environmentObject(link.vehicle)
                .environmentObject(link.vehicle.fast) // BUG-037 (round 3): high-rate telemetry
                .environmentObject(link.params)
                .environmentObject(link.commands)
                .environmentObject(link.mission)
                .environmentObject(link.calibration)
                .environmentObject(link.replay)
                .environmentObject(link.speech)
                .environmentObject(link.logs)
                .environmentObject(link.history)
                .environmentObject(link.inspector)
                .environmentObject(link.manual)
                .environmentObject(claudeAccess)
                .onAppear { claudeAccess.attach(link) }
        }
    }
}
