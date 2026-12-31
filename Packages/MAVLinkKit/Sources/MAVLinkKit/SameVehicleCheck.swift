// Written for Possum Pilot (no third-party source): whether two links lead to the same vehicle.

import Foundation

/// Two vehicles with factory settings share system ID 1 and the type, so those say nothing. Compares the board's unique
/// ID (AUTOPILOT_VERSION) and, while one of them is unknown, the armed state and mode in the heartbeats. Pure logic.
public struct SameVehicleCheck {
    public enum Verdict: Equatable { case unknown, same, different }

    /// Both links have to disagree for this long: a mode change reaches a slow link seconds later.
    public static let disagreeFor: TimeInterval = 5
    /// Heartbeats older than this are not compared.
    public static let freshFor: TimeInterval = 3

    private struct Status {
        var armed: Bool
        var mode: UInt32
        var at: TimeInterval
    }

    private var main: Status?
    private var backup: Status?
    private var mainID: [UInt8]?
    private var backupID: [UInt8]?
    private var disagreeSince: TimeInterval?
    private var disagree = false

    public init() {}

    public func hasBoardID(_ link: LinkFailover.Link) -> Bool {
        (link == .main ? mainID : backupID) != nil
    }

    /// `uid2` when the board fills it, else the older `uid`. All zero = the board has none.
    public mutating func noteBoardID(_ link: LinkFailover.Link, _ version: MAV.AutopilotVersion) {
        var id = version.uid2
        if !id.contains(where: { $0 != 0 }) {
            guard version.uid != 0 else { return }
            id = withUnsafeBytes(of: version.uid.littleEndian) { Array($0) }
        }
        if link == .main { mainID = id } else { backupID = id }
    }

    public mutating func noteHeartbeat(_ link: LinkFailover.Link, armed: Bool, mode: UInt32, now: TimeInterval) {
        let status = Status(armed: armed, mode: mode, at: now)
        if link == .main { main = status } else { backup = status }
        guard let a = main, let b = backup, now - a.at <= Self.freshFor, now - b.at <= Self.freshFor else {
            disagreeSince = nil // one link alone proves nothing new
            return
        }
        if a.armed == b.armed && a.mode == b.mode {
            disagreeSince = nil
            disagree = false
        } else if let since = disagreeSince {
            if now - since >= Self.disagreeFor { disagree = true }
        } else {
            disagreeSince = now
        }
    }

    /// `.different` is certain only with both IDs; the heartbeats alone can mislead.
    public var knowsBothIDs: Bool { mainID != nil && backupID != nil }

    public var verdict: Verdict {
        if let a = mainID, let b = backupID { return a == b ? .same : .different }
        return disagree ? .different : .unknown
    }
}
