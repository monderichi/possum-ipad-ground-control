// App-side wrapper around MAVLinkKit.ParameterSession: owns the session for the current vehicle,
// throttles SwiftUI updates during download, queues bulk writes (loading a .param file) so a
// narrow link isn't flooded, and saves/loads .param files in Documents/params.

import Foundation
import MAVLinkKit

final class ParameterStore: ObservableObject {
    @Published private(set) var params: [String: ParamEntry] = [:]
    @Published private(set) var downloadState: ParameterSession.DownloadState = .idle
    @Published private(set) var pendingNames: Set<String> = []
    @Published private(set) var queuedWrites = 0
    @Published private(set) var metadata: [String: ParamMeta] = [:]
    @Published private(set) var firmware: String?
    /// A reboot-required parameter was written since the last reboot.
    @Published private(set) var rebootNeeded = false
    /// Latest result line, shown as a banner in the parameter screen.
    @Published var banner: String?

    var send: ((MAVLinkMessage) -> Void)?
    /// P-11: ParameterStore refuses writes while this returns true (ArduPilot accepts PARAM_SET while armed, so a
    /// confirm dialog opened before arming could otherwise still write). LinkManager wires it to `vehicle.armed`.
    var isArmed: () -> Bool = { false }
    /// False while the vehicle is not heard: a failed download waits for it, then goes on by itself.
    var isHeard: () -> Bool = { true }
    private var failedAt: TimeInterval?
    private var resumes = 0
    private static let maxResumes = 3
    /// P-11: no exemptions. The Fly overlay's "Save as CRUISE_SPEED" is already disabled while armed (a stored parameter
    /// changes later behaviour); a caller that must write in flight passes `allowArmed: true` explicitly.
    static let armedWritable: Set<String> = []

    private var session: ParameterSession?
    private var dirty = false
    private var writeQueue: [(name: String, value: Float, allowArmed: Bool)] = [] // NT-01: per-write armed permission
    private var maxInFlight = 10
    private var failures: [String] = []

    var isAttached: Bool { session != nil }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var docsObserver: NSObjectProtocol?

    init() {
        // LIC-03: descriptions arrive later (downloaded on request); pick them up for the connected firmware.
        docsObserver = NotificationCenter.default.addObserver(forName: ParamMetadataRepository.didChange, object: nil,
                                                              queue: .main) { [weak self] note in
            guard let self, let fw = note.object as? String, fw == self.firmware else { return }
            self.reloadMetadata()
        }
    }

    deinit {
        if let docsObserver { NotificationCenter.default.removeObserver(docsObserver) }
    }

    /// Reloads the downloaded parameter descriptions for the connected firmware (empty when none were downloaded).
    func reloadMetadata() {
        let fw = firmware
        DispatchQueue.global(qos: .userInitiated).async {
            let meta = fw.map { ParamMetadataRepository.load(firmware: $0) } ?? [:]
            DispatchQueue.main.async { if self.firmware == fw { self.metadata = meta } }
        }
    }

    // MARK: lifecycle

    func attach(systemID: UInt8, componentID: UInt8, vehicleType: UInt8, narrowLink: Bool) {
        session = ParameterSession(targetSystem: systemID, targetComponent: componentID,
                                   config: narrowLink ? .narrowLink : ParameterSession.Config())
        maxInFlight = narrowLink ? 3 : 10
        params = [:]
        pendingNames = []
        writeQueue = []
        queuedWrites = 0
        rebootNeeded = false
        firmware = ParamMetadataRepository.firmwareName(vehicleType: vehicleType)
        reloadMetadata()
        download()
    }

    func detach() {
        session = nil
        downloadState = .idle
        pendingNames = []
        writeQueue = []
        queuedWrites = 0
    }

    // MARK: actions

    func download() {
        guard let session else { return }
        resumes = 0
        session.startDownload(now: now).forEach { send?($0) }
        downloadState = session.downloadState
        params = [:]
    }

    /// FA-02: non-nil while replaying a log or the demo; parameter writes (and their auto-backups) are refused.
    var blockedReason: () -> String? = { nil }

    func set(_ name: String, _ value: Float, allowArmed: Bool = false) {
        if let r = blockedReason() { banner = r; return }
        guard let session else { return }
        // P-11: no parameter writes while armed unless the caller opts in (or it is an in-flight parameter).
        if !allowArmed && !Self.armedWritable.contains(name) && isArmed() {
            banner = "\(name): not written, the vehicle is armed. Disarm first."
            return
        }
        // BUG-020: ArduPilot ignores non-finite PARAM_SETs, so they only time out after retries: refuse here.
        guard value.isFinite else { banner = "\(name): not a valid number, not written"; return }
        session.set(name, value: value, now: now).forEach { send?($0) }
        pendingNames = Set(session.pendingSetNames)
    }

    /// Queue many writes; they're sent a few at a time from tick().
    /// gui.md §5.2 `backups`: a snapshot of the current values is saved first (`auto-<date>-<reason>.param`, newest 20 kept).
    @discardableResult
    func setMany(_ values: [String: Float], reason: String = "write", allowArmed: Bool = false) -> Bool {
        if let r = blockedReason() { banner = r; return false }
        // P-11: refuse while armed (checked again here, not only on the button that opened the confirmation dialog).
        if !allowArmed && isArmed() {
            banner = "Not written: the vehicle is armed. Disarm first."
            return false
        }
        let finite = values.filter { $0.value.isFinite } // BUG-020
        if !finite.isEmpty { _ = autoBackup(reason: reason, names: Array(finite.keys)) }
        writeQueue += finite.sorted { $0.key < $1.key }.map { (name: $0.key, value: $0.value, allowArmed: allowArmed) }
        queuedWrites = writeQueue.count
        failures = []
        pump()
        return true
    }

    func refresh(_ name: String) {
        session?.refresh(name).forEach { send?($0) }
    }

    func markRebooted() {
        rebootNeeded = false
    }

    // MARK: input (main queue)

    func handle(_ m: MAV.ParamValue) {
        guard let session else { return }
        for e in session.handle(m, now: now) { apply(e) }
        dirty = true
    }

    /// Main-queue timer, ~4 Hz.
    func tick() {
        guard let session else { return }
        resumeIfHeardAgain(session)
        let r = session.tick(now: now)
        r.messages.forEach { send?($0) }
        r.events.forEach { apply($0) }
        pump()
        if dirty || !r.events.isEmpty {
            params = session.params
            downloadState = session.downloadState
            pendingNames = Set(session.pendingSetNames)
            dirty = false
        }
    }

    /// At most `maxResumes` tries in a row while the vehicle is heard; every silence allows new ones.
    private func resumeIfHeardAgain(_ session: ParameterSession) {
        guard case .failed = session.downloadState else {
            failedAt = nil
            return
        }
        guard isHeard() else {
            resumes = 0
            return
        }
        let since = failedAt ?? now
        failedAt = since
        guard resumes < Self.maxResumes, now - since >= 2 else { return }
        resumes += 1
        failedAt = nil
        session.resumeDownload(now: now).forEach { send?($0) }
        banner = "The parameter download goes on"
        dirty = true
    }

    private func pump() {
        guard let session else { return }
        // NT-01: a bulk write queued while disarmed must not keep going out after the vehicle arms (P-11 only checked
        // at enqueue time): drop the rest of the queue and say so.
        if isArmed() {
            let dropped = writeQueue.filter { !$0.allowArmed }.count
            if dropped > 0 {
                banner = "Vehicle armed: \(dropped) queued parameter write(s) cancelled."
                writeQueue.removeAll { !$0.allowArmed }
            }
        }
        while !writeQueue.isEmpty && session.pendingSetNames.count < maxInFlight {
            let (name, value, _) = writeQueue.removeFirst()
            session.set(name, value: value, now: now).forEach { send?($0) }
        }
        queuedWrites = writeQueue.count
        pendingNames = Set(session.pendingSetNames)
    }

    private func apply(_ e: ParameterSession.Event) {
        switch e {
        case .progress:
            break
        case .downloadComplete(let total):
            banner = "Downloaded \(total) parameters"
        case .downloadFailed(let missing):
            banner = "Parameter download incomplete: \(missing) missing. Tap Refresh to retry."
        case .setResult(let name, let requested, let actual, let ok):
            if ok {
                if metadata[name]?.rebootRequired == true { rebootNeeded = true }
                banner = "\(name) = \(ParamFile.formatValue(actual))"
            } else {
                failures.append(name)
                banner = "\(name): vehicle kept \(ParamFile.formatValue(actual)) (asked \(ParamFile.formatValue(requested)))"
            }
        case .setTimedOut(let name):
            failures.append(name)
            banner = "\(name): no answer from vehicle, not written"
        case .valueChanged(let name, let value):
            // The vehicle counts its own run time and flights there; seen on the first real copter as a banner that keeps coming back.
            if name.hasPrefix("STAT_") { return }
            banner = "\(name) changed to \(ParamFile.formatValue(value))"
        }
    }

    /// Names that failed (timed out or kept a different value) since the last bulk write.
    var failedWrites: [String] { failures }

    // MARK: files

    var paramsDirectory: URL { DocumentsStore.shared.params }

    func save(note: String? = nil) throws -> URL {
        let values = params.mapValues { $0.value }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let stamp = f.string(from: Date())
        let name = "\(firmware ?? "params") \(stamp).param"
        let url = paramsDirectory.appendingPathComponent(name)
        let text = ParamFile.format(values, note: note ?? "\(stamp) Possum Pilot, \(values.count) params", meta: snapshotMeta())
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: auto-backups (gui.md §5.2 `backups`)

    static let autoPrefix = "auto-"
    static let maxAutoBackups = 20

    static func isAutoBackup(_ url: URL) -> Bool { url.lastPathComponent.hasPrefix(autoPrefix) }

    /// Saves the full current parameter set before a bulk write. Returns nil when there is nothing to save or the
    /// write failed (a failed backup never blocks the write itself, but sets the banner).
    @discardableResult
    func autoBackup(reason: String, names: [String] = []) -> URL? {
        guard !params.isEmpty else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        let stamp = f.string(from: Date())
        let safeReason = String(reason.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }.prefix(24))
        var url = paramsDirectory.appendingPathComponent("\(Self.autoPrefix)\(stamp)-\(safeReason).param")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = paramsDirectory.appendingPathComponent("\(Self.autoPrefix)\(stamp)-\(safeReason)-\(n).param")
            n += 1
        }
        let values = params.mapValues { $0.value }
        let shown = names.sorted().prefix(8).joined(separator: ", ")
        let more = names.count > 8 ? " +\(names.count - 8) more" : ""
        let note = "Automatic backup before \(reason) (\(stamp)), \(values.count) params. About to write: \(shown)\(more)"
        do {
            try ParamFile.format(values, note: note, meta: snapshotMeta()).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            banner = "Backup before \(reason) failed: \(error.localizedDescription)"
            return nil
        }
        pruneAutoBackups()
        return url
    }

    /// Keeps the newest `maxAutoBackups` automatic snapshots (names sort by date).
    private func pruneAutoBackups() {
        let autos = savedFiles().filter { Self.isAutoBackup($0) } // newest first
        for u in autos.dropFirst(Self.maxAutoBackups) { try? FileManager.default.removeItem(at: u) }
    }

    /// P-07: identity of the connected vehicle, written into every snapshot as a `#META:` comment.
    func snapshotMeta() -> [String: String] {
        var m: [String: String] = [:]
        if let firmware { m["fw"] = firmware }
        if let v = finiteInt(ParamFile.systemID { params[$0]?.value }) { m["sysid"] = String(v) }
        if let v = finiteInt(params["FRAME_CLASS"]?.value) { m["frame_class"] = String(v) }
        return m
    }

    /// P-07: a restore never writes link identity, device ids, counters or parameters the metadata marks read-only.
    func isRestorable(_ name: String) -> Bool {
        ParamFile.isRestorable(name) && metadata[name]?.readOnly != true
    }

    /// P-07: the `#META:` header of a snapshot (empty for files without one, e.g. from another ground station).
    func readSnapshotMeta(_ url: URL) -> [String: String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        return ParamFile.parseMeta(text)
    }

    /// Parses a saved snapshot / .param file.
    func readSnapshot(_ url: URL) -> [String: Float]? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return ParamFile.parse(text)
    }

    func savedFiles() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: paramsDirectory, includingPropertiesForKeys: nil,
                                                                  options: [.skipsHiddenFiles])) ?? []
        return urls.filter { $0.pathExtension.lowercased() == "param" || $0.pathExtension.lowercased() == "parm" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    struct Difference: Identifiable {
        let name: String
        let current: Float
        let file: Float
        var id: String { name }
    }

    /// Compares a file against the vehicle. Names the vehicle doesn't have are reported separately.
    func differences(from file: [String: Float]) -> (changes: [Difference], unknown: [String]) {
        var changes: [Difference] = []
        var unknown: [String] = []
        for (name, value) in file {
            guard let cur = params[name] else { unknown.append(name); continue }
            if cur.value.isNaN && value.isNaN { continue } // BUG-020: NaN == NaN for the compare view
            if !ParameterSession.same(cur.value, value, isInteger: cur.isInteger) {
                changes.append(Difference(name: name, current: cur.value, file: value))
            }
        }
        return (changes.sorted { $0.name < $1.name }, unknown.sorted())
    }
}
