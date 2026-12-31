// Clean-room reimplementation from docs/cleanroom/App-ReplayTransport.md and public sources (mavlink.io "MAVLink Log Format" for .tlog, Apple Dispatch DispatchSourceTimer docs, Foundation security-scoped resource docs); see docs/CLEANROOM_LOG.md

import Combine
import Foundation
import MAVLinkKit

/// UI-facing state of a replay. Published properties are written on the main queue only.
final class ReplayController: ObservableObject {
    @Published private(set) var fileName: String = ""
    @Published private(set) var loaded: Bool = false
    @Published private(set) var playing: Bool = false
    @Published var speed: Double = 1 {
        didSet {
            transport?.setSpeed(speed)
        }
    }
    @Published private(set) var position: Double = 0
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var packetCount: Int = 0

    fileprivate weak var transport: ReplayTransport?

    func playPause() {
        transport?.setPlaying(!playing)
    }

    func seek(to fraction: Double) {
        transport?.seek(fraction)
    }

    fileprivate func reset() {
        fileName = ""
        loaded = false
        playing = false
        position = 0
        elapsed = 0
        duration = 0
        packetCount = 0
    }

    fileprivate func update(playing newPlaying: Bool, elapsed newElapsed: TimeInterval, duration newDuration: TimeInterval) {
        let d = (newDuration.isFinite && newDuration > 0) ? newDuration : 0
        var e = newElapsed.isFinite ? newElapsed : 0
        if e < 0 { e = 0 }
        if d > 0 && e > d { e = d }
        let p: Double = d > 0 ? min(e / d, 1) : 0
        if playing != newPlaying { playing = newPlaying }
        if elapsed != e { elapsed = e }
        if duration != d { duration = d }
        if position != p { position = p }
    }

    fileprivate func didLoad(name: String, packets: Int, duration newDuration: TimeInterval) {
        fileName = name
        packetCount = packets
        duration = (newDuration.isFinite && newDuration > 0) ? newDuration : 0
        elapsed = 0
        position = 0
        loaded = true
    }
}

/// Plays a recorded .tlog through the same path as a live link. It never transmits anything.
final class ReplayTransport: MAVTransport {
    var onReceive: ((Data) -> Void)?
    var onStateChange: ((LinkState) -> Void)?
    /// Invoked on the main queue after a backwards seek or a loop restart.
    var onSeekBack: (() -> Void)?
    var loops: Bool = false
    let url: URL
    let controller: ReplayController

    private struct Entry {
        let offset: TimeInterval
        let raw: [UInt8]
    }

    private static let tickInterval: TimeInterval = 0.02
    private static let publishInterval: TimeInterval = 0.25
    private static let maxRecordsPerTick = 2000

    private let queue = DispatchQueue(label: "link.replay")
    // Everything below is touched on `queue` only.
    private var entries: [Entry] = []
    private var index = 0
    private var clock: TimeInterval = 0
    private var duration: TimeInterval = 0
    private var speed: Double = 1
    private var playing = false
    private var closed = false
    private var timer: DispatchSourceTimer?
    private var lastTick: TimeInterval = 0
    private var lastPublish: TimeInterval = 0

    init(url: URL, controller: ReplayController) {
        self.url = url
        self.controller = controller
        controller.transport = self
    }

    func open() {
        let name = url.lastPathComponent
        onStateChange?(.connecting("Loading \(name)"))
        queue.async { [weak self] in
            self?.load(name: name)
        }
    }

    func close() {
        // Review CR-APP-1 R1: capture self strongly, so the socket is cancelled even when the caller drops its last
        // reference right after close() (LinkManager.disconnect does exactly that).
        queue.async {
            self.closed = true
            self.timer?.cancel()
            self.timer = nil
            self.playing = false
            self.entries = []
            self.index = 0
        }
    }

    func send(_ data: Data) {
        // Nothing is ever transmitted from a replay.
    }

    func setSpeed(_ s: Double) {
        queue.async { [weak self] in
            guard let self = self else { return }
            let v = s.isFinite ? s : 1
            self.speed = max(0.1, v)
        }
    }

    func setPlaying(_ on: Bool) {
        queue.async { [weak self] in
            guard let self = self, !self.closed else { return }
            self.playing = on
            self.lastTick = ProcessInfo.processInfo.systemUptime
            self.publish(force: true)
        }
    }

    func seek(_ fraction: Double) {
        queue.async { [weak self] in
            guard let self = self, !self.closed, !self.entries.isEmpty else { return }
            var f = fraction.isFinite ? fraction : 0
            if f < 0 { f = 0 }
            if f > 1 { f = 1 }
            let target = f * self.duration
            // First record at or after the target.
            var lo = 0
            var hi = self.entries.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if self.entries[mid].offset < target {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            }
            let backwards = target < self.clock
            self.index = lo
            self.clock = target
            self.lastTick = ProcessInfo.processInfo.systemUptime
            if backwards {
                self.notifySeekBack()
            }
            self.publish(force: true)
        }
    }

    // MARK: private (on `queue`)

    private func load(name: String) {
        if closed { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        let ctl = controller
        DispatchQueue.main.async {
            ctl.reset()
        }
        var loadedEntries: [Entry] = []
        do {
            let reader = try TLogReader(url: url)
            var first: Date?
            var previous: TimeInterval = 0
            for record in reader {
                if first == nil { first = record.date }
                var offset = record.date.timeIntervalSince(first ?? record.date)
                if !offset.isFinite { offset = previous }
                if offset < previous { offset = previous }
                previous = offset
                loadedEntries.append(Entry(offset: offset, raw: record.packet.raw))
            }
        } catch {
            onStateChange?(.failed("Couldn't read log: \(error.localizedDescription)"))
            return
        }
        if loadedEntries.isEmpty {
            onStateChange?(.failed("No MAVLink packets in \(name)"))
            return
        }
        var total = (loadedEntries.last?.offset ?? 0) - (loadedEntries.first?.offset ?? 0)
        if !total.isFinite || total < 0 { total = 0 }
        entries = loadedEntries
        index = 0
        clock = 0
        duration = total
        let count = loadedEntries.count
        let finalDuration = total
        DispatchQueue.main.async { [weak self] in
            ctl.didLoad(name: name, packets: count, duration: finalDuration)
            self?.queue.async { [weak self] in
                self?.beginPlayback(name: name)
            }
        }
    }

    private func beginPlayback(name: String) {
        guard !closed else { return }
        onStateChange?(.open("Replaying \(name)"))
        lastTick = ProcessInfo.processInfo.systemUptime
        lastPublish = 0
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + ReplayTransport.tickInterval, repeating: ReplayTransport.tickInterval)
        t.setEventHandler { [weak self] in
            self?.tick()
        }
        timer = t
        t.resume()
        playing = true
        publish(force: true)
    }

    private func tick() {
        if closed { return }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = max(0, now - lastTick)
        lastTick = now
        if playing {
            clock += dt * speed
            var out = Data()
            var n = 0
            while index < entries.count && entries[index].offset <= clock && n < ReplayTransport.maxRecordsPerTick {
                out.append(contentsOf: entries[index].raw)
                index += 1
                n += 1
            }
            if !out.isEmpty {
                onReceive?(out)
            }
            if index >= entries.count {
                if loops {
                    index = 0
                    clock = 0
                    notifySeekBack()
                } else {
                    playing = false
                    clock = duration
                }
                publish(force: true)
                return
            }
        }
        publish(force: false)
    }

    private func notifySeekBack() {
        DispatchQueue.main.async { [weak self] in
            self?.onSeekBack?()
        }
    }

    private func publish(force: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        if !force && now - lastPublish < ReplayTransport.publishInterval { return }
        lastPublish = now
        let ctl = controller
        let p = playing
        let e = clock
        let d = duration
        DispatchQueue.main.async {
            ctl.update(playing: p, elapsed: e, duration: d)
        }
    }
}
