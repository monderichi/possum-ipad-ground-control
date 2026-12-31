// Clean-room reimplementation from docs/cleanroom/App-MessageInspector.md and public sources (Foundation Timer / RunLoop docs, Combine ObservableObject); see docs/CLEANROOM_LOG.md

import Foundation
import Combine
import MAVLinkKit

struct InspectorEntry: Identifiable {
    let sysID: UInt8
    let compID: UInt8
    let msgID: UInt32
    let name: String
    var count: Int = 0
    var rate: Double = 0
    var lastPacket: MAVLinkPacket? = nil
    var lastDate: Date = Date.distantPast

    var id: String { return "\(sysID)/\(compID)/\(msgID)" }
    var source: String { return "\(sysID)/\(compID)" }
}

final class MessageInspector: ObservableObject {
    @Published private(set) var entries: [InspectorEntry] = []
    static let window: TimeInterval = 5

    private struct Key: Hashable {
        let sys: UInt8
        let comp: UInt8
        let msg: UInt32
    }

    private struct RateSample {
        let time: Date
        let count: Int
    }

    private var table: [Key: InspectorEntry] = [:]
    private var samples: [Key: [RateSample]] = [:]
    private var dirty: Bool = false
    private var timer: Timer?

    init() {
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.fire()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    deinit {
        timer?.invalidate()
    }

    func record(_ p: MAVLinkPacket) {
        let key = Key(sys: p.systemID, comp: p.componentID, msg: p.messageID)
        var entry = table[key] ?? InspectorEntry(sysID: p.systemID, compID: p.componentID, msgID: p.messageID, name: p.name)
        entry.count += 1
        entry.lastPacket = p
        entry.lastDate = Date()
        table[key] = entry
        dirty = true
    }

    func clear() {
        table.removeAll()
        samples.removeAll()
        dirty = false
        entries = []
    }

    private func fire() {
        let now = Date()
        let cutoff = now.addingTimeInterval(-MessageInspector.window)
        var rateChanged = false
        var anyActive = false
        for key in Array(table.keys) {
            guard var entry = table[key] else { continue }
            var list = samples[key] ?? []
            list.append(RateSample(time: now, count: entry.count))
            var drop = 0
            while drop < list.count && list[drop].time < cutoff { drop += 1 }
            if drop > 0 { list.removeFirst(drop) }
            samples[key] = list

            var newRate: Double = 0
            if list.count >= 2, let oldest = list.first, let newest = list.last {
                let dt = newest.time.timeIntervalSince(oldest.time)
                if dt > 0 {
                    newRate = Double(newest.count - oldest.count) / max(dt, 1)
                }
            }
            if newRate < 0.01 { newRate = 0 }
            if newRate != entry.rate {
                rateChanged = true
                entry.rate = newRate
                table[key] = entry
            }
            if newRate != 0 { anyActive = true }
        }
        if dirty || rateChanged || anyActive {
            publish()
        }
    }

    private func publish() {
        var list = Array(table.values)
        list.sort { (a: InspectorEntry, b: InspectorEntry) -> Bool in
            if a.sysID != b.sysID { return a.sysID < b.sysID }
            if a.compID != b.compID { return a.compID < b.compID }
            return a.msgID < b.msgID
        }
        entries = list
        dirty = false
    }
}
