// New-code tests (testing/NEW_CODE_TESTS.md): GUI round 1, the 4G link, BUG-037 round 3 and the fixes P-01…P-13 /
// SIM-1…8. Scenarios run against the fake drone (testing/scenarios/run.py `newcode`); probes run without one.
// "mirror" checks copy an expression from a SwiftUI view (views can't be compiled into the harness); each says where
// it comes from, so keep them in sync with the view.
// Names starting with nc_bug_ / probe:nc_bug_ reproduce an app bug (NT-xx) and FAIL or CRASH until it is fixed.

import Combine
import Darwin
import Foundation
import MAVLinkKit

enum NewCode {
    /// Built entry by entry (big closure literals time out the type checker).
    static let all: [String: (Ctx) -> Void] = makeAll()

    private static func makeAll() -> [String: (Ctx) -> Void] {
        var d = [String: (Ctx) -> Void]()
        d["nc_param_armed_guard"] = paramArmedGuard
        d["nc_bug_param_armed_midqueue"] = paramArmedMidQueue
        d["nc_restore_filter"] = restoreFilter
        d["nc_bug_restore_devid_params"] = restoreDeviceIDParams
        d["nc_param_nan_setup"] = paramNaNSetup
        d["nc_statustext_burst"] = statustextBurst
        d["nc_4g_stall"] = linkStall
        d["nc_tcp_quiet_port"] = tcpQuietPort
        d["nc_late_command"] = lateCommand
        d["nc_mission_guided_mix"] = missionGuidedMix
        d["nc_backup_other"] = backupOther
        d["nc_backup"] = backupLink
        d["nc_setpoint_messages"] = setpointMessages
        d["probe:nc_mission_alt"] = missionAltitude
        d["probe:nc_bug_mission_alt_other_paths"] = missionAltitudeOtherPaths
        d["probe:nc_fence_polygons"] = fencePolygons
        d["probe:nc_host_heuristic"] = hostHeuristic
        d["probe:nc_initial_tune_ranges"] = initialTuneRanges
        d["probe:nc_setup_finite_exprs"] = setupFiniteExpressions
        d["probe:nc_cli_parse"] = cliParse
        d["probe:nc_decimal_input"] = decimalInput
        d["probe:nc_decimal_draft"] = decimalDraft
        d["probe:nc_param_staging"] = paramStaging
        d["probe:nc_setup_version_names"] = setupVersionNames
        d["probe:nc_param_docs_convert"] = paramDocsConvert
        return d
    }

    // MARK: helpers

    /// Lines of the fake drone's log (run.py passes `--drone-log testing/logs/<scenario>.drone.log`).
    static func droneLog(_ c: Ctx) -> [String] {
        guard let path = c.args.extra["drone-log"], let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map { String($0) }
    }

    /// "t=  12.34 event" -> 12.34
    static func logTime(_ line: String) -> Double? {
        guard line.hasPrefix("t=") else { return nil }
        let rest = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
        guard let tok = rest.split(separator: " ").first else { return nil }
        return Double(tok)
    }

    /// Times of the fake drone's "tcp client (...)" lines (each one is a new TCP connection from the app).
    static func tcpAccepts(_ c: Ctx) -> [Double] {
        var out: [Double] = []
        for l in droneLog(c) where l.contains("tcp client (") {
            if let t = logTime(l) { out.append(t) }
        }
        return out
    }

    /// Like Ctx.drone, without a NOTE line per command (for bursts).
    static func quietDrone(_ c: Ctx, _ command: String) {
        let sock = socket(AF_INET, SOCK_DGRAM, 0)
        defer { close(sock) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = c.args.ctrl.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bytes = Array(command.utf8)
        _ = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(sock, bytes, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    static func paramSetCount(_ c: Ctx, name: String) -> Int {
        droneLog(c).filter { $0.contains("PARAM_SET \(name)=") }.count
    }

    /// Wraps ParameterStore.send so the test sees every PARAM_SET the app sends.
    final class SendTap {
        var paramSets: [(name: String, value: Float, armed: Bool)] = []
    }

    static func tapParamSets(_ c: Ctx) -> SendTap {
        let tap = SendTap()
        let original = c.link.params.send
        let vehicle = c.vehicle
        c.link.params.send = { (m: MAVLinkMessage) in
            if let ps = m as? MAV.ParamSet {
                tap.paramSets.append((MAVString.decode(ps.paramId), ps.paramValue, vehicle.armed))
            }
            original?(m)
        }
        return tap
    }

    static func autoBackupCount(_ c: Ctx) -> Int {
        c.link.params.savedFiles().filter { ParameterStore.isAutoBackup($0) }.count
    }

    // MARK: P-11 armed guard in ParameterStore

    static func paramArmedGuard(_ c: Ctx) {
        guard c.connectAndWaitForVehicle(), c.waitParams() else { return }
        let tap = tapParamSets(c)
        let p = c.link.params
        let name = "SR6_EXTRA1"
        let old: Float = p.params[name]?.value ?? 0
        // disarmed: a plain set works
        p.set(name, old + 1)
        c.check("disarmed set is confirmed", c.waitUntil(5) { p.params[name]?.value == old + 1 && p.pendingNames.isEmpty } != nil,
                p.banner ?? "nil")
        // armed from the RC transmitter while (say) a confirmation dialog is open
        c.drone("arm 1")
        c.check("vehicle reports armed", c.waitUntil(5) { c.vehicle.armed } != nil)
        let sentBefore = tap.paramSets.count
        let backupsBefore = autoBackupCount(c)
        p.set(name, old + 2)
        c.check("P-11 set() refused while armed (nothing sent)", tap.paramSets.count == sentBefore && !p.pendingNames.contains(name),
                "sent=\(tap.paramSets.count - sentBefore) banner=\(p.banner ?? "nil")")
        c.check("P-11 set() banner explains why", (p.banner ?? "").lowercased().contains("armed"), p.banner ?? "nil")
        let queued = p.setMany([name: old + 3, "SR6_EXT_STAT": 5], reason: "nc-armed")
        c.check("P-11 setMany() returns false while armed", queued == false)
        c.check("P-11 setMany() queues and sends nothing", p.queuedWrites == 0 && tap.paramSets.count == sentBefore,
                "queued=\(p.queuedWrites) sent=\(tap.paramSets.count - sentBefore)")
        c.check("P-11 refused setMany() writes no auto-backup", autoBackupCount(c) == backupsBefore,
                "\(backupsBefore) -> \(autoBackupCount(c))")
        // the empty write and a NaN-only write while armed: refused as well, never a crash
        c.check("setMany([:]) while armed is refused", p.setMany([:]) == false)
        c.check("setMany([NaN]) while armed is refused", p.setMany([name: .nan]) == false)
        // allowArmed: explicit opt-in still works
        p.set(name, old + 4, allowArmed: true)
        c.check("set(allowArmed: true) is sent and confirmed while armed",
                c.waitUntil(5) { p.params[name]?.value == old + 4 && p.pendingNames.isEmpty } != nil, p.banner ?? "nil")
        c.check("setMany(allowArmed: true) returns true", p.setMany([name: old], reason: "nc-armed", allowArmed: true))
        c.waitUntil(5) { p.params[name]?.value == old && p.pendingNames.isEmpty && p.queuedWrites == 0 }
        c.check("setMany(allowArmed: true) confirmed", p.params[name]?.value == old, "\(String(describing: p.params[name]?.value))")
        // disarm: writes work again (the guard is live, not latched)
        c.drone("arm 0")
        c.check("vehicle reports disarmed", c.waitUntil(5) { !c.vehicle.armed } != nil)
        p.set(name, old + 1)
        c.check("set works again after disarm", c.waitUntil(5) { p.params[name]?.value == old + 1 && p.pendingNames.isEmpty } != nil,
                p.banner ?? "nil")
        p.set(name, old)
        c.waitUntil(5) { p.pendingNames.isEmpty }
        let armedSends = tap.paramSets.filter { $0.armed }.map { $0.name }
        c.note("PARAM_SETs sent while armed (only the allowArmed ones expected): \(armedSends)")
        c.check("only allowArmed writes went out while armed", armedSends.allSatisfy { $0 == name } && armedSends.count <= 4,
                "\(armedSends)")
    }

    /// NT-01: a bulk write queued while disarmed keeps draining after the vehicle arms.
    static func paramArmedMidQueue(_ c: Ctx) {
        guard c.connectAndWaitForVehicle(), c.waitParams() else { return }
        let tap = tapParamSets(c)
        let p = c.link.params
        var values: [String: Float] = [:]
        for i in 0..<300 {
            let n = String(format: "TEST_P%03d", i)
            if let cur = p.params[n]?.value, cur.isFinite { values[n] = cur + 1 }
        }
        c.check("200+ writes prepared", values.count >= 200, "\(values.count)")
        c.check("setMany accepted while disarmed", p.setMany(values, reason: "nc-midqueue"))
        c.drone("arm 1") // the pilot arms from the transmitter while the restore is still running
        c.check("vehicle reports armed", c.waitUntil(5) { c.vehicle.armed } != nil)
        let queuedAtArm = p.queuedWrites
        let sentAtArm = tap.paramSets.count
        c.pump(3)
        let afterArm = tap.paramSets.filter { $0.armed }.count
        c.note("queued at arm=\(queuedAtArm) sent at arm=\(sentAtArm) sent while armed=\(afterArm) queued now=\(p.queuedWrites)")
        c.check("NT-01: no queued PARAM_SET is sent after the vehicle armed", afterArm == 0,
                "\(afterArm) PARAM_SETs went out while armed; queue \(queuedAtArm) -> \(p.queuedWrites)")
        c.check("NT-01: the pilot is told the rest was not written", (p.banner ?? "").lowercased().contains("armed"),
                p.banner ?? "nil")
        c.drone("arm 0")
        c.waitUntil(20) { p.queuedWrites == 0 && p.pendingNames.isEmpty }
    }

    // MARK: P-07 Restore filter + META

    static func restoreFilter(_ c: Ctx) {
        guard c.connectAndWaitForVehicle(), c.waitParams() else { return }
        let p = c.link.params
        c.waitUntil(5) { !p.metadata.isEmpty }
        // the snapshot carries the vehicle identity
        guard let url = try? p.save(note: "nc snapshot") else { return c.check("snapshot saved", false) }
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let meta = p.readSnapshotMeta(url)
        c.check("P-07 #META written (fw, sysid, frame_class)",
                meta["fw"] == "ArduCopter" && meta["sysid"] == "1" && meta["frame_class"] == "1", "\(meta)")
        c.check("P-07 #META comes before the first parameter line",
                (text.split(separator: "\n").firstIndex { $0.hasPrefix("#META:") } ?? 99) < 3, String(text.prefix(160)))
        c.check("P-07 snapshot reloads with 0 differences", p.differences(from: ParamFile.parse(text)).changes.isEmpty)
        // a snapshot of ANOTHER vehicle: different sysid + device ids + counters + one real setting
        var other = ParamFile.parse(text)
        let idName = p.params["MAV_SYSID"] != nil ? "MAV_SYSID" : "SYSID_THISMAV" // 4.7 : before
        c.note("system id parameter: \(idName)")
        other[idName] = 7
        other["COMPASS_DEV_ID"] = 11111
        other["INS_ACC_ID"] = 22222
        other["INS_GYR_ID"] = 33333
        other["BARO1_DEVID"] = 44444
        other["STAT_RUNTIME"] = 99999
        other["STAT_BOOTCNT"] = 99
        other["FORMAT_VERSION"] = 1
        other["ATC_RAT_RLL_P"] = 0.2
        let otherText = ParamFile.format(other, note: "other airframe", meta: ["fw": "ArduCopter", "sysid": "7", "frame_class": "2"])
        let otherURL = p.paramsDirectory.appendingPathComponent("nc-other-vehicle.param")
        try? otherText.write(to: otherURL, atomically: true, encoding: .utf8)
        let om = p.readSnapshotMeta(otherURL)
        c.check("P-07 other snapshot's META parsed", om["sysid"] == "7" && om["frame_class"] == "2", "\(om)")
        // mirror of BackupsPage.reload() + restorable(_:)
        guard let values = p.readSnapshot(otherURL) else { return c.check("other snapshot readable", false) }
        let diff = p.differences(from: values)
        let restorable = diff.changes.filter { p.isRestorable($0.name) }
        let names = Set(restorable.map { $0.name })
        c.note("differences \(diff.changes.map { $0.name }) -> restorable \(names.sorted())")
        for n in [idName, "COMPASS_DEV_ID", "INS_ACC_ID", "INS_GYR_ID", "BARO1_DEVID", "STAT_RUNTIME", "STAT_BOOTCNT",
                  "FORMAT_VERSION"] {
            c.check("P-07 \(n) never in the restore set", !names.contains(n))
        }
        c.check("P-07 a real setting (ATC_RAT_RLL_P) is still restored", names == ["ATC_RAT_RLL_P"], "\(names.sorted())")
        // write it the way the Restore button does and watch the wire
        let tap = tapParamSets(c)
        var out: [String: Float] = [:]
        for d in restorable { out[d.name] = d.file }
        c.check("restore queued", p.setMany(out, reason: "restore"))
        c.waitUntil(8) { p.queuedWrites == 0 && p.pendingNames.isEmpty }
        let sent = Set(tap.paramSets.map { $0.name })
        c.check("P-07 only ATC_RAT_RLL_P went over the link", sent == ["ATC_RAT_RLL_P"], "\(sent.sorted())")
        c.check("\(idName) on the vehicle unchanged", p.params[idName]?.value == 1)
        c.check("vehicle still linked after the restore", c.vehicle.heartbeatAlive && c.vehicle.systemID == 1)
        // every read-only parameter in the 4.7.3 metadata is excluded
        let ro = p.metadata.filter { $0.value.readOnly }.map { $0.key }
        let leaked = ro.filter { p.isRestorable($0) }
        c.check("P-07 every metadata read-only parameter is excluded", !ro.isEmpty && leaked.isEmpty,
                "ro=\(ro.count) leaked=\(leaked.sorted().prefix(10))")
        // malformed / hostile snapshot files never crash and never write identity
        let weird = "#META: sysid=;;=x;fw\n#META: sysid=9\nSYSID_THISMAV,nan\nATC_RAT_RLL_P,inf\nATC_RAT_RLL_I,1e40\n,5\nNO_VALUE\n"
            + "TOO_LONG_PARAMETER_NAME_X,1\nATC_RAT_RLL_D , 0.004 \nATC_RAT_PIT_P\t0.2\n"
        let wURL = p.paramsDirectory.appendingPathComponent("nc-weird.param")
        try? weird.write(to: wURL, atomically: true, encoding: .utf8)
        let wm = p.readSnapshotMeta(wURL)
        c.note("weird META -> \(wm)")
        c.check("malformed META: only the first #META line counts; malformed pairs dropped", wm.isEmpty, "\(wm)")
        let wv = p.readSnapshot(wURL) ?? [:]
        c.note("weird values -> \(wv)")
        c.check("malformed values: non-finite and over-long lines dropped", wv.values.allSatisfy { $0.isFinite }
                    && wv["SYSID_THISMAV"] == nil && wv["TOO_LONG_PARAMETER_NAME_X"] == nil, "\(wv)")
        try? FileManager.default.removeItem(at: otherURL)
        try? FileManager.default.removeItem(at: wURL)
        try? FileManager.default.removeItem(at: url)
    }

    /// NT-02: device-id parameters that the metadata does not mark read-only (COMPASS_PRIOn_ID ...) are restored.
    static func restoreDeviceIDParams(_ c: Ctx) {
        guard c.connectAndWaitForVehicle(), c.waitParams() else { return }
        let p = c.link.params
        c.waitUntil(5) { !p.metadata.isEmpty }
        let idLike = p.metadata.keys.filter { (n: String) -> Bool in
            n.hasPrefix("COMPASS_PRIO") && n.hasSuffix("_ID")
        }.sorted()
        let leaked = idLike.filter { p.isRestorable($0) }
        c.note("device-id parameters that a restore would write: \(leaked)")
        c.check("NT-02: COMPASS_PRIOn_ID (board-specific compass device ids) are not restored", leaked.isEmpty, "\(leaked)")
        let other: [String: Float] = ["COMPASS_PRIO1_ID": 11111]
        let d = p.differences(from: other).changes.filter { p.isRestorable($0.name) }
        c.check("NT-02: a snapshot from another board does not write COMPASS_PRIO1_ID", d.isEmpty, "\(d.map { $0.name })")
    }

    // MARK: P-09 non-finite / huge setup parameters

    static func paramNaNSetup(_ c: Ctx) {
        guard c.connectAndWaitForVehicle(), c.waitParams() else { return }
        let p = c.link.params
        let names = ["FRAME_CLASS", "FRAME_TYPE", "SERVO_BLH_RVMASK", "AUTOTUNE_AXES", "AUTOTUNE_AGGR", "ACRO_RP_RATE",
                     "ACRO_Y_RATE", "ANGLE_MAX"]
        var shown: [String] = []
        for n in names { shown.append("\(n)=\(String(describing: p.params[n]?.value))") }
        c.note("from vehicle: \(shown.joined(separator: " "))")
        c.check("fault active: FRAME_CLASS is non-finite or huge",
                (p.params["FRAME_CLASS"]?.value).map { !$0.isFinite || abs($0) > 1e6 } ?? false)
        // real app code
        let meta = p.snapshotMeta()
        c.check("P-09 snapshotMeta omits a non-finite / huge FRAME_CLASS", meta["frame_class"] == nil, "\(meta)")
        c.check("snapshotMeta still has fw + sysid", meta["fw"] != nil && meta["sysid"] == "1", "\(meta)")
        guard let url = try? p.save() else { return c.check("save() with bad values", false) }
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let back = ParamFile.parse(text)
        c.check("saved file reloads only finite values", back.values.allSatisfy { $0.isFinite })
        c.check("saved file reloads with 0 differences", p.differences(from: back).changes.isEmpty,
                "\(p.differences(from: back).changes.map { $0.name })")
        try? FileManager.default.removeItem(at: url)
        // the Academy AutoTune write + Rates write go through setMany: the non-finite current values must not matter
        let tap = tapParamSets(c)
        c.check("setMany with finite values while the vehicle holds NaN/inf", p.setMany(["AUTOTUNE_AXES": 7, "ACRO_RP_RATE": 360]))
        c.waitUntil(5) { p.queuedWrites == 0 }
        c.check("both writes sent", Set(tap.paramSets.map { $0.name }) == ["AUTOTUNE_AXES", "ACRO_RP_RATE"],
                "\(tap.paramSets.map { $0.name })")
        c.waitUntil(5) { p.pendingNames.isEmpty }
        // the agent report formats every value (NaN/inf/huge) without trapping and lists messages oldest first
        c.drone("text 6 NC-REPORT-A")
        c.pump(0.3)
        c.drone("text 6 NC-REPORT-B")
        c.pump(0.3)
        c.drone("text 6 NC-REPORT-C")
        c.waitUntil(3) { c.vehicle.messages.contains { $0.text == "NC-REPORT-C" } }
        let md = AgentReportExporter.markdown(vehicle: c.vehicle, params: p, history: c.link.history)
        c.check("agent report built with NaN/inf/huge parameters", md.contains("## 6. Parameter snapshot") && md.contains("FRAME_CLASS,"))
        let ia = md.range(of: "NC-REPORT-A")?.lowerBound, ib = md.range(of: "NC-REPORT-B")?.lowerBound
        let ic = md.range(of: "NC-REPORT-C")?.lowerBound
        c.check("agent report: STATUSTEXT oldest first", ia != nil && ib != nil && ic != nil && ia! < ib! && ib! < ic!)
        c.check("agent report delta % never traps", AgentReportExporter.deltaPercent(.nan, 1) != ""
                    && AgentReportExporter.deltaPercent(.infinity, 1) != "" && AgentReportExporter.deltaPercent(0, 0) == "0.0"
                    && AgentReportExporter.deltaPercent(0, 1) == "n/a")
        if let u = try? AgentReportExporter.create(vehicle: c.vehicle, params: p, history: c.link.history) {
            c.check("agent report file written", FileManager.default.fileExists(atPath: u.path), u.lastPathComponent)
            try? FileManager.default.removeItem(at: u)
        } else {
            c.check("agent report file written", false)
        }
        // mirrors of the fixed view expressions, fed the real values from the vehicle
        let fc = finiteInt(p.params["FRAME_CLASS"]?.value) ?? 1        // MotorDirectionPage.frameClass / MotorTestPage
        let ft = finiteInt(p.params["FRAME_TYPE"]?.value) ?? 1         // MotorDirectionPage.frameType
        let mask = finiteUInt32(p.params["SERVO_BLH_RVMASK"]?.value) ?? 0 // MotorDirectionPage.liveMask
        let axes = finiteInt(p.params["AUTOTUNE_AXES"]?.value)         // AutoTuneTab.loadFromParams
        c.check("P-09 motor-direction / academy expressions survive", true, "fc=\(fc) ft=\(ft) mask=\(mask) axes=\(String(describing: axes))")
        // AutoTuneTab.loadFromParams AUTOTUNE_AGGR clamp
        let g = p.params["AUTOTUNE_AGGR"]?.value ?? 0.1
        let aggr = min(0.10, max(0.05, (Double(g) * 100).rounded() / 100))
        c.check("AutoTune aggressiveness clamp stays finite in 0.05...0.10", aggr.isFinite && aggr >= 0.05 && aggr <= 0.10, "\(aggr)")
        // CLI get/dump formatting (SetupCLIPage.fmt = ParamFile.formatValue)
        var lines: [String] = []
        for n in names { lines.append("\(n) = \(ParamFile.formatValue(p.params[n]?.value ?? 0))") }
        c.check("CLI dump lines format every value", lines.count == names.count, lines.joined(separator: "; "))
        // RatesPage.loadFromVehicle + the curve label: reported separately (probe:nc_bug_rates_label_*)
        let rp = Double(p.params["ACRO_RP_RATE"]?.value ?? 360), y = Double(p.params["ACRO_Y_RATE"]?.value ?? 202.5)
        let top = max(rp, y, 1)
        c.note("RatesPage curve label would evaluate Int(\(top)) (traps when not finite or > Int.max: NT-03)")
    }

    // MARK: BUG-037 round 3 STATUSTEXT publish

    static func statustextBurst(_ c: Ctx) {
        guard c.connectAndWaitForVehicle() else { return }
        c.pump(2)
        // a single message after a quiet spell shows (almost) at once
        let t0 = Date()
        c.drone("text 6 NC-QUIET")
        let quiet = c.waitUntil(2) { c.vehicle.messages.first?.text == "NC-QUIET" }
        c.metric("quiet_message_latency_s", quiet.map { String(format: "%.2f", $0) } ?? "never")
        c.check("message after a quiet spell shown within 0.6 s", quiet != nil && quiet! < 0.6, "\(String(describing: quiet)) t0=\(t0)")
        // burst of 450 numbered messages
        let seqBefore = c.vehicle.messageSequence
        let countBefore = c.vehicle.messageCounts["STATUSTEXT"] ?? 0
        let n = 450
        var lastSent = Date()
        for i in 0..<n {
            quietDrone(c, "text 6 NC-\(String(format: "%04d", i))")
            lastSent = Date()
            if i % 25 == 24 { c.pump(0.02) } else { usleep(1500) }
        }
        let last = String(format: "NC-%04d", n - 1)
        let tail = c.waitUntil(3) { c.vehicle.messages.first?.text == last }
        let tailLatency = tail.map { _ in Date().timeIntervalSince(lastSent) }
        c.metric("burst_tail_latency_s", tailLatency.map { String(format: "%.2f", $0) } ?? "never")
        c.check("newest message of the burst shown within 1.5 s", tailLatency != nil && tailLatency! <= 1.5,
                "\(String(describing: tailLatency)) first=\(c.vehicle.messages.first?.text ?? "nil")")
        c.pump(1.2)
        let msgs = c.vehicle.messages
        c.check("message list bounded by maxMessages", msgs.count <= VehicleModel.maxMessages, "\(msgs.count)")
        var nums: [Int] = []
        for m in msgs where m.text.hasPrefix("NC-") {
            if let k = Int(m.text.dropFirst(3)) { nums.append(k) }
        }
        let ordered = zip(nums, nums.dropFirst()).allSatisfy { $0 > $1 }
        c.check("newest first, strictly ordered", ordered, "first=\(nums.prefix(5)) last=\(nums.suffix(5))")
        let received = (c.vehicle.messageCounts["STATUSTEXT"] ?? 0) - countBefore
        let published = c.vehicle.messageSequence - seqBefore
        c.note("drone->app STATUSTEXT received=\(received) messageSequence +\(published) kept=\(nums.count)")
        c.check("messageSequence counts every received STATUSTEXT (badge never skips)", published == received,
                "seq +\(published) vs received \(received)")
        let gaps = zip(nums, nums.dropFirst()).filter { $0 - $1 != 1 }.count
        c.check("the kept tail has no holes (nothing lost between publishes)",
                gaps == 0 || received < n, "gaps=\(gaps) received=\(received)/\(n)")
        c.check("the kept window is the newest messages", nums.first == n - 1, "\(String(describing: nums.first))")
        // after the flood the next quiet message is again immediate
        c.pump(1.5)
        c.drone("text 6 NC-AFTER")
        let after = c.waitUntil(2) { c.vehicle.messages.first?.text == "NC-AFTER" }
        c.check("message after the burst shown within 0.6 s", after != nil && after! < 0.6, "\(String(describing: after))")
    }

    // MARK: ExpressLRS backup of the 4G link

    /// Commands the drone got since `mark`, as "main" / "backup".
    private static func commandLinks(_ c: Ctx, _ id: Int, after mark: Int) -> [String] {
        droneLog(c).dropFirst(mark).filter { $0.contains("COMMAND_LONG \(id) via ") }
            .map { $0.contains(" via backup ") ? "backup" : "main" }
    }

    /// --backup-port P  --case loss|up|late|none|flap|mission|disconnect   (link 4g = TCP, 4gudp = UDP)
    static func backupLink(_ c: Ctx) {
        let test = c.args.extra["case"] ?? "loss"
        let expected: BackupLinkStatus = c.args.extra["no-id"] == nil ? .ready : .unverified
        let usable: (Ctx) -> Bool = { $0.link.backupStatus == expected }
        let port = UInt16(c.args.extra["backup-port"] ?? "14555") ?? 14555
        c.link.recordTLog = false
        if test == "late" { c.drone("link main off") }
        c.pump(0.2)
        c.link.connect(kind: .cellular4G, host: c.args.host, port: c.args.port, localPort: c.args.localPort, bleDevice: nil,
                       useUDP: c.args.extra["link"] == "4gudp",
                       backup: BackupLink(host: "127.0.0.1", port: port, localPort: c.args.localPort))
        if test == "late" {
            // 4G has no signal at the start: the backup alone has to bring the vehicle up, 4G joins later
            let up = c.waitUntil(16) { c.vehicle.heartbeatAlive && c.link.backupStatus == .inUse }
            c.check("vehicle comes up over ExpressLRS alone", up != nil, "\(String(describing: up)) \(c.link.backupStatus)")
            c.drone("link main on")
            let back = c.waitUntil(45) { usable(c) }
            c.check("goes to 4G once it is steady", back != nil && c.vehicle.heartbeatAlive, "\(String(describing: back))")
            c.check("a vehicle is still locked", c.vehicle.systemID == 1)
            c.link.disconnect()
            return
        }
        let t = c.waitUntil(8) { c.vehicle.heartbeatAlive && c.vehicle.systemID != nil }
        c.check("vehicle heartbeat over 4G", t != nil, c.link.state.description)
        guard t != nil else { return }
        if test == "none" { c.drone("link backup off") }
        c.pump(4)
        if test == "none" {
            c.check("backup shown as not ready", c.link.backupStatus == .waiting(nil), "\(c.link.backupStatus)")
            c.drone("link main off")
            c.pump(9)
            c.check("no switch to a silent backup", c.link.backupStatus == .waiting(nil), "\(c.link.backupStatus)")
            c.check("heartbeat loss is shown", !c.vehicle.heartbeatAlive)
            c.drone("link main on")
            let r = c.waitUntil(25) { c.vehicle.heartbeatAlive }
            c.check("4G recovers by itself", r != nil, "\(String(describing: r))")
            c.link.disconnect()
            return
        }
        c.check("backup ready while 4G carries the traffic", usable(c), "\(c.link.backupStatus)")
        c.check("parameters loaded over 4G", c.waitParams(timeout: 30))
        var aliveAllTheTime = true
        let watch: AnyCancellable = c.vehicle.$heartbeatAlive.dropFirst().sink { if !$0 { aliveAllTheTime = false } }
        defer { watch.cancel() }

        if test == "up" {
            // telemetry still arrives over 4G, commands do not get up
            c.drone("link up off")
            c.pump(0.3)
            let mark = droneLog(c).count
            let start = Date()
            c.link.commands.arm(true)
            let armed = c.waitUntil(15) { c.vehicle.armed }
            c.check("the command arrives over ExpressLRS", armed != nil, "\(String(describing: armed))")
            c.metric("command_after_s", String(format: "%.1f", Date().timeIntervalSince(start)))
            let sent = commandLinks(c, 400, after: mark)
            c.check("and only over it", !sent.isEmpty && !sent.contains("main"), "\(sent)")
            c.check("backup in use", c.link.backupStatus == .inUse)
            c.drone("link up on")
            let early = c.waitUntil(20) { c.link.backupStatus != .inUse }
            c.check("does not go straight back to a link that lost commands", early == nil, "\(String(describing: early))")
            let back = c.waitUntil(25) { usable(c) }
            c.check("goes back after the hold time", back != nil, "\(String(describing: back))")
            c.link.disconnect()
            return
        }

        if test == "mission" {
            // 4G dies in the middle of an upload; the vehicle goes on asking there and cancels after 8 s
            var items = [MissionItem(frame: MAVFrame.global, latitude: -35.3632, longitude: 149.1652, altitude: 584)]
            for i in 1..<300 { items.append(MissionItem(latitude: -35.36 + Double(i) * 1e-5, longitude: 149.165, altitude: 30)) }
            c.link.mission.setItems(.mission, items)
            c.link.mission.write(.mission)
            c.pump(1)
            c.check("the upload is running", c.link.mission.busy != nil)
            c.drone("link main off")
            let done = c.waitUntil(75) { c.link.mission.busy == nil }
            c.check("the upload ends over ExpressLRS", done != nil && (c.link.mission.banner ?? "").contains("accepted"),
                    "\(String(describing: done)) \(c.link.mission.banner ?? "nil")")
            c.check("backup in use", c.link.backupStatus == .inUse)
            c.check("the vehicle has the whole mission", droneLog(c).contains { $0.contains("mission type 0 stored: 300 items") })
            c.link.disconnect()
            return
        }
        if test == "disconnect" {
            // a command waits in the dead connection when the pilot disconnects: it must not arrive later
            c.drone("link main off")
            c.pump(0.5)
            c.link.commands.arm(true)
            c.pump(2)
            c.link.disconnect()
            c.pump(2)
            c.drone("link main on")
            c.pump(1.5)
            c.check("the old command never arrives", commandLinks(c, 400, after: 0).isEmpty, "\(commandLinks(c, 400, after: 0))")
            c.check("the dead connection was dropped", droneLog(c).contains { $0.contains("connection reset") })
            return
        }

        // loss / flap: 4G dies without a close, exactly like a dead cell
        let params = c.link.params.params.count
        let start = Date()
        var mark = droneLog(c).count
        c.drone("link main off")
        c.pump(1)
        c.link.commands.arm(true) // sent into the dead 4G link
        let switched = c.waitUntil(8) { c.link.backupStatus == .inUse }
        c.check("switches to ExpressLRS within 6 s", switched != nil && Date().timeIntervalSince(start) < 6.5,
                String(format: "%.1f", Date().timeIntervalSince(start)))
        let armed = c.waitUntil(10) { c.vehicle.armed }
        c.check("the pending command arrives over ExpressLRS", armed != nil, "\(String(describing: armed))")
        c.check("the HUD never lost the vehicle", aliveAllTheTime)
        let attitudes = c.vehicle.messageCounts["ATTITUDE"] ?? 0
        c.pump(2)
        c.check("telemetry flows over ExpressLRS", (c.vehicle.messageCounts["ATTITUDE"] ?? 0) > attitudes + 3)
        c.check("parameters are kept", c.link.params.params.count == params, "\(c.link.params.params.count) of \(params)")
        // a newer command over ExpressLRS; the old one still waits in the dead connection and must never arrive
        c.link.commands.arm(false)
        c.check("a command during the outage works", c.waitUntil(6) { !c.vehicle.armed } != nil)
        if test == "flap" {
            for _ in 0..<2 {
                c.drone("link main on"); c.pump(6)
                c.drone("link main off"); c.pump(5)
            }
            c.check("short visits of 4G do not switch back", c.link.backupStatus == .inUse, "\(c.link.backupStatus)")
        }
        mark = droneLog(c).count
        c.drone("link main on")
        let back = c.waitUntil(45) { usable(c) }
        c.check("goes back to 4G once it is steady", back != nil, "\(String(describing: back))")
        c.metric("back_after_s", back.map { String(format: "%.1f", $0) } ?? "never")
        c.check("4G was steady for 10 s first", (back ?? 0) > 8, "\(String(describing: back))")
        if c.args.extra["link"] != "4gudp" {
            let end = droneLog(c).first { $0.contains("after the outage") } ?? "-" // the one with the unanswered command
            c.check("the dead connection was dropped, not closed politely", end.contains("connection reset"), end)
        }
        c.check("no old command came out of the dead connection", commandLinks(c, 400, after: mark).isEmpty && !c.vehicle.armed,
                "\(commandLinks(c, 400, after: mark))")
        mark = droneLog(c).count
        c.link.commands.arm(true)
        c.check("commands work over 4G again", c.waitUntil(6) { c.vehicle.armed } != nil)
        c.check("and go over 4G only", commandLinks(c, 400, after: mark) == ["main"], "\(commandLinks(c, 400, after: mark))")
        c.check("the HUD never lost the vehicle until the end", aliveAllTheTime)
        // ExpressLRS out of range while 4G works: nothing happens
        c.drone("link backup off")
        let gone = c.waitUntil(8) { c.link.backupStatus == .waiting(nil) }
        c.check("a lost backup is shown, 4G goes on", gone != nil && c.vehicle.heartbeatAlive)
        c.link.disconnect()
        c.pump(0.5)
        c.check("disconnect ends both links", c.link.backupStatus == .off && !c.link.state.isActive, "\(c.link.state.description)")
    }

    // MARK: audit 2026-12-27

    /// A TCP port that is open while the vehicle still boots: no reconnects.
    static func tcpQuietPort(_ c: Ctx) {
        c.link.recordTLog = false
        c.link.connect(kind: .tcp, host: c.args.host, port: c.args.port, bleDevice: nil)
        c.pump(14)
        c.check("connected", c.link.state.isActive, c.link.state.description)
        c.check("one connection, never restarted", tcpAccepts(c).count == 1, "\(tcpAccepts(c))")
        c.link.disconnect()
    }

    /// CA-01: --link tcp|4g  --tap N: ARM and "Fly here" N s after the path died; it comes back 25 s later.
    static func lateCommand(_ c: Ctx) {
        let tap = Double(c.args.extra["tap"] ?? "3") ?? 3
        c.link.recordTLog = false
        c.link.connect(kind: c.args.extra["link"] == "4g" ? .cellular4G : .tcp, host: c.args.host, port: c.args.port, bleDevice: nil)
        c.check("vehicle heartbeat", c.waitUntil(8) { c.vehicle.heartbeatAlive && c.link.commands.isAttached } != nil)
        c.check("parameters loaded", c.waitParams(timeout: 30))
        let mark = droneLog(c).count
        let late = { droneLog(c).dropFirst(mark).filter { $0.contains("COMMAND_LONG 400") || $0.contains("guided") || $0.contains("goto") } }
        c.drone("link main off")
        c.pump(tap)
        let start = Date()
        c.link.commands.arm(true)
        c.link.mission.guidedGoTo(GeoPoint(latitude: -35.36, longitude: 149.17), altitude: 20)
        let gaveUp = c.waitUntil(20) { (c.link.commands.lastResult ?? "").contains("no answer") }
        c.check("the app says that there was no answer", gaveUp != nil, "\(c.link.commands.lastResult ?? "nil")")
        c.metric("no_answer_after_s", String(format: "%.1f", Date().timeIntervalSince(start)))
        c.pump(max(0, 25 - Date().timeIntervalSince(start)))
        c.drone("link main on")
        let back = c.waitUntil(25) { c.vehicle.heartbeatAlive }
        c.check("telemetry comes back by itself", back != nil, "\(String(describing: back))")
        c.pump(6)
        c.check("nothing from before arrives late", late().isEmpty && !c.vehicle.armed, "\(late())")
        c.link.commands.arm(true)
        c.check("a new command works", c.waitUntil(6) { c.vehicle.armed } != nil)
        c.link.disconnect()
    }

    /// CA-03 / CA-09: "Fly here" during an upload, and an upload that is broken off.
    static func missionGuidedMix(_ c: Ctx) {
        guard c.connectAndWaitForVehicle() else { return }
        c.check("parameters loaded", c.waitParams(timeout: 30))
        var items = [MissionItem(frame: MAVFrame.global, latitude: -35.3632, longitude: 149.1652, altitude: 584)]
        for i in 1..<300 { items.append(MissionItem(latitude: -35.36 + Double(i) * 1e-5, longitude: 149.165, altitude: 30)) }
        c.link.mission.setItems(.mission, items)
        c.link.mission.write(.mission)
        c.pump(0.3)
        c.check("the upload is running", c.link.mission.busy != nil)
        let sent = c.link.mission.guidedGoTo(GeoPoint(latitude: -35.36, longitude: 149.17), altitude: 20)
        c.check("Fly here is refused during the upload", !sent && c.link.mission.banner == MissionStore.busyText, c.link.mission.banner ?? "nil")
        let done = c.waitUntil(60) { c.link.mission.busy == nil }
        c.check("the upload is complete", done != nil && (c.link.mission.banner ?? "").contains("accepted"), c.link.mission.banner ?? "nil")
        c.check("the vehicle has the whole mission", droneLog(c).contains { $0.contains("mission type 0 stored: 300 items") })
        c.check("Fly here works again", c.link.mission.guidedGoTo(GeoPoint(latitude: -35.36, longitude: 149.17), altitude: 20))
        c.pump(1)
        c.link.mission.write(.mission)
        c.pump(0.2)
        c.check("the second upload is running", c.link.mission.busy != nil)
        c.link.disconnect()
        c.check("a broken-off upload is reported", (c.link.mission.banner ?? "").contains("interrupted")
                && (c.link.mission.banner ?? "").contains("do not start Auto"), c.link.mission.banner ?? "nil")
        c.check("and nothing is busy", c.link.mission.busy == nil)
    }

    /// CA-04: another copter with the same system ID and type answers on the backup link.
    static func backupOther(_ c: Ctx) {
        c.link.recordTLog = false
        c.link.connect(kind: .cellular4G, host: c.args.host, port: c.args.port, localPort: c.args.localPort, bleDevice: nil,
                       backup: BackupLink(host: "127.0.0.1", port: UInt16(c.args.extra["backup-port"] ?? "14555") ?? 14555,
                                          localPort: c.args.localPort))
        c.check("vehicle heartbeat over 4G", c.waitUntil(8) { c.vehicle.heartbeatAlive && c.link.commands.isAttached } != nil)
        c.pump(9)
        c.check("the backup is refused", c.link.backupStatus.text.hasPrefix("Not used"), c.link.backupStatus.text)
        c.check("our vehicle is shown", !c.vehicle.armed && c.vehicle.customMode != 6, "\(c.vehicle.armed) \(c.vehicle.customMode)")
        c.drone("link main off")
        c.pump(1)
        c.link.commands.arm(false)
        c.pump(12)
        c.check("no switch when 4G fails", c.link.backupStatus != .inUse, "\(c.link.backupStatus)")
        c.check("the loss is shown", !c.vehicle.heartbeatAlive && !c.vehicle.armed)
        let got = droneLog(c).filter { $0.contains("OTHER VEHICLE got") && !$0.contains("COMMAND_LONG 512") }
        c.check("no command reaches the other vehicle", got.isEmpty, "\(got)")
        c.drone("link main on")
        c.check("4G recovers", c.waitUntil(25) { c.vehicle.heartbeatAlive } != nil)
        c.link.disconnect()
    }

    // MARK: P-04 4G stall watchdog

    /// --stall silent|conn  --link 4g|4gudp|tcp  --expect restart|none  --silent N  --watch S
    static func linkStall(_ c: Ctx) {
        let kindName = c.args.extra["link"] ?? "4g"
        let mode = c.args.extra["stall"] ?? "conn"
        let expectRestart = (c.args.extra["expect"] ?? "restart") == "restart"
        let kind: LinkKind = kindName == "tcp" ? .tcp : .cellular4G
        c.link.recordTLog = false
        c.link.connect(kind: kind, host: c.args.host, port: c.args.port, localPort: c.args.localPort, bleDevice: nil,
                       useUDP: kindName == "4gudp")
        let t = c.waitUntil(8) { c.vehicle.heartbeatAlive && c.vehicle.systemID != nil }
        c.check("vehicle heartbeat (\(kindName))", t != nil, c.link.state.description)
        guard t != nil else { return }
        c.pump(2)
        let acceptsBefore = tcpAccepts(c).count
        // every state change, including connecting->open pairs that land in one run-loop pass
        var states: [(Double, String)] = []
        let stallStart = Date()
        let sub: AnyCancellable = c.link.$state.dropFirst().sink { (s: LinkState) in
            states.append((Date().timeIntervalSince(stallStart), s.description))
        }
        if mode == "silent" {
            c.drone("silent \(c.args.extra["silent"] ?? "25")")
        } else {
            c.drone("stall")
        }
        // watch for 30 s: state changes and the first heartbeat after the stall
        var recovered: Double?
        var lastHB = c.vehicle.lastHeartbeat ?? Date()
        let watch = Double(c.args.extra["watch"] ?? "30") ?? 30
        while Date().timeIntervalSince(stallStart) < watch {
            c.pump(0.1)
            if let hb = c.vehicle.lastHeartbeat, hb > lastHB {
                if hb.timeIntervalSince(stallStart) > 1.5 && recovered == nil { recovered = hb.timeIntervalSince(stallStart) }
                lastHB = hb
            }
        }
        sub.cancel()
        let restarts = states.filter { $0.1.hasPrefix("Connecting") }.map { $0.0 }
        c.note("state changes: \(states.map { String(format: "%.1f s %@", $0.0, $0.1) })")
        c.metric("restarts", restarts.count)
        c.metric("recovered_s", recovered.map { String(format: "%.1f", $0) } ?? "never")
        let accepts = Array(tcpAccepts(c).dropFirst(acceptsBefore))
        if kindName != "4gudp" { c.note("new TCP connections seen by the drone at t=\(accepts)") }
        if expectRestart {
            c.check("P-04 first restart 8–11 s after the last heartbeat", (restarts.first ?? 99) >= 7.0 && (restarts.first ?? 99) <= 11.5,
                    "\(restarts)")
            let spacing = zip(restarts, restarts.dropFirst()).map { $1 - $0 }
            c.check("P-04 never more than one restart per 10 s", spacing.allSatisfy { $0 >= 9.5 }, "\(spacing)")
            if mode == "conn" {
                c.check("P-04 telemetry back within 12 s of the stall (new connection)", recovered != nil && recovered! <= 12.5,
                        "\(String(describing: recovered))")
                c.check("P-04 exactly one restart once telemetry is back", restarts.count == 1, "\(restarts)")
                c.check("drone saw exactly one new TCP connection", accepts.count == 1, "\(accepts)")
            } else {
                let secs = Double(c.args.extra["silent"] ?? "25") ?? 25
                c.check("telemetry back within 3 s after the vehicle talks again", recovered != nil && recovered! <= secs + 3.0,
                        "\(String(describing: recovered)) silent=\(secs)")
                c.check("restarts bounded while silent (≤ silent/10 + 1)", restarts.count <= Int(secs / 10) + 1, "\(restarts)")
            }
        } else {
            c.check("not restarted by the stall watchdog", restarts.isEmpty, "\(restarts)")
            c.check("drone saw no new TCP connection", accepts.isEmpty, "\(accepts)")
            c.check("NO HEARTBEAT is reported (not hidden)", !c.vehicle.heartbeatAlive)
        }
        // after the test the link still works (4G): a second stall is handled the same way
        if expectRestart && mode == "conn" {
            c.check("heartbeat alive at the end", c.vehicle.heartbeatAlive)
        }
        // disconnect stops the watchdog: no restart after disconnect
        c.link.disconnect()
        let n0 = tcpAccepts(c).count
        c.pump(11)
        c.check("no reconnect after the user disconnects", tcpAccepts(c).count == n0, "\(n0) -> \(tcpAccepts(c).count)")
    }

    // MARK: Sub depth / copter speed messages (LeftSetpointOverlay mirrors)

    static func setpointMessages(_ c: Ctx) {
        guard c.connectAndWaitForVehicle() else { return }
        c.pump(1.5)
        guard let sys = c.vehicle.systemID, let pos = c.vehicle.position else { return c.check("position known", false) }
        for depth in [-5.0, 0.0, -100.0] {
            // mirror of LeftSetpointOverlay.applyDepth
            let msg = MAV.SetPositionTargetGlobalInt(timeBootMs: 0, latInt: Int32(pos.latitude * 1e7), lonInt: Int32(pos.longitude * 1e7),
                                                     alt: Float(depth), typeMask: 4088, targetSystem: sys,
                                                     targetComponent: c.vehicle.componentID, coordinateFrame: 6)
            c.link.commands.send?(msg)
            c.pump(0.4)
            let line = droneLog(c).last { $0.contains("SET_POSITION_TARGET_GLOBAL_INT") } ?? ""
            c.check("depth \(depth): frame 6, type_mask 4088, alt \(depth) on the wire",
                    line.contains("frame=6") && line.contains("type_mask=4088") && line.hasSuffix("alt=\(depth)"), line)
        }
        // type_mask 4088 bits: x,y,z used (bits 0-2 clear), everything else ignored
        let m: UInt16 = 4088
        c.check("type_mask 4088 = position only", m & 0b111 == 0 && m & 0b1111_1111_1000 == 0b1111_1111_1000)
        // DO_CHANGE_SPEED as the card sends it (param1 1 = groundspeed, param3 -1)
        c.link.commands.command(MissionCmd.doChangeSpeed, params: [1, 5, -1, 0], label: "nc change speed")
        c.waitUntil(5) { c.link.commands.pending.isEmpty }
        let sp = droneLog(c).last { $0.contains("COMMAND_LONG 178") } ?? ""
        c.check("DO_CHANGE_SPEED p1=1 p2=5 on the wire", sp.contains("p1=1.0") && sp.contains("p2=5.0"), sp)
    }

    // MARK: P-12 mission altitude

    static func missionAltitude(_ c: Ctx) {
        let m = c.link.mission
        let home = MissionItem(frame: MAVFrame.global, command: MissionCmd.waypoint, latitude: -35.36, longitude: 149.16, altitude: 0)
        let wp = MissionItem(frame: MAVFrame.globalRelativeAlt, command: MissionCmd.waypoint, latitude: -35.361, longitude: 149.161,
                             altitude: 50)
        m.setItems(.mission, [home, wp])
        let bad: [Float] = [.nan, .infinity, -.infinity, Float("1e40") ?? .infinity, -1000.5, 10000.01, -5000, 1e9,
                            .greatestFiniteMagnitude, -.greatestFiniteMagnitude]
        for z in bad {
            var it = m.mission[1]
            it.z = z
            m.banner = nil
            m.update(.mission, index: 1, it)
            c.check("P-12 altitude \(z) refused", m.mission[1].z == 50 && (m.banner ?? "").contains("out of range"), m.banner ?? "nil")
        }
        for z: Float in [-1000, 0, 10000, 0.5, -0.0, 120] {
            var it = m.mission[1]
            it.z = z
            m.update(.mission, index: 1, it)
            c.check("P-12 altitude \(z) accepted (inside -1000...10000)", m.mission[1].z == z, "\(m.mission[1].z)")
        }
        // index edge cases never trap
        var it = m.mission[1]
        it.z = 60
        for i in [-1, 2, Int.max, Int.min] { m.update(.mission, index: i, it) }
        c.check("out-of-range index ignored", m.mission.count == 2 && m.mission[1].z == 120, "\(m.mission.map { $0.z })")
        // fence / rally go through the same check
        m.setItems(.rally, [MissionItem(frame: MAVFrame.globalRelativeAlt, command: MissionCmd.rallyPoint, latitude: -35.36,
                                        longitude: 149.16, altitude: 30, missionType: .rally)])
        var r = m.rally[0]
        r.z = .infinity
        m.update(.rally, index: 0, r)
        c.check("P-12 rally point inf altitude refused", m.rally[0].z == 30)
        // the banner text itself is built with Int(range bounds): never traps
        c.check("banner formatting ok", true, m.banner ?? "nil")
    }

    /// NT-04: the P-12 comment says "refused for every edit path", but insert / file load / addCircle keep any finite altitude.
    static func missionAltitudeOtherPaths(_ c: Ctx) {
        let m = c.link.mission
        let home = MissionItem(frame: MAVFrame.global, command: MissionCmd.waypoint, latitude: -35.36, longitude: 149.16, altitude: 0)
        m.setItems(.mission, [home])
        let wp = MissionItem(frame: MAVFrame.globalRelativeAlt, command: MissionCmd.waypoint, latitude: -35.361, longitude: 149.161,
                             altitude: 50000)
        m.insert(.mission, wp, at: 1)
        c.check("NT-04: insert() refuses altitude 50000 m", !m.mission.contains { $0.z > 10000 }, "\(m.mission.map { $0.z })")
        let file = "QGC WPL 110\n0\t1\t0\t16\t0\t0\t0\t0\t-35.36\t149.16\t584\t1\n1\t0\t3\t16\t0\t0\t0\t0\t-35.361\t149.161\t-5000\t1\n"
        let url = m.directory.appendingPathComponent("nc-alt.waypoints")
        try? file.write(to: url, atomically: true, encoding: .utf8)
        try? m.load(url)
        try? FileManager.default.removeItem(at: url)
        c.check("NT-04: a loaded .waypoints with -5000 m is refused or flagged", !m.mission.contains { $0.z < -1000 },
                "\(m.mission.map { $0.z }) banner=\(m.banner ?? "nil")")
        m.setItems(.mission, [home])
        for z: Float in [.nan, .infinity, 50000, -5000] {
            m.defaultAltitude = z
            m.banner = nil
            m.add(.mission, at: GeoPoint(latitude: -35.36, longitude: 149.16))
            m.add(.rally, at: GeoPoint(latitude: -35.36, longitude: 149.16))
            c.check("map tap with default altitude \(z) refused", m.mission.count == 1 && m.rally.isEmpty
                    && (m.banner ?? "").contains("out of range"), m.banner ?? "nil")
        }
        m.defaultAltitude = 50
        m.surveyPolygon = [GeoPoint(latitude: -35.36, longitude: 149.16), GeoPoint(latitude: -35.36, longitude: 149.162),
                           GeoPoint(latitude: -35.362, longitude: 149.162)]
        var options = SurveyGrid.Options()
        options.altitude = 50000
        c.check("survey at 50000 m refused", m.addSurvey(options: options, cameraTriggerDistance: 0) == 0 && m.mission.count == 1)
        options.altitude = 50
        c.check("survey at 50 m added", m.addSurvey(options: options, cameraTriggerDistance: 0) > 0)
    }

    /// Two neighbouring polygons of one kind were written back as a single one.
    static func fencePolygons(_ c: Ctx) {
        func v(_ count: Float, _ command: UInt16 = MissionCmd.fencePolygonInclusion) -> MissionItem {
            MissionItem(frame: MAVFrame.global, command: command, param1: count, latitude: -35.36, longitude: 149.16, altitude: 0,
                        missionType: .fence)
        }
        let ex = MissionCmd.fencePolygonExclusion
        let circle = MissionItem(frame: MAVFrame.global, command: MissionCmd.fenceCircleInclusion, param1: 80, latitude: -35.36,
                                 longitude: 149.16, altitude: 0, missionType: .fence)
        func counts(_ items: [MissionItem]) -> [Float] { MissionStore.numberFenceGroups(items).map(\.param1) }
        func check(_ name: String, _ items: [MissionItem], _ expected: [Float], writable: Bool = true) {
            c.check(name, counts(items) == expected && (MissionStore.fenceProblem(items) == nil) == writable,
                    "\(counts(items)) \(MissionStore.fenceProblem(items) ?? "ok")")
        }
        check("two inclusion polygons from a vehicle stay two", [4, 4, 4, 4, 3, 3, 3].map { v($0) }, [4, 4, 4, 4, 3, 3, 3])
        check("two of the same size stay two", [3, 3, 3, 3, 3, 3].map { v($0) }, [3, 3, 3, 3, 3, 3])
        check("drawn on the iPad", [0, 0, 0, 0].map { v($0) }, [4, 4, 4, 4])
        check("one polygon plus a new corner", [4, 4, 4, 4, 0].map { v($0) }, [5, 5, 5, 5, 5])
        check("one polygon minus a corner", [4, 4, 4].map { v($0) }, [3, 3, 3])
        check("inclusion then exclusion", [v(0), v(0), v(0), v(0, ex), v(0, ex), v(0, ex)], [3, 3, 3, 3, 3, 3])
        check("a circle ends a polygon", [v(3), v(3), v(3), circle, v(3), v(3), v(3)], [3, 3, 3, 80, 3, 3, 3])
        check("two polygons, a corner deleted: refused", [4, 4, 4, 3, 3, 3].map { v($0) }, [6, 6, 6, 6, 6, 6], writable: false)
        check("two of the same size, a corner deleted: refused", [4, 4, 4, 4, 4, 4, 4].map { v($0) }, [7, 7, 7, 7, 7, 7, 7], writable: false)
        check("two polygons, a corner added: refused", [3, 3, 3, 3, 3, 3, 0].map { v($0) }, [7, 7, 7, 7, 7, 7, 7], writable: false)
        check("two corners: refused", [0, 0].map { v($0) }, [2, 2], writable: false)
        check("empty fence can be written (clears the vehicle's)", [], [])
        check("odd counts never trap", [.nan, .infinity, -4, 2.5, 1e30].map { v($0) }, [5, 5, 5, 5, 5])
        let m = c.link.mission
        m.setItems(.fence, [v(0), v(0), v(0)])
        c.check("a drawn fence counts as unsaved", m.hasUnsavedEdits(.fence) && !m.matchesVehicle(.fence))
        m.setItems(.fence, [])
        c.check("an empty list is nothing to lose", !m.hasUnsavedEdits(.fence))
        // a saved mission with an unset yaw (NaN) is not an unsaved edit
        let place = GeoPoint(latitude: -35.36, longitude: 149.16)
        m.setItems(.mission, [])
        m.add(.mission, at: place)
        var item = m.mission[1]
        item.param4 = .nan
        m.update(.mission, index: 1, item)
        c.check("edited mission is unsaved", m.hasUnsavedEdits(.mission))
        if let url = try? m.save(name: "nc-same") {
            c.check("saved mission with NaN yaw is not", !m.hasUnsavedEdits(.mission))
            try? FileManager.default.removeItem(at: url)
        }
        m.move(.mission, index: 1, to: GeoPoint(latitude: -35.37, longitude: 149.16))
        c.check("moved after saving is unsaved again", m.hasUnsavedEdits(.mission))
    }

    // MARK: P-02 host heuristic (mirror of ConnectView.looksLikeVPNOrPrivateHost)

    /// MIRROR of App/UI/ConnectView.swift `looksLikeVPNOrPrivateHost` (a View's static func; views aren't compiled here).
    static func looksLikeVPNOrPrivateHost(_ raw: String) -> Bool {
        var h = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if h.hasPrefix("[") && h.hasSuffix("]") { h = String(h.dropFirst().dropLast()) }
        if h.hasSuffix(".ts.net") || h.hasSuffix(".local") || h == "localhost" { return true }
        let parts = h.split(separator: ".", omittingEmptySubsequences: false).compactMap { Int($0) }
        if parts.count == 4, h.split(separator: ".").count == 4, parts.allSatisfy({ (0...255).contains($0) }) {
            let a = parts[0], b = parts[1]
            return a == 10 || a == 127 || (a == 100 && (64...127).contains(b))
                || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
        }
        if h.contains(":") {
            return h == "::1" || h.hasPrefix("fc") || h.hasPrefix("fd") || h.hasPrefix("fe80")
        }
        return false
    }

    static func hostHeuristic(_ c: Ctx) {
        var private_: [String] = []
        var public_: [String] = []
        // VPN / private: no warning
        private_ += ["100.64.0.1", "100.127.255.255", "100.100.100.100", "10.0.0.1", "10.255.255.255", "172.16.0.1", "172.31.255.255"]
        private_ += ["192.168.1.10", "127.0.0.1", "localhost", "LOCALHOST", " 10.1.2.3 ", "drone.tail1234.ts.net", "DRONE.TS.NET"]
        private_ += ["pi.local", "fd7a:115c:a1e0::1", "[fd7a:115c:a1e0::1]", "FC00::1", "fe80::1", "fe80::1%en0", "::1"]
        // public / unknown: warning
        public_ += ["8.8.8.8", "100.63.255.255", "100.128.0.1", "172.15.0.1", "172.32.0.1", "192.169.0.1", "11.0.0.1"]
        public_ += ["203.0.113.5", "drone.example.com", "ts.net", "evil.ts.net.example.com", "attacker-ts.net", "2001:db8::1"]
        public_ += ["::ffff:8.8.8.8", "10.0.0", "10.0.0.1.5", "256.1.1.1", "-10.0.0.1", "10.0.0.1:5760", "0.0.0.0", "169.254.1.1"]
        public_ += ["１０.0.0.1", "local", "fdroid.example.com"]
        for h in private_ {
            c.check("P-02 '\(h)' counts as VPN/private (no warning)", looksLikeVPNOrPrivateHost(h))
        }
        for h in public_ {
            c.check("P-02 '\(h)' gets the public-host warning", !looksLikeVPNOrPrivateHost(h))
        }
        // quirks worth knowing (not failures): documented in NEW_CODE_TESTS.md
        var quirks: [String] = []
        for h in ["+10.0.0.1", "010.0.0.1", "10.0.0.1.", "fea0::1", "::ffff:10.0.0.1"] {
            quirks.append("\(h) -> \(looksLikeVPNOrPrivateHost(h) ? "private" : "warn")")
        }
        c.note("heuristic quirks: \(quirks.joined(separator: ", "))")
        c.check("empty / unicode / long input never traps", !looksLikeVPNOrPrivateHost("")
                    && !looksLikeVPNOrPrivateHost(String(repeating: "9.", count: 5000)) && !looksLikeVPNOrPrivateHost("🚁.ts"))
    }

    // MARK: LIC-03 parameter descriptions downloaded at runtime (ParamDocs.swift)

    static func paramDocsConvert(_ c: Ctx) {
        // A hand-written sample in the shape of apm.pdef.json (numbers as strings, groups, a prefixed name, junk).
        let sample = #"""
        {"json": {"version": 1},
         "": {"FRAME_CLASS": {"DisplayName": " Frame Class ", "Description": "Frame\n   class\tused", "RebootRequired": "True",
                              "Values": {"1": "Quad", "0": "Undefined", "x": "bad", "10": "Single "}, "User": "Standard"},
              "STAT_RUNTIME": {"DisplayName": "Runtime", "ReadOnly": "True", "Units": "s"}},
         "ATC_": {"ATC_RAT_RLL_P": {"DisplayName": "Roll P", "Range": {"low": "0.01", "high": "0.5"}, "Increment": "0.005",
                                    "User": "Advanced"},
                  "ATC_BAD_RANGE": {"Range": {"low": "nan", "high": "1"}, "Increment": "x"},
                  "ArduCopter:LOG_BITMASK": {"Bitmask": {"2": "B", "0": "A"}},
                  "NOT_A_DICT": 5}}
        """#
        guard let m = try? ParamDocsConverter.convert(Data(sample.utf8)) else { return c.check("sample converts", false) }
        c.check("every parameter entry converted, junk skipped", Set(m.keys) ==
                    ["FRAME_CLASS", "STAT_RUNTIME", "ATC_RAT_RLL_P", "ATC_BAD_RANGE", "LOG_BITMASK"], "\(m.keys.sorted())")
        let fc = m["FRAME_CLASS"]
        c.check("display name trimmed", fc?.displayName == "Frame Class", fc?.displayName ?? "nil")
        c.check("description whitespace collapsed", fc?.summary == "Frame class used", fc?.summary ?? "nil")
        c.check("reboot flag", fc?.rebootRequired == true)
        c.check("values sorted, numeric codes only, labels trimmed",
                fc?.values.map { "\(Int($0.code))=\($0.label)" } == ["0=Undefined", "1=Quad", "10=Single"], "\(fc?.values ?? [])")
        c.check("Standard user is not advanced", fc?.advanced == false)
        c.check("read-only + units", m["STAT_RUNTIME"]?.readOnly == true && m["STAT_RUNTIME"]?.units == "s")
        let p = m["ATC_RAT_RLL_P"]
        c.check("range and increment parsed from strings", p?.range == 0.01...0.5 && p?.increment == 0.005, "\(String(describing: p?.range))")
        c.check("advanced flag", p?.advanced == true)
        c.check("non-finite range and bad increment dropped", m["ATC_BAD_RANGE"]?.range == nil && m["ATC_BAD_RANGE"]?.increment == nil)
        c.check("vehicle prefix stripped, bitmask sorted", m["LOG_BITMASK"]?.bits.map { $0.label } == ["A", "B"])
        // not documentation at all
        c.check("non-JSON rejected", (try? ParamDocsConverter.convert(Data("<html>".utf8))) == nil)
        c.check("JSON without parameters rejected", (try? ParamDocsConverter.convert(Data(#"{"json":{"version":1}}"#.utf8))) == nil)
        // install + load through the repository, in a scratch folder (never the harness's real copies)
        let saved = ParamMetadataRepository.directoryOverride
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("paramdocs-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        ParamMetadataRepository.directoryOverride = tmp
        c.check("nothing downloaded -> empty metadata", ParamMetadataRepository.load(firmware: "ArduSub").isEmpty)
        let n = try? ParamMetadataRepository.install(firmware: "ArduSub", data: Data(sample.utf8))
        c.check("install stores and counts", n == 5 && ParamMetadataRepository.isDownloaded(firmware: "ArduSub"), "\(String(describing: n))")
        c.check("load after install", ParamMetadataRepository.load(firmware: "ArduSub")["FRAME_CLASS"]?.displayName == "Frame Class")
        c.check("a bad download does not replace good descriptions",
                (try? ParamMetadataRepository.install(firmware: "ArduSub", data: Data("{}".utf8))) == nil
                    && ParamMetadataRepository.load(firmware: "ArduSub").count == 5)
        ParamMetadataRepository.remove(firmware: "ArduSub")
        c.check("remove clears file and cache", !ParamMetadataRepository.isDownloaded(firmware: "ArduSub")
                    && ParamMetadataRepository.load(firmware: "ArduSub").isEmpty)
        c.check("URL per firmware", ParamDocsSource.url(firmware: "ArduRover")?.absoluteString
                    == "https://autotest.ardupilot.org/Parameters/Rover/apm.pdef.json"
                    && ParamDocsSource.url(firmware: "Unknown") == nil)
        try? FileManager.default.removeItem(at: tmp)
        ParamMetadataRepository.directoryOverride = saved
    }

    // MARK: P-06 InitialTune over every picker value vs the 4.7.3 metadata

    static func initialTuneRanges(_ c: Ctx) {
        let meta = ParamMetadataRepository.load(firmware: "ArduCopter")
        c.check("ArduCopter metadata loaded", meta.count > 1000, "\(meta.count)")
        let props: [Double] = stride(from: 3.0, through: 30.0, by: 0.5).map { $0 } // NoviceAcademyView AcademyBuildTab
        var outside: [String: Set<String>] = [:]
        var nonFinite: [String] = []
        var clampViolations: [String] = []
        var combos = 0
        for d in props {
            for cells in 1...14 {
                for chem in InitialTune.Chemistry.allCases {
                    combos += 1
                    let p = InitialTune.parameters(propInches: d, cells: cells, chemistry: chem)
                    for (k, v) in p {
                        if !v.isFinite { nonFinite.append("\(k)@\(d)/\(cells)S") ; continue }
                        guard let r = meta[k]?.range else { continue }
                        if v < r.lowerBound || v > r.upperBound {
                            outside[k, default: []].insert("\(d)in/\(cells)S \(chem.rawValue)")
                            if k.hasPrefix("ATC_ACCEL_") { clampViolations.append("\(k)=\(v)@\(d)") }
                        }
                    }
                    // published only for standard LiPo, and then always as a pair
                    let vmax = p["MOT_BAT_VOLT_MAX"], vmin = p["MOT_BAT_VOLT_MIN"]
                    if (vmax == nil) != (vmin == nil) || (vmax ?? 1) <= (vmin ?? 0) || (chem != .lipo && vmax != nil) {
                        clampViolations.append("battery \(cells)S \(chem.rawValue): min \(vmin ?? -1) max \(vmax ?? -1)")
                    }
                }
            }
        }
        c.metric("combos", combos)
        c.check("every picker combination gives finite values", nonFinite.isEmpty, "\(nonFinite.prefix(5))")
        c.check("P-06 ATC_ACCEL_P/R/Y_MAX inside the metadata range for every prop size", clampViolations.isEmpty,
                "\(clampViolations.prefix(5))")
        c.check("every suggestion inside the metadata range", outside.isEmpty, "\(outside.mapValues { $0.count })")
        // extreme / garbage inputs to the pure function (not reachable from the pickers): no trap
        let weird = InitialTune.parameters(propInches: 0, cells: 0, chemistry: .lipo)
        let weird2 = InitialTune.parameters(propInches: 1e9, cells: Int.max / 2, chemistry: .liIon)
        let weird3 = InitialTune.parameters(propInches: .nan, cells: -5, chemistry: .lipoHV)
        c.note("prop 0 / 0S finite=\(weird.values.allSatisfy { $0.isFinite }); prop 1e9 finite=\(weird2.values.allSatisfy { $0.isFinite }); "
               + "prop NaN finite=\(weird3.values.allSatisfy { $0.isFinite })")
        c.check("prop 0 / 0S clamps to finite values", weird.values.allSatisfy { $0.isFinite })
    }

    // MARK: NT-03 Rates page label (mirror of SetupRatesPage.curve)

    static func ratesTopLabel(_ c: Ctx, rp: Double, y: Double) {
        // RatesPage.loadFromVehicle copies ACRO_RP_RATE / ACRO_Y_RATE unchecked; RatesPage.curve then builds
        // `Text("\(Int(top)) deg/s")` with `let top = max(rpRate, yRate, 1)` on every render (SetupRatesPage.swift:166).
        let rpRate = opaque(rp), yRate = opaque(y)
        let top = max(rpRate, yRate, 1)
        let label = "\(Int(top)) deg/s"
        c.check("NT-03 Rates curve label with ACRO_RP_RATE=\(rp)", true, label)
    }

    // MARK: P-09 mirrors over many values

    static func setupFiniteExpressions(_ c: Ctx) {
        var values: [Float] = [.nan, -.nan, .infinity, -.infinity, .greatestFiniteMagnitude, -.greatestFiniteMagnitude, 1e20, -1e20]
        values += [Float(Int32.max), Float(Int32.min), 4294967296, 4294967295, -1, -0.5, -0.4, 0, -0.0, 0.5, 1.5, 7, 255]
        values += [.leastNonzeroMagnitude, .ulpOfOne, Float(Int64.max), 9.3e18]
        for v in values {
            let fc = finiteInt(opaque(v)) ?? 1
            let mask = finiteUInt32(opaque(v)) ?? 0
            // SetupView.ParamOptionRow picker label (Float(o.code))
            let label = "\(finiteInt(Float(Double(v))) ?? 0): x"
            c.check("finite helpers for \(v)", true, "fc=\(fc) mask=\(mask) \(label)")
        }
        c.check("finiteInt(Float(Int32.max)) documents the Int32 bound", finiteInt(Float(Int32.max)) == 2147483648,
                "\(String(describing: finiteInt(Float(Int32.max)))) (Float rounds Int32.max up to 2^31; still a valid Int)")
    }

    // MARK: Field CLI parsing (mirror of SetupCLIPage.run / set)

    struct CLIResult { var out: String; var wrote: (String, Float)? }

    /// MIRROR of SetupCLIPage `run` + `set` (view-private): the same string handling, novice/armed checks, range check.
    static func cli(_ raw: String, params: [String: Float], range: [String: ClosedRange<Double>], novice: Bool, armed: Bool) -> CLIResult {
        let cmdLine = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmdLine.isEmpty else { return CLIResult(out: "", wrote: nil) }
        let parts = cmdLine.split(separator: " ", omittingEmptySubsequences: true).map { String($0) }
        let cmd = (parts.first ?? "").lowercased()
        guard cmd == "set" else { return CLIResult(out: cmd == "get" || cmd == "help" ? "ok" : "Unknown command '\(cmd)'.", wrote: nil) }
        let body = cmdLine.dropFirst(3).replacingOccurrences(of: "=", with: " ")
        let t = body.split(separator: " ", omittingEmptySubsequences: true).map { String($0) }
        guard t.count == 2 else { return CLIResult(out: "usage: set NAME VALUE", wrote: nil) }
        let name = t[0].uppercased()
        if novice { return CLIResult(out: "Refused: Switch to Pro to write parameters.", wrote: nil) }
        if armed { return CLIResult(out: "Refused: the vehicle is armed.", wrote: nil) }
        guard params[name] != nil else { return CLIResult(out: "Unknown parameter \(name).", wrote: nil) }
        guard let v = Float(t[1].replacingOccurrences(of: ",", with: ".")), v.isFinite else {
            return CLIResult(out: "Refused: '\(t[1])' is not a finite number.", wrote: nil)
        }
        if let r = range[name], Double(v) < r.lowerBound || Double(v) > r.upperBound {
            return CLIResult(out: "Refused: outside the range.", wrote: nil)
        }
        return CLIResult(out: "\(name) sent", wrote: (name, v))
    }

    static func cliParse(_ c: Ctx) {
        let params: [String: Float] = ["ACRO_RP_RATE": 360, "FRAME_CLASS": 1, "TEST_P001": 0.5]
        let range: [String: ClosedRange<Double>] = ["ACRO_RP_RATE": 1...1080, "FRAME_CLASS": 0...15]
        func run(_ s: String, novice: Bool = false, armed: Bool = false) -> CLIResult {
            cli(s, params: params, range: range, novice: novice, armed: armed)
        }
        let writes: [(String, String, Float)] = [
            ("set ACRO_RP_RATE 300", "ACRO_RP_RATE", 300), ("set acro_rp_rate 300", "ACRO_RP_RATE", 300),
            ("SET ACRO_RP_RATE=300", "ACRO_RP_RATE", 300), ("  set   ACRO_RP_RATE   =   300  ", "ACRO_RP_RATE", 300),
            ("set ACRO_RP_RATE 300,5", "ACRO_RP_RATE", 300.5), ("set TEST_P001 1e38", "TEST_P001", 1e38),
        ]
        for (s, n, v) in writes {
            let r = run(s)
            c.check("CLI '\(s)' writes \(n)=\(v)", r.wrote?.0 == n && r.wrote?.1 == v, r.out)
        }
        let refused: [String] = ["", "   ", "set", "set ACRO_RP_RATE", "set ACRO_RP_RATE nan", "set ACRO_RP_RATE NaN",
                                 "set ACRO_RP_RATE inf", "set ACRO_RP_RATE -infinity", "set ACRO_RP_RATE 1e40",
                                 "set ACRO_RP_RATE 5000", "set ACRO_RP_RATE 0", "set NOT_A_PARAM 1", "set ACRO_RP_RATE ３００",
                                 "set ACRO_RP_RATE 3 00", "set\tACRO_RP_RATE 300", "set ACRO_RP_RATE\t300", "setACRO_RP_RATE 300",
                                 "set ÄÖÜ 1", "set 🚁 1", "set ACRO_RP_RATE ∞", "set = =", "set ACRO_RP_RATE 1.2.3",
                                 "set\u{00A0}ACRO_RP_RATE 300", "set ACRO_RP_RATE\u{00A0}300", String(repeating: "set ", count: 2000)]
        for s in refused {
            let r = run(s)
            c.check("CLI '\(s.prefix(40))' writes nothing", r.wrote == nil, r.out)
        }
        c.note("CLI 'set ACRO_RP_RATE 0x12C' -> \(run("set ACRO_RP_RATE 0x12C").out) (Swift Float() parses hex floats)")
        c.check("CLI Novice: set refused", run("set ACRO_RP_RATE 300", novice: true).wrote == nil)
        c.check("CLI armed: set refused", run("set ACRO_RP_RATE 300", armed: true).wrote == nil)
        c.check("CLI 'set FRAME_CLASS 1.5' (integer parameter) is not rejected locally", run("set FRAME_CLASS 1.5").wrote != nil,
                "documented: the vehicle truncates; the banner then says 'vehicle kept 1'")
    }

    // MARK: SIM-10 DecimalInput (the app's own code, see build_harness.sh)

    static func decimalParse(_ value: String) -> Double? { DecimalDraft.parse(value) }

    static func decimalFormat(_ value: Double, maxFractionDigits: Int = 6) -> String {
        DecimalInput(maxFractionDigits: maxFractionDigits).format(value)
    }

    static func decimalInput(_ c: Ctx) {
        var ok: [(String, Double)] = [("1,64", 1.64), ("1.64", 1.64), ("  2.5\n", 2.5), ("-3,5", -3.5), ("+7", 7), ("0", 0),
                                      ("1e3", 1000), ("3.", 3), (".5", 0.5), (",5", 0.5), ("-0", 0)]
        ok.append(("1e308", 1e308))
        for (t, v) in ok {
            let r = decimalParse(t)
            c.check("SIM-10 '\(t.replacingOccurrences(of: "\n", with: "\\n"))' parses as \(v)", r == v, "\(String(describing: r))")
        }
        let bad: [String] = ["", "   ", "1.2.3", "1,234.5", "1.234,5", "nan", "NaN", "inf", "-infinity", "1e999", "abc", "1 000", "١٢",
                             "１２", "1_000", "--1", "1,2,3", ".", ","]
        for t in bad {
            c.check("SIM-10 '\(t)' rejected", decimalParse(t) == nil, "\(String(describing: decimalParse(t)))")
        }
        // quirks: Swift Double() takes hex floats and the format rounds to 6 decimals (reported in NEW_CODE_TESTS.md)
        c.note("hex: '0x10' -> \(String(describing: decimalParse("0x10"))), '0x1p4' -> \(String(describing: decimalParse("0x1p4")))")
        // format: plain '.' decimal, no grouping, -0 -> 0, round trip through parse for typical values
        let fmt: [(Double, String)] = [(1.64, "1.64"), (1000000, "1000000"), (-0.0, "0"), (0.1234567, "0.123457"), (.nan, ""),
                                       (.infinity, ""), (-2.5, "-2.5"), (1e-7, "0")]
        for (v, want) in fmt {
            c.check("SIM-10 format(\(v)) == '\(want)'", decimalFormat(v) == want, decimalFormat(v))
        }
        c.check("SIM-10 format(-1e-7) is '0', not '-0'", decimalFormat(-1e-7) == "0", "'\(decimalFormat(-1e-7))'")
        var roundTrip: [String] = []
        for v in [0.5, 1.64, 14.7, 584.123456, -35.363262, 149.165237, 1e9] {
            if decimalParse(decimalFormat(v)) != v { roundTrip.append("\(v) -> \(decimalFormat(v))") }
        }
        c.check("SIM-10 format -> parse round trip for typical values", roundTrip.isEmpty, "\(roundTrip)")
        c.note("maxFractionDigits 6 loses precision for lat/lon fields unless the field passes more digits: "
               + "-35.3632621 -> \(decimalFormat(-35.3632621)) (PlanView passes its own digits)")
    }

    // MARK: PR 11 review: DecimalField with a Float model (finding 8) and invalid text (finding 9)

    /// Drives DecimalDraft the way DecimalField does, against a Float-backed model.
    struct FloatField {
        var model: Float
        var draft: DecimalDraft
        var text: String
        let style = DecimalInput()

        init(_ value: Float) {
            model = value
            draft = DecimalDraft(Double(value))
            text = DecimalInput().format(Double(value))
        }

        mutating func type(_ newText: String) {
            text = newText
            guard let write = draft.typed(newText, current: Double(model), style: style) else { return }
            let old = model
            model = Float(write)
            if model != old { modelChanged(focused: true) }
        }

        mutating func modelChanged(focused: Bool) {
            if let shown = draft.modelChanged(to: Double(model), live: Double(model), focused: focused, style: style) { text = shown }
        }
    }

    static func decimalDraft(_ c: Ctx) {
        c.check("F8 Float 100.3 is displayed as 100.3", decimalFormat(Double(Float(100.3))) == "100.3",
                decimalFormat(Double(Float(100.3))))
        c.check("F8 large Float keeps plain digits", decimalFormat(Double(Float(123456792))) == "123456792",
                decimalFormat(Double(Float(123456792))))
        var f = FloatField(50)
        f.draft.beginEditing(50)
        for t in ["1", "1,", "1,2"] { f.type(t) }
        c.check("F8 text is not rewritten while typing", f.text == "1,2", f.text)
        for t in ["1,23", "1,234", "1,234.", "1,234.5"] { f.type(t) }
        c.check("F8 '1,234.5' leaves the pre-edit altitude, not a typed prefix", f.model == 50 && f.text == "1,234.5",
                "model \(f.model) text \(f.text)")
        f = FloatField(50)
        for t in ["1", "10", "100", "100.", "100.3"] { f.type(t) }
        c.check("F8 typing 100.3 keeps the text and writes 100.3", f.text == "100.3" && f.model == Float(100.3),
                "model \(f.model) text \(f.text)")
        f.model = 30
        f.modelChanged(focused: true)
        c.check("F9 an outside change while focused reformats", f.text == "30", f.text)
        f.type("")
        c.check("F9 empty text is invalid and the model keeps the outside value",
                DecimalDraft.parse(f.text) == nil && f.model == 30, "model \(f.model)")
        f.model = 45
        f.modelChanged(focused: true)
        c.check("F9 an outside change replaces invalid text", f.text == "45", f.text)
        // BUG-041: the reports of "1" and "10" arrive after "100" was typed.
        var late = DecimalDraft(10)
        let plain = DecimalInput()
        late.beginEditing(10)
        var model = 10.0
        for t in ["1", "10", "100"] { if let w = late.typed(t, current: model, style: plain) { model = w } }
        let reports = [1.0, 10, 100].map { late.modelChanged(to: $0, live: model, focused: true, style: plain) }
        c.check("BUG-041 late reports never replace what is being typed", model == 100 && reports.allSatisfy { $0 == nil }, "\(reports)")
        // The 10 m preset is tapped while the reports of "1", "10" and "100" are still on their way.
        for t in ["1", "10", "100"] { if let w = late.typed(t, current: model, style: plain) { model = w } }
        model = 10
        var shown = "100"
        for r in [1.0, 10, 100, 10] { if let s = late.modelChanged(to: r, live: model, focused: true, style: plain) { shown = s } }
        c.check("BUG-041 a preset equal to a typed prefix shows", shown == "10", shown)
        c.check("BUG-041 a late report after Return does not show the old number",
                late.modelChanged(to: 7, live: 70, focused: false, style: plain) == nil)
        c.check("BUG-041 after a pause the text shows what will be sent",
                DecimalDraft.settled("300", live: 30, style: plain) == "30" && DecimalDraft.settled("100", live: 100, style: plain) == nil)
        c.check("BUG-041 the pause check leaves invalid text, locale marks, Floats and rounded displays alone",
                DecimalDraft.settled("1,2,3", live: 5, style: plain) == nil && DecimalDraft.settled("1,5", live: 1.5, style: plain) == nil
                && DecimalDraft.settled("100.3", live: Double(Float(100.3)), style: plain) == nil
                && DecimalDraft.settled("-35.36", live: -35.3632621, style: DecimalInput(maxFractionDigits: 2)) == nil)
        // BUG-043: Return is handled when only the first key was.
        var quick = DecimalDraft(5)
        quick.beginEditing(5)
        model = 5
        if let w = quick.typed("1", current: model, style: plain) { model = w }
        let sent = quick.finished("1,64", live: model, style: plain)
        c.check("BUG-043 Return uses the text on screen, not the part handled so far", sent == 1.64, "\(String(describing: sent))")
        model = sent ?? model
        c.check("BUG-043 the normalised text changes nothing", quick.typed("1.64", current: model, style: plain) == nil && model == 1.64)
        c.check("BUG-043 losing the focus afterwards changes nothing", quick.finished("1.64", live: model, style: plain) == 1.64)
        quick.beginEditing(5)
        _ = quick.typed("1", current: 5, style: plain)
        c.check("BUG-043 invalid text not handled yet gives the value from before", quick.finished("1.2.3", live: 1, style: plain) == 5)
        quick.beginEditing(5)
        _ = quick.typed("100", current: 5, style: plain)
        c.check("BUG-043 a preset tapped before the focus is lost is kept", quick.finished("100", live: 25, style: plain) == nil)
        quick.beginEditing(149.1652374)
        _ = quick.typed("149.165237", current: 149.1652374, style: DecimalInput(maxFractionDigits: 7))
        c.check("BUG-043 the last digit of a coordinate is kept",
                quick.finished("149.165239", live: 149.165237, style: DecimalInput(maxFractionDigits: 7)) == 149.165239)
        quick.beginEditing(-35.3632621)
        c.check("BUG-043 a rounded display is not written back",
                quick.finished("-35.36", live: -35.3632621, style: DecimalInput(maxFractionDigits: 2)) == -35.3632621)
        var d = DecimalDraft(-35.3632621)
        let style = DecimalInput(maxFractionDigits: 2)
        c.check("F8 showing a rounded value does not write it back",
                d.typed(style.format(-35.3632621), current: -35.3632621, style: style) == nil)
    }

    // MARK: PR 11 review: setup pages only write received and changed parameters (finding 3)

    static func paramStaging(_ c: Ctx) {
        var vehicle: [String: Float] = ["AHRS_ORIENTATION": 4]
        // CA-12: off and on again keeps the vehicle's own "on" value
        c.check("switch keeps FS_THR_ENABLE 3", ParamStaging.switched(on: true, vehicle: 3) == 3 && ParamStaging.switched(on: false, vehicle: 3) == 0)
        c.check("switch turns 0 into 1", ParamStaging.switched(on: true, vehicle: 0) == 1 && ParamStaging.switched(on: true, vehicle: nil) == 1)
        var s = ParamStaging()
        s.edit("COMPASS_ORIENT", 0, vehicle: vehicle["COMPASS_ORIENT"])
        c.check("F3 a parameter not received yet has no value", s.value("COMPASS_ORIENT", vehicle: vehicle["COMPASS_ORIENT"]) == nil)
        c.check("F3 nothing is staged during a partial download", s.changes { vehicle[$0] }.isEmpty)
        vehicle["COMPASS_ORIENT"] = 6
        c.check("F3 a late parameter shows the vehicle value and is not staged",
                s.value("COMPASS_ORIENT", vehicle: 6) == 6 && s.changes { vehicle[$0] }.isEmpty)
        s.edit("AHRS_ORIENTATION", 2, vehicle: 4)
        c.check("F3 only the edited parameter is written", s.changes { vehicle[$0] } == ["AHRS_ORIENTATION": 2])
        let kept = s.synced(isEmpty: false) { vehicle[$0] }
        c.check("F3 a user edit survives more parameters arriving", kept.edits == ["AHRS_ORIENTATION": 2])
        let done = s.synced(isEmpty: false) { _ in Float(2) }
        c.check("F3 an edit the vehicle now holds is dropped", done.edits.isEmpty)
        let reset = s.synced(isEmpty: true) { _ in nil }
        c.check("F3 re-attach / re-download forgets edits", reset.edits.isEmpty)
    }

    // MARK: PR 11 review: OSD_TYPE codes and 4.7 parameter names (findings 2 and 10)

    static func setupVersionNames(_ c: Ctx) {
        let labels = OSDType.all.map { $0.label }
        c.check("F2 OSD_TYPE codes are 0...5", OSDType.all.map { $0.code } == [0, 1, 2, 3, 4, 5])
        c.check("F2 2 = SITL, 4 = TX only, 5 = MSP DisplayPort",
                labels.count == 6 && labels[2] == "SITL" && labels[4] == "TX only" && labels[5].hasPrefix("MSP DisplayPort"),
                "\(labels)")
        c.check("F2 unknown code is shown as is", OSDType.shortLabel(9) == "TYPE 9")
        let new: Set<String> = ["ARMING_SKIPCHK", "RTL_ALT_M"]
        let old: Set<String> = ["ARMING_CHECK", "RTL_ALT"]
        c.check("F10 4.7 names", ArmingParam.reported { new.contains($0) } == .skip
                && RTLAltitudeParam.reported { new.contains($0) }?.unit == "m")
        c.check("F10 older names", ArmingParam.reported { old.contains($0) } == .check
                && RTLAltitudeParam.reported { old.contains($0) }?.unit == "cm")
        c.check("F10 neither present", ArmingParam.reported { _ in false } == nil && RTLAltitudeParam.reported { _ in false } == nil)
        c.check("F10 SKIPCHK 0 = all checks run, 1 does not", ArmingParam.skip.allChecksRun(0) && !ArmingParam.skip.allChecksRun(2))
        c.check("F10 SKIPCHK switch writes 0 for all checks and never a guessed skip mask",
                ArmingParam.skip.value(allChecks: true) == 0 && ArmingParam.skip.value(allChecks: false) == nil)
        c.check("F10 ARMING_CHECK keeps 1 / 0",
                ArmingParam.check.value(allChecks: true) == 1 && ArmingParam.check.value(allChecks: false) == 0)
    }
}
