// No-fly zone warnings (Plan banner, Fly banner and speech, "Fly here" check). Warnings only, nothing is blocked.
// Horizontal containment only; no text here ever says the airspace is clear.

import Combine
import Foundation
import MAVLinkKit
import SwiftUI

@MainActor
enum NFZChecks {
    static var index: AirspaceIndex { AirspaceService.shared.index }

    /// Asked before a flight command or mission write while the zones of the last session are still being read.
    static var stillLoading: String? {
        AirspaceService.shared.isRestoring
            ? "The saved no-fly zones are still loading, so nothing was checked. Wait a moment and try again." : nil
    }

    /// Confirmation text when the target, or the straight leg to it, touches a red zone.
    static func flyHereWarning(from: GeoPoint?, to target: GeoPoint) -> String? {
        var path: [AirspacePathPoint] = []
        if let from { path.append(AirspacePathPoint(point: from, item: 0)) }
        path.append(AirspacePathPoint(point: target, item: 1))
        let red = index.conflicts(path: path).filter { $0.zone.severity == .red }
        guard !red.isEmpty else { return nil }
        let atTarget = index.zonesContaining(target)
        let lines: [String] = red.prefix(4).map { c -> String in
            let what = atTarget.contains(c.zone) ? "Target is inside" : "The straight path crosses"
            let limits = AirspaceConflicts.limitsText(c.zone).map { ", \($0)" } ?? ""
            return "\(what) \(c.zone.name) (\(c.zone.category)\(limits))."
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Plan

struct NFZPlanWarning: Equatable {
    var message: String?
    var red = false
    var unchecked = false
    /// Zones were never loaded, so nothing was checked at all.
    var neverLoaded = false
    /// Mission rows to mark: item index -> in a red zone.
    var flagged: [Int: Bool] = [:]
    /// Text for the Write confirmation; nil without a red conflict.
    var redMessage: String?

    @MainActor
    static func evaluate(mission: [MissionItem], home: GeoPoint?) -> NFZPlanWarning {
        var out = NFZPlanWarning()
        let path = AirspaceConflicts.missionPath(items: mission, home: home)
        guard !path.isEmpty else { return out }
        let conflicts = NFZChecks.index.conflicts(path: path)
        out.message = AirspaceConflicts.missionSummary(conflicts)
        for c in conflicts {
            let isRed = c.zone.severity == .red
            if isRed { out.red = true }
            for i in c.items { out.flagged[i] = (out.flagged[i] ?? false) || isRed }
        }
        out.redMessage = AirspaceConflicts.missionSummary(conflicts.filter { $0.zone.severity == .red })
        let airspace = AirspaceService.shared
        if airspace.isInUse {
            out.unchecked = AirspaceConflicts.samples(along: path).contains { airspace.coverage(at: $0).unknownReason != nil }
        } else {
            out.neverLoaded = true
        }
        return out
    }
}

struct NFZPlanBanner: View {
    @Environment(\.gcsTheme) private var theme
    let warning: NFZPlanWarning

    var body: some View {
        if warning.message != nil || warning.unchecked {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .accessibilityHidden(true)
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("plan.nfzWarning")
            }
            .font(.system(size: 12, weight: .bold))
            .foregroundColor(warning.red ? theme.redText : theme.amberText)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: 360, alignment: .leading)
            .gcsPanel(radius: 12)
        } else if warning.neverLoaded {
            NFZQuietNote(text: "Airspace not checked: no zones loaded", identifier: "plan.nfzNotChecked")
        }
    }

    private var text: String {
        var lines: [String] = []
        if let m = warning.message { lines.append(m) }
        if warning.unchecked { lines.append("Airspace not fully checked for this mission") }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Fly

struct NFZFlyState: Equatable {
    var inside: String?
    var insideRed = false
    var ahead: String?
    /// The zone layer is in use, but not loaded or complete where the vehicle is.
    var unchecked = false
    /// The zone layer was never switched on, so nothing is checked at all.
    var neverLoaded = false
}

/// Small and grey: it informs, it does not warn.
private struct NFZQuietNote: View {
    @Environment(\.gcsTheme) private var theme
    let text: String
    let identifier: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(theme.muted)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .gcsPanel(radius: 10)
            .accessibilityIdentifier(identifier)
    }
}

/// Checks the live position at most once a second (and when zones change); publishes only changes (BUG-037).
@MainActor
final class NFZFlyMonitor: ObservableObject {
    static let shared = NFZFlyMonitor()

    @Published private(set) var state = NFZFlyState()

    private weak var vehicle: VehicleModel?
    private weak var speech: SpeechAlerts?
    private var presence = AirspacePresence()
    private var systemID: UInt8?
    private var subscriptions = Set<AnyCancellable>()

    private init() {}

    func start(vehicle: VehicleModel, speech: SpeechAlerts) {
        guard subscriptions.isEmpty else { return }
        self.vehicle = vehicle
        self.speech = speech
        Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in
                guard let monitor = self else { return }
                Task { @MainActor in monitor.evaluate() }
            }
            .store(in: &subscriptions)
        // @Published fires before the value changes: the Task runs after it.
        AirspaceService.shared.$version
            .sink { [weak self] _ in
                guard let monitor = self else { return }
                Task { @MainActor in monitor.evaluate() }
            }
            .store(in: &subscriptions)
        vehicle.$systemID
            .sink { [weak self] _ in
                guard let monitor = self else { return }
                Task { @MainActor in monitor.evaluate() }
            }
            .store(in: &subscriptions)
    }

    private func publish(_ new: NFZFlyState) {
        if state != new { state = new }
    }

    private func evaluate() {
        guard let v = vehicle, let id = v.systemID else {
            presence.reset()
            systemID = nil
            publish(NFZFlyState())
            return
        }
        if systemID != id {
            presence.reset()
            systemID = id
        }
        // A stale position says nothing new: keep what was last known, marked as such.
        guard v.heartbeatAlive, !v.positionStale, let p = v.position else {
            presence.positionLost()
            publish(lastKnown())
            return
        }
        let index = NFZChecks.index
        let canSpeak = speech.map { $0.enabled && !$0.muted } ?? false
        let announce = presence.update(inside: index.zonesContaining(p), now: Date(), canSpeak: canSpeak)
        let inside = presence.zones
        var new = NFZFlyState()
        if let first = inside.first {
            // Amber (MOA, alert, warning areas) is caution airspace, not a no-fly zone.
            let title = first.severity == .red ? "INSIDE NO-FLY ZONE: " : "Inside caution airspace: "
            new.inside = title + detail(first, of: inside.count)
            new.insideRed = first.severity == .red
        }
        if let hit = index.redZoneAhead(from: p, velocityNorth: v.velocityNorth, velocityEast: v.velocityEast) {
            let meters = max(10, (hit.meters / 10).rounded() * 10)
            var text = String(format: "Red zone ahead in %.0f m: ", meters) + describe(hit.zone)
            if let limits = AirspaceConflicts.limitsText(hit.zone) { text += ", \(limits)" }
            new.ahead = text
        }
        let airspace = AirspaceService.shared
        new.unchecked = airspace.isInUse && airspace.coverage(at: p).unknownReason != nil
        new.neverLoaded = !airspace.isInUse
        publish(new)

        if let zone = announce.first {
            speech?.say((zone.severity == .red ? "Inside no fly zone, " : "Inside caution airspace, ") + zone.name)
        }
    }

    private func lastKnown() -> NFZFlyState {
        var new = NFZFlyState()
        let inside = presence.zones
        if let first = inside.first {
            let kind = first.severity == .red ? "no-fly zone " : "caution airspace "
            new.inside = "Last known position was inside " + kind + detail(first, of: inside.count)
            new.insideRed = first.severity == .red
        }
        new.neverLoaded = !AirspaceService.shared.isInUse
        return new
    }

    private func detail(_ z: AirspaceZone, of count: Int) -> String {
        var text = describe(z)
        if let limits = AirspaceConflicts.limitsText(z) { text += ", \(limits)" }
        if count > 1 { text += " (+\(count - 1) more)" }
        return text
    }

    private func describe(_ z: AirspaceZone) -> String { "\(z.name) (\(z.category))" }
}

/// Leaf view, so only it redraws when the warning changes.
struct NFZFlyBanner: View {
    @Environment(\.gcsTheme) private var theme
    @ObservedObject private var monitor = NFZFlyMonitor.shared

    var body: some View {
        // No empty container when there is nothing to say: it would still take the parent's spacing.
        if monitor.state != NFZFlyState() {
            VStack(spacing: 8) {
                if let t = monitor.state.inside {
                    banner(t, color: monitor.state.insideRed ? theme.redText : theme.amberText, strong: true,
                           identifier: "fly.nfzWarning")
                }
                if let t = monitor.state.ahead {
                    banner(t, color: theme.amberText, strong: false, identifier: "fly.nfzAhead")
                }
                if monitor.state.unchecked {
                    NFZQuietNote(text: "Airspace not fully checked at the vehicle", identifier: "fly.nfzNotChecked")
                }
                if monitor.state.neverLoaded {
                    NFZQuietNote(text: "Airspace not checked: no zones loaded", identifier: "fly.nfzNotLoaded")
                }
            }
        }
    }

    private func banner(_ text: String, color: Color, strong: Bool, identifier: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier)
        }
        .font(.system(size: 12, weight: strong ? .heavy : .semibold))
        .foregroundColor(color)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .gcsPanel(radius: 12)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(color, lineWidth: strong ? 2 : 1))
    }
}
