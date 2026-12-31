// What Claude access may know about the app. The server sees only this protocol: every member returns a copy of state
// the app already holds. There is no way through it to send to the vehicle, change anything or start a transfer.
// All members are called on the main thread.

import Foundation
import MAVLinkKit

protocol ClaudeReadSource: AnyObject {
    /// JSON object: link, mode, position, battery and so on. Names carry their units.
    func claudeStatus() -> [String: Any]
    func claudeMessages() -> ClaudeMessageList
    func claudeParameters() -> ClaudeParameterList
    func claudeMission(_ type: MissionType) -> ClaudeMission
    func claudeHistory() -> ClaudeHistory
    /// The Markdown of the app's drone check report.
    func claudeCheckReport() -> String
}

struct ClaudeMessageList {
    struct Entry {
        var date: Date
        var severity: String
        var text: String
    }
    var vehicleConnected: Bool
    /// Newest first.
    var messages: [Entry]
}

struct ClaudeParameterList {
    var values: [String: ParamEntry]
    /// Only what the user has already downloaded in the app; often empty.
    var documentation: [String: ParamMeta]
    /// "none", "downloading", "complete" or "incomplete".
    var download: String
    var expected: Int?
    var fromConnectedVehicle: Bool
    var firmware: String?
}

struct ClaudeMission {
    struct Item {
        var command: String
        var item: MissionItem
    }
    var items: [Item]
    var knownToMatchVehicle: Bool
    var transferRunning: Bool
    var vehicleConnected: Bool
    var currentWaypoint: Int
}

struct ClaudeHistory {
    struct Series {
        var id: String
        var label: String
        var unit: String
        var times: [Date]
        var values: [Double]
    }
    var series: [Series]
    var windowSeconds: Double
    var paused: Bool
    var vehicleConnected: Bool
}
