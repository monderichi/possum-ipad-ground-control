// Clean-room reimplementation from docs/cleanroom/App-SpeechAlerts.md and public sources (Apple AVFoundation AVSpeechSynthesizer / AVSpeechUtterance docs, Combine publisher docs, MAV_SEVERITY in common.xml); see docs/CLEANROOM_LOG.md

import Foundation
import Combine
import AVFoundation
import MAVLinkKit

final class SpeechAlerts: ObservableObject {
    private static let enabledKey = "speech.enabled"

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: SpeechAlerts.enabledKey)
            if !enabled {
                synthesizer?.stopSpeaking(at: .immediate)
            }
        }
    }
    var muted: Bool = false

    private var synthesizer: AVSpeechSynthesizer?
    private var lastSpoken: [String: Date] = [:]
    private var linkSuppressedUntil: Date = Date.distantPast
    private var lastBatterySpoken: Date = Date.distantPast
    private var lastNewestMessageID: UUID?
    private var cancellables = Set<AnyCancellable>()

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: SpeechAlerts.enabledKey) == nil {
            self.enabled = true
        } else {
            self.enabled = defaults.bool(forKey: SpeechAlerts.enabledKey)
        }
    }

    func suppressLinkAlerts(for seconds: TimeInterval) {
        linkSuppressedUntil = Date().addingTimeInterval(seconds)
    }

    func say(_ text: String, minInterval: TimeInterval = 2) {
        if !enabled || muted { return }
        let now = Date()
        if let last = lastSpoken[text], now.timeIntervalSince(last) < minInterval { return }
        lastSpoken[text] = now
        if synthesizer == nil { synthesizer = AVSpeechSynthesizer() }
        let spoken = text.replacingOccurrences(of: "_", with: " ")
        let utterance = AVSpeechUtterance(string: spoken)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        synthesizer?.speak(utterance)
    }

    func observe(_ v: VehicleModel) {
        cancellables.removeAll()
        lastNewestMessageID = v.messages.first?.id

        v.$customMode
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self, weak v] _ in
                DispatchQueue.main.async {
                    guard let self = self, let v = v else { return }
                    if !v.heartbeatAlive { return }
                    self.say("Mode \(v.modeName)")
                }
            }
            .store(in: &cancellables)

        v.$armed
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self, weak v] isArmed in
                guard let self = self, let v = v else { return }
                if !v.heartbeatAlive { return }
                self.say(isArmed ? "Armed" : "Disarmed")
            }
            .store(in: &cancellables)

        v.$heartbeatAlive
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] alive in
                guard let self = self else { return }
                if Date() < self.linkSuppressedUntil { return }
                self.say(alive ? "Link restored" : "Telemetry lost")
            }
            .store(in: &cancellables)

        v.$messages
            .sink { [weak self] array in
                self?.handleMessages(array)
            }
            .store(in: &cancellables)

        v.$leakDetected
            .removeDuplicates()
            .sink { [weak self] leaking in
                if leaking { self?.say("Leak detected", minInterval: 20) }
            }
            .store(in: &cancellables)

        v.$batteryRemaining
            .removeDuplicates()
            .sink { [weak self] percent in
                guard let self = self else { return }
                if percent < 0 || percent > 20 { return }
                let now = Date()
                if now.timeIntervalSince(self.lastBatterySpoken) < 60 { return }
                self.lastBatterySpoken = now
                self.say("Battery \(percent) percent", minInterval: 0)
            }
            .store(in: &cancellables)
    }

    private func handleMessages(_ array: [StatusMessage]) {
        guard let newest = array.first else { return }
        var fresh: [StatusMessage] = []
        if let known = lastNewestMessageID, let index = array.firstIndex(where: { $0.id == known }) {
            fresh = Array(array[0..<index])
        } else {
            fresh = array
        }
        lastNewestMessageID = newest.id
        var important: [StatusMessage] = []
        for m in fresh {
            if m.severity.rawValue <= 4 { important.append(m) }
        }
        let newestThree = Array(important.prefix(3))
        for m in newestThree.reversed() {
            say(m.text, minInterval: 60)
        }
    }
}
