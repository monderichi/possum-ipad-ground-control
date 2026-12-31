// Written for Possum Pilot (no third-party source): which of two links to the same vehicle carries the traffic.

import Foundation

/// Decides between a main link (4G) and a backup link (ExpressLRS) that are both connected. Pure logic: the caller
/// reports the vehicle's heartbeats per link and supplies the time.
public struct LinkFailover {
    public enum Link: Equatable { case main, backup }

    public enum Reason: Equatable {
        /// No heartbeat on the main link.
        case mainSilent
        /// Telemetry arrives on the main link, but the vehicle does not answer commands sent over it.
        case commandsUnanswered
        /// The backup went silent while the main link works.
        case backupSilent
        /// The main link has been steady long enough.
        case mainBack
        /// The backup turned out to lead to another vehicle.
        case backupIsOtherVehicle
    }

    public struct Config {
        /// The main link counts as lost after this long without a heartbeat (they come once a second).
        public var silentAfter: TimeInterval = 4
        /// The same, before the first heartbeat after connecting.
        public var connectGrace: TimeInterval = 10
        /// A link is usable while its last heartbeat is at most this old.
        public var freshFor: TimeInterval = 3
        /// The main link has to be steady for this long before it is used again.
        public var steadyFor: TimeInterval = 10
        /// After unanswered commands the backup stays in use at least this long; doubled every time, up to `maxHold`.
        public var commandHold: TimeInterval = 30
        public var maxHold: TimeInterval = 240

        public init() {}
    }

    public let config: Config
    public private(set) var active: Link = .main
    /// Set by the caller: the backup leads to another vehicle and must not be used.
    public var backupBlocked = false

    private var startedAt: TimeInterval
    private var mainHeard: TimeInterval?
    private var mainSteadySince: TimeInterval?
    private var backupHeard: TimeInterval?
    private var holdUntil: TimeInterval = -.infinity
    private var commandFailures = 0

    public init(now: TimeInterval, config: Config = Config()) {
        startedAt = now
        self.config = config
    }

    /// The app was suspended: silence during that time says nothing about the links. The one in use stays in use.
    public mutating func resume(now: TimeInterval) {
        startedAt = now
        mainHeard = nil
        mainSteadySince = nil
        backupHeard = nil
    }

    public mutating func noteHeartbeat(_ link: Link, now: TimeInterval) {
        switch link {
        case .main:
            if !isUsable(.main, now: now) { mainSteadySince = now }
            mainHeard = now
        case .backup:
            backupHeard = now
        }
    }

    public func isUsable(_ link: Link, now: TimeInterval) -> Bool {
        !(link == .backup && backupBlocked) && isHeard(link, now: now)
    }

    /// The vehicle's heartbeats arrive, whether the link may be used or not.
    public func isHeard(_ link: Link, now: TimeInterval) -> Bool {
        guard let heard = link == .main ? mainHeard : backupHeard else { return false }
        return now - heard <= config.freshFor
    }

    /// Commands sent over the main link stay without an answer. Returns the reason when the caller has to switch.
    public mutating func commandUnanswered(now: TimeInterval) -> Reason? {
        guard active == .main, isUsable(.backup, now: now) else { return nil }
        active = .backup
        holdUntil = now + min(config.maxHold, config.commandHold * pow(2, Double(commandFailures)))
        commandFailures = min(commandFailures + 1, 8)
        return .commandsUnanswered
    }

    /// Call a few times a second. `busy` (a command or a mission transfer is under way) only delays the way back.
    public mutating func evaluate(now: TimeInterval, busy: Bool) -> Reason? {
        switch active {
        case .main:
            let silent = mainHeard.map { now - $0 > config.silentAfter } ?? (now - startedAt > config.connectGrace)
            guard silent, isUsable(.backup, now: now) else { return nil }
            active = .backup
            return .mainSilent
        case .backup:
            if backupBlocked { // also without a working main link: no vehicle is better than the wrong one
                active = .main
                return .backupIsOtherVehicle
            }
            guard isUsable(.main, now: now) else { return nil }
            let backupSilent = backupHeard.map { now - $0 > config.silentAfter } ?? (now - startedAt > config.silentAfter)
            if backupSilent {
                active = .main
                return .backupSilent
            }
            // Heartbeats have to span the whole time: seconds after the last one do not count as steady.
            guard !busy, now >= holdUntil, let since = mainSteadySince, let heard = mainHeard,
                  heard - since >= config.steadyFor else { return nil }
            active = .main
            return .mainBack
        }
    }
}
