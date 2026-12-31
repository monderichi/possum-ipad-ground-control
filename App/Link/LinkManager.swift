// Clean-room reimplementation from docs/cleanroom/App-LinkManager.md and public sources (mavlink.io HEARTBEAT / REQUEST_DATA_STREAM / SET_MESSAGE_INTERVAL / microservices / .tlog format, Apple Dispatch and Combine docs, ExpressLRS Backpack docs); see docs/CLEANROOM_LOG.md

import Combine
import Foundation
import MAVLinkKit

final class LinkManager: ObservableObject {
    // MARK: observable state (main queue only)

    @Published private(set) var state: LinkState = .disconnected
    @Published private(set) var stats: MAVLinkParser.Stats = MAVLinkParser.Stats()
    @Published private(set) var tlogURL: URL?
    @Published private(set) var bytesReceived: Int = 0
    @Published var recordTLog: Bool = true
    @Published private(set) var isReplaying: Bool = false
    @Published private(set) var isDemo: Bool = false
    @Published private(set) var backpackInfo: ELRSBackpackInfo?
    @Published private(set) var linkQualityPct: Double?
    @Published private(set) var backupStatus: BackupLinkStatus = .off

    // MARK: owned collaborators

    let vehicle: VehicleModel
    let params: ParameterStore
    let commands: CommandCenter
    let mission: MissionStore
    let calibration: CalibrationStore
    let replay: ReplayController
    let speech: SpeechAlerts
    let logs: LogStore
    let history: TelemetryHistory
    let inspector: MessageInspector
    let manual: ManualControl

    // MARK: static configuration

    static let defaultStreamRates: [MAVDataStream: UInt16] = [
        .rawSensors: 2,
        .extendedStatus: 2,
        .rcChannels: 2,
        .position: 3,
        .extra1: 10,
        .extra2: 10,
        .extra3: 2,
    ]

    static let narrowLinkStreamRates: [MAVDataStream: UInt16] = [
        .rawSensors: 0,
        .extendedStatus: 1,
        .rcChannels: 1,
        .position: 2,
        .extra1: 4,
        .extra2: 2,
        .extra3: 1,
    ]

    var streamRates: [MAVDataStream: UInt16] = LinkManager.defaultStreamRates

    static let missionMessageIDs: Set<UInt32> = [
        MAV.MissionCount.mavInfo.id,
        MAV.MissionItemInt.mavInfo.id,
        MAV.MissionItem.mavInfo.id,
        MAV.MissionRequestInt.mavInfo.id,
        MAV.MissionRequest.mavInfo.id,
        MAV.MissionAck.mavInfo.id,
    ]

    static let uiBatchInterval: TimeInterval = 0.1

    static var demoFlightURL: URL? {
        return Bundle.main.url(forResource: "demo-flight", withExtension: "tlog")
    }

    private static let replayBlockedText = "Demo / replay: commands are not sent to any vehicle."

    // MARK: private state

    private let sender = MAVLinkSender()
    private let ioQueue = DispatchQueue(label: "link.io")

    // transport reference (read from any queue by `send`)
    private let transportLock = NSLock()
    private var currentTransportStorage: MAVTransport?
    private var backupTransportStorage: MAVTransport?
    private var usingBackup = false

    // ioQueue only
    private let parser = MAVLinkParser()
    private var tlog: TLogWriter?
    private var pendingBytes = 0
    private var batch: [MAVLinkPacket] = []
    private var flushScheduled = false
    private var ioGeneration = -1
    private let backupParser = MAVLinkParser()
    private var ioActive: LinkFailover.Link = .main

    // main queue only
    private var connectGeneration = 0
    private var narrowLink = false
    private var heartbeatTimer: Timer?
    private var controlTimer: Timer?
    private var sendHeartbeat = false
    private var attachedIDs: (system: UInt8, component: UInt8)?
    private var rebootPending = false
    private var lastStreamRequest = Date.distantPast
    private var linkStartedAt = Date()
    private var lastStallRestart: Date?
    private var watchStalls = false
    /// A TCP port may be open long before the vehicle talks: only silence after a first heartbeat is a stall there.
    private var stallNeedsHeartbeat = false
    /// A UDP socket is reopened without telling: the state text stays.
    private var stallQuiet = false
    // ExpressLRS: the backpack in use, and what its page last said
    private var elrsTarget: BackupLink?
    private var backpackReading = false
    private var lastBackpackRead = Date.distantPast
    private var backpackProblem: String?
    /// Last heartbeat over the backup, or when its socket was last opened.
    private var backupHeard = Date.distantPast
    private var qualitySamples: [(rx: Int, lost: Int)] = []
    // backup link, see the last section
    private var failover: LinkFailover?
    private var backupLink: BackupLink?
    private var backupToken = 0
    private var backupProblem: String?
    private var mainState: LinkState = .disconnected
    private var backupState: LinkState = .disconnected
    private var lastMainHeartbeat: Date?
    private var lastFailoverTick: TimeInterval?
    /// Last heartbeat on the link that waits: used at the switch, so the HUD has no gap until the next one.
    private var waitingHeartbeat: MAVLinkPacket?
    private var sameVehicle = SameVehicleCheck()
    private var boardIDTries: (main: Int, backup: Int) = (0, 0)
    private var lastBoardIDRequest: TimeInterval = 0

    // MARK: init

    init() {
        vehicle = VehicleModel()
        params = ParameterStore()
        commands = CommandCenter()
        mission = MissionStore()
        calibration = CalibrationStore()
        replay = ReplayController()
        speech = SpeechAlerts()
        logs = LogStore()
        history = TelemetryHistory()
        inspector = MessageInspector()
        manual = ManualControl()
        wireCollaborators()
    }

    private func wireCollaborators() {
        params.send = { [weak self] m in self?.send(any: m) }
        commands.send = { [weak self] m in self?.send(any: m) }
        mission.send = { [weak self] m in self?.send(any: m) }
        logs.send = { [weak self] m in self?.send(any: m) }
        manual.send = { [weak self] m in self?.send(m) }

        commands.vehicle = vehicle
        calibration.commands = commands
        calibration.vehicle = vehicle

        let v = vehicle
        mission.homeProvider = {
            return v.home ?? v.position
        }
        params.isHeard = { [weak self] in
            return self?.vehicle.heartbeatAlive ?? false
        }
        params.isArmed = { [weak self] in
            return self?.vehicle.armed ?? false
        }
        commands.onRebootAccepted = { [weak self] in
            guard let self = self else { return }
            self.rebootPending = true
            self.params.markRebooted()
        }

        let noAnswer: () -> Void = { [weak self] in self?.dropWaitingMessages() }
        commands.onNoAnswer = noAnswer
        mission.onNoAnswer = noAnswer

        speech.observe(vehicle)
        history.start(vehicle: vehicle)
        manual.vehicle = vehicle
        manual.linkActive = { [weak self] in
            guard let self = self else { return false }
            return self.state.isActive && !self.isReplaying
        }

        let blocked: () -> String? = { [weak self] in
            if let s = self, s.isReplaying {
                return LinkManager.replayBlockedText
            }
            return nil
        }
        commands.blockedReason = blocked
        params.blockedReason = blocked
        mission.blockedReason = blocked
        calibration.blockedReason = blocked
    }

    // MARK: connect / disconnect

    /// `backup`: only for `.cellular4G`, a second link over the ExpressLRS backpack that takes over when 4G fails.
    func connect(kind: LinkKind, host: String, port: UInt16, localPort: UInt16 = 14550, bleDevice: UUID?, useUDP: Bool = false,
                 backup: BackupLink? = nil) {
        disconnect()
        connectGeneration += 1
        let gen = connectGeneration
        backpackInfo = nil

        if kind != .elrs {
            openTransport(kind: kind, host: host, port: port, localPort: localPort, bleDevice: bleDevice,
                          useUDP: useUDP, generation: gen)
            if kind == .cellular4G, let backup = backup {
                startBackup(backup, generation: gen)
            }
            return
        }

        state = .connecting("Reading backpack settings from \(host)\u{2026}")
        ELRSBackpack.fetch(host: host) { [weak self] info in
            DispatchQueue.main.async {
                guard let self = self, self.connectGeneration == gen else { return }
                self.backpackInfo = info
                var remotePort = port
                var iPadPort = localPort
                if let info = info {
                    if info.ports.listen != 0 { remotePort = info.ports.listen }
                    if info.ports.send != 0 { iPadPort = info.ports.send }
                }
                self.openTransport(kind: .elrs, host: host, port: remotePort, localPort: iPadPort,
                                   bleDevice: nil, useUDP: false, generation: gen)
                if info?.enabled == false {
                    self.backpackProblem = LinkManager.backpackOffText
                    self.refreshState()
                }
            }
        }
    }

    private func openTransport(kind: LinkKind, host: String, port: UInt16, localPort: UInt16, bleDevice: UUID?,
                               useUDP: Bool, generation gen: Int) {
        let t: MAVTransport
        switch kind {
        case .udpListen:
            t = UDPListenTransport(port: port)
        case .udpConnect:
            t = NWClientTransport(host: host, port: port, proto: .udp, localPort: localPort)
        case .tcp:
            t = NWClientTransport(host: host, port: port, proto: .tcp)
        case .elrs:
            t = LinkManager.backpackSocket(host: host, port: port, localPort: localPort)
            elrsTarget = BackupLink(host: host, port: port, localPort: localPort)
            lastBackpackRead = Date()
        case .cellular4G:
            t = NWClientTransport(host: host, port: port, proto: useUDP ? .udp : .tcp, keepalive: true)
        case .ble:
            guard let id = bleDevice else {
                state = .failed("Pick a Bluetooth device first")
                return
            }
            t = BLETransport(deviceID: id)
        }

        narrowLink = (kind == .elrs || kind == .ble || kind == .cellular4G)
        streamRates = narrowLink ? LinkManager.narrowLinkStreamRates : LinkManager.defaultStreamRates

        resetForNewLink()
        if recordTLog {
            do {
                let writer = try TLogWriter(directory: DocumentsStore.shared.tlogs)
                tlogURL = writer.url
                wire(t, generation: gen, writer: writer)
            } catch {
                tlogURL = nil
                wire(t, generation: gen, writer: nil)
            }
        } else {
            tlogURL = nil
            wire(t, generation: gen, writer: nil)
        }

        speech.muted = false
        t.open()
        startTimers(heartbeat: true)
        linkStartedAt = Date()
        lastStallRestart = nil
        watchStalls = kind != .udpListen && kind != .ble
        stallNeedsHeartbeat = kind == .tcp
        stallQuiet = kind == .udpConnect || kind == .elrs
    }

    private static let backpackOffText = "MAVLink is disabled on the backpack: set Backpack Telemetry = WiFi in the ELRS Lua"

    private static func backpackSocket(host: String, port: UInt16, localPort: UInt16) -> NWClientTransport {
        // The backpack is only on Wi-Fi; a simulated one on this device is on the loopback interface.
        let local = host == "127.0.0.1" || host == "localhost"
        return NWClientTransport(host: host, port: port, proto: .udp, localPort: localPort, wifiOnly: !local)
    }

    /// Connect is often tapped before the iPad has joined the backpack's Wi-Fi: while no vehicle is heard, ask again.
    private func watchBackpack() {
        guard let used = elrsTarget else { return }
        let now = Date()
        if let heard = vehicle.lastHeartbeat, now.timeIntervalSince(heard) < 5 {
            if backpackProblem != nil {
                backpackProblem = nil
                refreshState()
            }
            return
        }
        // Heard before: the ports were right, so this is lost radio contact. Do not load the backpack's web server then.
        let pause: TimeInterval = vehicle.lastHeartbeat == nil ? 3 : 15
        guard !backpackReading, now.timeIntervalSince(lastBackpackRead) >= pause else { return }
        backpackReading = true
        let gen = connectGeneration
        ELRSBackpack.fetch(host: used.host) { [weak self] info in
            DispatchQueue.main.async {
                guard let self = self, self.connectGeneration == gen else { return }
                self.backpackReading = false
                self.lastBackpackRead = Date()
                if let info = info { self.useBackpack(info) }
            }
        }
    }

    private func useBackpack(_ info: ELRSBackpackInfo) {
        guard let used = elrsTarget else { return }
        backpackInfo = info
        backpackProblem = info.enabled == false ? LinkManager.backpackOffText : nil
        refreshState()
        let port = info.ports.listen != 0 ? info.ports.listen : used.port
        let localPort = info.ports.send != 0 ? info.ports.send : used.localPort
        guard info.enabled != false, port != used.port || localPort != used.localPort else { return }
        // Only the socket changes: the log, the vehicle and the sessions stay.
        let t = LinkManager.backpackSocket(host: used.host, port: port, localPort: localPort)
        elrsTarget = BackupLink(host: used.host, port: port, localPort: localPort)
        takeTransport()?.close()
        hook(t, generation: connectGeneration)
        t.open()
        linkStartedAt = Date()
        lastStallRestart = nil
    }

    func disconnect() {
        isDemo = false
        manual.setEnabled(false)
        connectGeneration += 1
        stopTimers()
        params.detach()
        commands.detach()
        mission.detach()
        logs.detach()
        isReplaying = false
        attachedIDs = nil
        rebootPending = false

        let old = takeTransport()
        old?.close()
        stopBackup()
        elrsTarget = nil
        backpackReading = false
        backpackProblem = nil

        ioQueue.sync {
            self.ioGeneration = -1
            self.ioActive = .main
            self.batch.removeAll()
            self.flushScheduled = false
            self.tlog?.close()
            self.tlog = nil
        }

        state = .disconnected
        speech.suppressLinkAlerts(for: 2)
        vehicle.reset()
        qualitySamples.removeAll()
        if linkQualityPct != nil {
            linkQualityPct = nil
        }
    }

    func startReplay(url: URL, loops: Bool = false) {
        speech.muted = true
        disconnect()
        connectGeneration += 1
        let gen = connectGeneration
        isReplaying = true
        narrowLink = false
        resetForNewLink()
        tlogURL = nil

        let t = ReplayTransport(url: url, controller: replay)
        t.loops = loops
        t.onSeekBack = { [weak self] in
            self?.vehicle.clearTrail()
        }
        wire(t, generation: gen, writer: nil)
        speech.muted = true
        t.open()
        startTimers(heartbeat: false)
        watchStalls = false
    }

    func startDemo() {
        guard let url = LinkManager.demoFlightURL else { return }
        startReplay(url: url, loops: true)
        isDemo = true
    }

    // MARK: shared connect helpers (main queue)

    private func resetForNewLink() {
        ioQueue.sync {
            self.parser.reset()
            self.pendingBytes = 0
        }
        vehicle.reset()
        stats = MAVLinkParser.Stats()
        bytesReceived = 0
    }

    private func wire(_ t: MAVTransport, generation gen: Int, writer: TLogWriter?) {
        ioQueue.sync {
            self.ioGeneration = gen
            self.tlog = writer
            self.batch.removeAll()
            self.flushScheduled = false
        }
        hook(t, generation: gen)
    }

    private func hook(_ t: MAVTransport, generation gen: Int) {
        t.onReceive = { [weak self] data in
            guard let self = self else { return }
            self.ioQueue.async {
                self.processIncoming(data, generation: gen, from: .main)
            }
        }
        t.onStateChange = { [weak self, weak t] newState in
            DispatchQueue.main.async {
                // A replaced socket may still have a state on its way.
                guard let self = self, let t = t, self.currentTransport() === t else { return }
                self.handleTransportState(newState, generation: gen)
            }
        }
        setTransport(t)
    }

    private func handleTransportState(_ newState: LinkState, generation gen: Int) {
        guard gen == connectGeneration else { return }
        if case .failed = newState, isReplaying {
            // A file that cannot be loaded ends replay mode but keeps the message visible.
            disconnect()
            speech.muted = false
            state = newState
            return
        }
        mainState = newState
        refreshState()
        if case .open = newState, sendHeartbeat { sendStationHeartbeat() }
    }

    /// After "no answer" the message must not reach the vehicle later: a stalled TCP connection would still deliver it.
    private func dropWaitingMessages() {
        (activeTransport() as? NWClientTransport)?.dropIfSilent { [weak self] in
            DispatchQueue.main.async {
                self?.lastStallRestart = Date()
                self?.linkStartedAt = Date()
            }
        }
    }

    private func sendStationHeartbeat() {
        sendOnAllLinks(MAV.Heartbeat(customMode: 0, type: MAVType.gcs.rawValue, autopilot: MAVAutopilot.invalid,
                                     baseMode: 0, systemStatus: MAVState.active.rawValue, mavlinkVersion: 3))
    }

    private func setTransport(_ t: MAVTransport?) {
        transportLock.lock()
        currentTransportStorage = t
        transportLock.unlock()
    }

    private func currentTransport() -> MAVTransport? {
        transportLock.lock()
        let t = currentTransportStorage
        transportLock.unlock()
        return t
    }

    private func takeTransport() -> MAVTransport? {
        transportLock.lock()
        let t = currentTransportStorage
        currentTransportStorage = nil
        transportLock.unlock()
        return t
    }

    // MARK: sending

    func send<M: MAVLinkMessage>(_ message: M) {
        guard let t = activeTransport() else { return }
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            let bytes = self.sender.pack(message)
            self.tlog?.write(raw: bytes)
            t.send(Data(bytes))
        }
    }

    func send(any message: MAVLinkMessage) {
        guard let t = activeTransport() else { return }
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            let bytes = self.sender.pack(any: message)
            self.tlog?.write(raw: bytes)
            t.send(Data(bytes))
        }
    }

    /// The heartbeat goes out on both links: it keeps the backup open and tells ArduPilot that this GCS is there.
    private func sendOnAllLinks(_ message: MAVLinkMessage) {
        send(message, over: allTransports())
    }

    private func send(_ message: MAVLinkMessage, over all: [MAVTransport]) {
        guard !all.isEmpty else { return }
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            let bytes = self.sender.pack(any: message)
            self.tlog?.write(raw: bytes)
            for t in all { t.send(Data(bytes)) }
        }
    }

    func requestDataStreams() {
        lastStreamRequest = Date()
        guard let sys = vehicle.systemID else { return }
        let comp = vehicle.componentID
        let streams = streamRates.keys.sorted { $0.rawValue < $1.rawValue }
        for stream in streams {
            let hz = streamRates[stream] ?? 0
            send(MAV.RequestDataStream(reqMessageRate: hz, targetSystem: sys, targetComponent: comp,
                                       reqStreamId: stream.rawValue, startStop: hz > 0 ? 1 : 0))
        }
    }

    // MARK: receive pipeline (ioQueue)

    private func processIncoming(_ data: Data, generation gen: Int, from link: LinkFailover.Link) {
        guard gen == ioGeneration else { return }
        pendingBytes += data.count
        let packets = (link == .main ? parser : backupParser).parse(data)
        if packets.isEmpty { return }
        for p in packets where p.messageID == MAV.Heartbeat.mavInfo.id {
            guard let hb = p.decode(MAV.Heartbeat.self), VehicleModel.isVehicleAutopilot(hb) else { continue }
            DispatchQueue.main.async { [weak self] in
                self?.noteHeartbeat(link, p, hb, generation: gen)
            }
        }
        for p in packets where p.messageID == MAV.AutopilotVersion.mavInfo.id {
            guard let version = p.decode(MAV.AutopilotVersion.self) else { continue }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.connectGeneration == gen, self.failover != nil,
                      p.systemID == self.vehicle.systemID, p.componentID == self.vehicle.componentID else { return }
                self.sameVehicle.noteBoardID(link, version)
            }
        }
        guard link == ioActive else { return } // the link that waits is only listened to
        for p in packets {
            tlog?.write(p)
        }
        batch.append(contentsOf: packets)
        if !flushScheduled {
            flushScheduled = true
            ioQueue.asyncAfter(deadline: .now() + LinkManager.uiBatchInterval) { [weak self] in
                self?.flushBatch(generation: gen)
            }
        }
    }

    private func flushBatch(generation gen: Int) {
        guard gen == ioGeneration else { return }
        let packets = batch
        batch = []
        flushScheduled = false
        if packets.isEmpty { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.connectGeneration == gen else { return }
            self.apply(packets)
        }
    }

    // MARK: routing (main queue)

    private func apply(_ packets: [MAVLinkPacket]) {
        var appeared = false
        let attachedSystem = attachedIDs?.system
        for p in packets {
            inspector.record(p)
            let id = p.messageID
            if id == MAV.RadioStatus.mavInfo.id {
                vehicle.handleRadio(p)
            }
            if vehicle.handle(p) {
                appeared = true
            }
            if id == MAV.Statustext.mavInfo.id, let st = p.decode(MAV.Statustext.self) {
                calibration.noteStatusText(MAVString.decode(st.text))
            }
            guard let sys = attachedSystem, p.systemID == sys else { continue }
            if id == MAV.ParamValue.mavInfo.id {
                if let m = p.decode(MAV.ParamValue.self) { params.handle(m) }
            } else if id == MAV.CommandAck.mavInfo.id {
                if let m = p.decode(MAV.CommandAck.self) { commands.handle(m) }
            } else if id == MAV.CommandLong.mavInfo.id {
                if let m = p.decode(MAV.CommandLong.self) { calibration.handle(m) }
            } else if LinkManager.missionMessageIDs.contains(id) {
                mission.handle(p)
            } else if id == MAV.LogEntry.mavInfo.id || id == MAV.LogData.mavInfo.id {
                logs.handle(p)
            }
        }
        if appeared {
            vehicleAppeared()
        }
    }

    private func vehicleAppeared() {
        guard !isReplaying, let sys = vehicle.systemID else { return }
        let comp = vehicle.componentID
        var changed = true
        if let ids = attachedIDs, ids.system == sys, ids.component == comp {
            changed = false
        }
        if changed {
            attachedIDs = (system: sys, component: comp)
            params.attach(systemID: sys, componentID: comp, vehicleType: vehicle.vehicleType, narrowLink: narrowLink)
            commands.attach(systemID: sys, componentID: comp, narrowLink: narrowLink)
            mission.attach(systemID: sys, componentID: comp, vehicleType: vehicle.vehicleType, narrowLink: narrowLink)
            logs.attach(systemID: sys, componentID: comp)
            commands.requestMessage(242)
        } else if rebootPending {
            rebootPending = false
            params.download()
        }
        requestDataStreams()
    }

    // MARK: timers (main queue)

    private func startTimers(heartbeat: Bool) {
        stopTimers()
        sendHeartbeat = heartbeat
        let slow = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.secondTick()
        }
        RunLoop.main.add(slow, forMode: .common)
        heartbeatTimer = slow
        let fast = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.controlTick()
        }
        RunLoop.main.add(fast, forMode: .common)
        controlTimer = fast
        secondTick()
    }

    private func stopTimers() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        controlTimer?.invalidate()
        controlTimer = nil
    }

    private func controlTick() {
        failoverTick()
        params.tick()
        commands.tick()
        mission.tick()
        logs.tick()
        calibration.tick()
    }

    private func secondTick() {
        if sendHeartbeat { sendStationHeartbeat() }
        vehicle.tick()
        PlannerSettings.shared.setConnected(vehicle.heartbeatAlive)
        attitudeWatchdog()
        stallWatchdog()
        backupWatchdog()
        watchBackpack()

        let snapshot: (stats: MAVLinkParser.Stats, bytes: Int) = ioQueue.sync {
            return (stats: (self.ioActive == .main ? self.parser : self.backupParser).stats, bytes: self.pendingBytes)
        }
        if stats != snapshot.stats {
            stats = snapshot.stats
        }
        if bytesReceived != snapshot.bytes {
            bytesReceived = snapshot.bytes
        }
        updateLinkQuality(snapshot.stats)
    }

    private func attitudeWatchdog() {
        guard !isReplaying, vehicle.attitudeStale, commands.isAttached else { return }
        guard Date().timeIntervalSince(lastStreamRequest) >= 8 else { return }
        requestDataStreams()
        let narrow = narrowLink
        commands.setMessageInterval(MAV.Attitude.mavInfo.id, hz: narrow ? 4 : 10)
        commands.setMessageInterval(MAV.VfrHud.mavInfo.id, hz: narrow ? 2 : 4)
        commands.setMessageInterval(MAV.GlobalPositionInt.mavInfo.id, hz: narrow ? 2 : 3)
        commands.setMessageInterval(MAV.SysStatus.mavInfo.id, hz: 1)
    }

    private func stallWatchdog() {
        guard watchStalls, !isReplaying, case .open = mainState else { return }
        guard let client = currentTransport() as? NWClientTransport else { return }
        let now = Date()
        let heard = failover == nil ? vehicle.lastHeartbeat : lastMainHeartbeat
        if stallNeedsHeartbeat && heard == nil { return }
        let reference = max(heard ?? Date.distantPast, linkStartedAt)
        guard now.timeIntervalSince(reference) > 8 else { return }
        if let last = lastStallRestart, now.timeIntervalSince(last) <= 10 { return }
        client.restart(quiet: stallQuiet)
        lastStallRestart = now
        linkStartedAt = now
    }

    /// The backup's socket can be left on the old network too; opening a UDP socket again costs nothing.
    private func backupWatchdog() {
        guard failover != nil, !isReplaying, case .open = backupState else { return }
        let now = Date()
        guard now.timeIntervalSince(backupHeard) > 10 else { return }
        transportLock.lock()
        let client = backupTransportStorage as? NWClientTransport
        transportLock.unlock()
        client?.restart(quiet: true)
        backupHeard = now
    }

    private func updateLinkQuality(_ s: MAVLinkParser.Stats) {
        qualitySamples.append((rx: s.packetsReceived, lost: s.packetsLost))
        while qualitySamples.count > 6 {
            qualitySamples.removeFirst()
        }
        var pct: Double?
        if qualitySamples.count >= 2, let first = qualitySamples.first, let last = qualitySamples.last {
            let rx = max(0, last.rx - first.rx)
            let lost = max(0, last.lost - first.lost)
            if rx + lost == 0 {
                pct = 0
            } else {
                pct = 100.0 * Double(rx) / Double(rx + lost)
            }
        }
        if pct != linkQualityPct {
            linkQualityPct = pct
        }
    }

    // MARK: backup link (main queue)

    private func startBackup(_ backup: BackupLink, generation gen: Int) {
        backupLink = backup
        failover = LinkFailover(now: ProcessInfo.processInfo.systemUptime)
        lastMainHeartbeat = nil
        backupProblem = nil
        sameVehicle = SameVehicleCheck()
        boardIDTries = (0, 0)
        backupStatus = .waiting(nil)
        openBackup(port: backup.port, localPort: backup.localPort, generation: gen)
        readBackpackPorts(generation: gen)
    }

    private func stopBackup() {
        backupToken += 1
        failover = nil
        backupLink = nil
        backupProblem = nil
        lastMainHeartbeat = nil
        lastFailoverTick = nil
        waitingHeartbeat = nil
        mainState = .disconnected
        backupState = .disconnected
        transportLock.lock()
        let old = backupTransportStorage
        backupTransportStorage = nil
        usingBackup = false
        transportLock.unlock()
        old?.close()
        if backupStatus != .off { backupStatus = .off }
    }

    private func openBackup(port: UInt16, localPort: UInt16, generation gen: Int) {
        guard let backup = backupLink else { return }
        backupToken += 1
        let token = backupToken
        backupLink?.port = port
        backupLink?.localPort = localPort
        let t = LinkManager.backpackSocket(host: backup.host, port: port, localPort: localPort)
        backupHeard = Date()
        ioQueue.sync { self.backupParser.reset() }
        t.onReceive = { [weak self] data in
            guard let self = self else { return }
            self.ioQueue.async { self.processIncoming(data, generation: gen, from: .backup) }
        }
        t.onStateChange = { [weak self] newState in
            DispatchQueue.main.async {
                guard let self = self, self.connectGeneration == gen, self.backupToken == token else { return }
                self.backupState = newState
                self.refreshState()
                if case .open = newState { self.sendStationHeartbeat() }
            }
        }
        transportLock.lock()
        let old = backupTransportStorage
        backupTransportStorage = t
        transportLock.unlock()
        old?.close()
        t.open()
    }

    /// The backpack's own page names its real ports. The iPad may join its Wi-Fi later, so this is asked again until it answers.
    private func readBackpackPorts(generation gen: Int) {
        guard let backup = backupLink else { return }
        ELRSBackpack.fetch(host: backup.host) { [weak self] info in
            DispatchQueue.main.async {
                guard let self = self, self.connectGeneration == gen, let used = self.backupLink else { return }
                if info == nil || info?.enabled == false {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                        guard let self = self, self.connectGeneration == gen else { return }
                        self.readBackpackPorts(generation: gen)
                    }
                }
                guard let info = info else { return }
                self.backpackInfo = info
                self.backupProblem = info.enabled == false
                    ? "MAVLink is off on the backpack: set Backpack Telemetry = WiFi in the ELRS Lua" : nil
                let port = info.ports.listen != 0 ? info.ports.listen : used.port
                let localPort = info.ports.send != 0 ? info.ports.send : used.localPort
                if port != used.port || localPort != used.localPort {
                    self.openBackup(port: port, localPort: localPort, generation: gen)
                }
            }
        }
    }

    private func noteHeartbeat(_ link: LinkFailover.Link, _ packet: MAVLinkPacket, _ hb: MAV.Heartbeat, generation gen: Int) {
        guard connectGeneration == gen, let active = failover?.active else { return }
        // Another vehicle on one of the links must never take over.
        if let locked = vehicle.systemID, locked != packet.systemID || vehicle.vehicleType != hb.type { return }
        if link == .backup { backupHeard = Date() }
        if link != active { waitingHeartbeat = packet }
        let now = ProcessInfo.processInfo.systemUptime
        failover?.noteHeartbeat(link, now: now)
        sameVehicle.noteHeartbeat(link, armed: hb.baseMode & 0x80 != 0, mode: hb.customMode, now: now)
        if link == .main { lastMainHeartbeat = Date() }
    }

    private func failoverTick() {
        guard failover != nil, !isReplaying else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastFailoverTick, now - last > 2 { failover?.resume(now: now) } // was in the background
        lastFailoverTick = now
        requestBoardIDs(now: now)
        failover?.backupBlocked = sameVehicle.verdict == .different
        var reason: LinkFailover.Reason?
        if commands.isUnanswered { reason = failover?.commandUnanswered(now: now) }
        if reason == nil {
            reason = failover?.evaluate(now: now, busy: !commands.pending.isEmpty || mission.busy != nil)
        }
        if let reason = reason { useLink(failover?.active ?? .main, because: reason) }
        updateBackupStatus(now: now)
    }

    /// Asks on each link, and the autopilot answers on the same one. Rarely after a few tries: old firmware has no answer.
    private func requestBoardIDs(now: TimeInterval) {
        guard now - lastBoardIDRequest >= 3, let f = failover else { return }
        let slow = now - lastBoardIDRequest >= 30
        let askMain = f.isHeard(.main, now: now) && !sameVehicle.hasBoardID(.main) && (slow || boardIDTries.main < 5)
        let askBackup = f.isHeard(.backup, now: now) && !sameVehicle.hasBoardID(.backup) && (slow || boardIDTries.backup < 5)
        guard askMain || askBackup, let request = commands.boardIDRequest() else { return }
        lastBoardIDRequest = now
        transportLock.lock()
        let targets = [askMain ? currentTransportStorage : nil, askBackup ? backupTransportStorage : nil].compactMap { $0 }
        transportLock.unlock()
        if askMain { boardIDTries.main += 1 }
        if askBackup { boardIDTries.backup += 1 }
        send(request, over: targets)
    }

    private func useLink(_ link: LinkFailover.Link, because reason: LinkFailover.Reason) {
        transportLock.lock()
        usingBackup = link == .backup
        transportLock.unlock()
        ioQueue.sync {
            self.ioActive = link
            self.batch.removeAll()
        }
        qualitySamples.removeAll()
        if link == .backup {
            // A stalled TCP connection would deliver its waiting commands when 4G returns: drop it and connect afresh.
            (currentTransport() as? NWClientTransport)?.restart()
            lastStallRestart = Date()
            linkStartedAt = Date()
        }
        refreshState()
        let text: String
        let spoken: String
        switch reason {
        case .mainSilent: (text, spoken) = ("4G lost: now on ExpressLRS", "4G lost. Now on Express L R S")
        case .commandsUnanswered: (text, spoken) = ("No answer over 4G: now on ExpressLRS", "No answer over 4G. Now on Express L R S")
        case .backupSilent: (text, spoken) = ("ExpressLRS lost: back on 4G", "Express L R S lost. Back on 4G")
        case .backupIsOtherVehicle:
            let leads = sameVehicle.knowsBothIDs ? "leads" : "may lead"
            (text, spoken) = ("ExpressLRS \(leads) to another vehicle: back on 4G", "Express L R S \(leads) to another vehicle. Back on 4G")
        case .mainBack: (text, spoken) = ("4G is steady again: back on 4G", "Back on 4G")
        }
        commands.announce(text, ok: link == .main)
        speech.say(spoken)
        if let heartbeat = waitingHeartbeat { apply([heartbeat]) }
        waitingHeartbeat = nil
        requestDataStreams()
    }

    private func updateBackupStatus(now: TimeInterval) {
        guard let f = failover else { return }
        let s: BackupLinkStatus
        if f.active == .backup {
            s = .inUse
        } else if f.backupBlocked {
            s = .waiting(sameVehicle.knowsBothIDs
                ? "Not used: another vehicle answers over ExpressLRS"
                : "Not used: this may be another vehicle (its mode or armed state differs)")
        } else if f.isUsable(.backup, now: now) {
            s = sameVehicle.verdict == .same ? .ready : .unverified
        } else {
            s = .waiting(backupProblem)
        }
        if backupStatus != s { backupStatus = s }
    }

    /// The state the app shows is the one of the link in use.
    private func refreshState() {
        var s = mainState
        if failover?.active == .backup {
            s = backupState
            if case .open = backupState { s = .open("ExpressLRS backup") }
        }
        if let problem = backpackProblem { s = .failed(problem) }
        if state != s { state = s }
    }

    private func activeTransport() -> MAVTransport? {
        transportLock.lock()
        defer { transportLock.unlock() }
        return usingBackup ? backupTransportStorage : currentTransportStorage
    }

    private func allTransports() -> [MAVTransport] {
        transportLock.lock()
        defer { transportLock.unlock() }
        return [currentTransportStorage, backupTransportStorage].compactMap { $0 }
    }
}

/// The ExpressLRS TX backpack as a second way to the vehicle.
struct BackupLink: Equatable {
    var host: String
    var port: UInt16
    var localPort: UInt16
}

enum BackupLinkStatus: Equatable {
    case off
    /// Nothing heard from the vehicle over the backup; with a reason when one is known.
    case waiting(String?)
    case ready
    /// Usable, but the board ID did not confirm (yet) that it is the same vehicle.
    case unverified
    case inUse

    var text: String {
        switch self {
        case .off: return "Off"
        case .waiting(let why): return why ?? "Waiting for the vehicle over ExpressLRS"
        case .ready: return "Ready"
        case .unverified: return "Ready, vehicle not verified"
        case .inUse: return "In use: 4G failed"
        }
    }
}
