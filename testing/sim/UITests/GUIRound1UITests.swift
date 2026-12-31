// New-code UI tests (testing/NEW_CODE_TESTS.md): GUI round 1 + the production fixes P-01, P-02, P-08…P-11, run on Mac
// Catalyst against fake_drone.py (127.0.0.1:5799, control port 17001; started by `testing/sim/catalyst.sh uitest`).
// What the app sent is read from the fake drone's log (testing/logs/catalyst_drone.log, found from BREAKTEST_HOME).
// Tests named test_Z_NTxx_* reproduce an open bug (NT-xx) and FAIL until it is fixed; test_ZZ_* crash the app (NT-03) and
// run last, because macOS's "quit unexpectedly" dialog then covers the window for the tests that follow.
//   testing/sim/catalyst.sh uitest BreakTestUITestsGUIRound1            # all
//   testing/sim/catalyst.sh uitest BreakTestUITestsGUIRound1/test_P01_capSpeedTypedInActionsThenCardApply
import Foundation
import XCTest

final class BreakTestUITestsGUIRound1: XCTestCase {
    private var app: XCUIApplication!
    private var logStart = 0

    private static let faults = ["param_nan", "param_huge", "no_position", "reject_arm", "gps_loss", "statustext_flood",
                                 "high_rate", "nan_attitude", "fltmode_ch0", "names_47"]

    override func setUp() {
        continueAfterFailure = true
        for f in Self.faults { drone("fault \(f) off") }
        drone("vtype 2"); drone("arm 0"); drone("mode 0")
        usleep(300_000)
        logStart = droneLines().count
    }

    override func tearDown() {
        shot("end-\(name)")
        app?.terminate()
        for f in Self.faults { drone("fault \(f) off") }
        drone("vtype 2"); drone("arm 0"); drone("mode 0")
    }

    // MARK: helpers (kept local so this file stands alone)

    @discardableResult
    private func launch(_ extra: [String] = [], kind: String = "TCP", novice: Bool = false, cap: Bool = true,
                        pinTakeoff: Bool = true) -> XCUIApplication {
        let a = XCUIApplication()
        trimSavedLogs()
        // A launch argument pins a UserDefaults key (argument domain), so typing can't change it: pinTakeoff = false
        // when a test types into the takeoff altitude field.
        a.launchArguments = ["-lookups.consent.v1", "YES", "-link.kind", kind, "-link.host", "127.0.0.1", "-link.port", "5799",
                             "-speech.enabled", "<false/>", "-camera.on", "NO", "-nfz.provider", "FAA Open Data (US · Free)", "-MPResetAirspace", "YES"] + (pinTakeoff ? ["-actions.takeoffAlt", "10"] : []) + [
                             "-pilot.novice", novice ? "YES" : "NO", "-pilot.beginnerCap", cap ? "YES" : "NO"] + extra
        if let home = ProcessInfo.processInfo.environment["BREAKTEST_HOME"] { a.launchEnvironment["CFFIXED_USER_HOME"] = home }
        turnToLandscape()
        a.launch()
        app = a
        return a
    }

    private func drone(_ cmd: String) {
        let s = socket(AF_INET, SOCK_DGRAM, 0)
        defer { close(s) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(17001).bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bytes = Array(cmd.utf8)
        _ = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(s, bytes, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        usleep(50_000)
    }

    /// testing/logs/catalyst_drone.log (catalyst.sh appends every fake-drone run to it).
    private var droneLogPath: String {
        let home = ProcessInfo.processInfo.environment["BREAKTEST_HOME"]
            ?? (#filePath as NSString).deletingLastPathComponent + "/../../.build/catalyst_home"
        return ((home as NSString).appendingPathComponent("../../logs/catalyst_drone.log") as NSString).standardizingPath
    }

    private func droneLines() -> [String] {
        guard let t = try? String(contentsOfFile: droneLogPath, encoding: .utf8) else { return [] }
        return t.split(separator: "\n").map(String.init)
    }

    /// Drone log lines written since this test started.
    private func newDroneLines() -> [String] {
        let all = droneLines()
        return logStart <= all.count ? Array(all.dropFirst(logStart)) : all
    }

    private func requireDroneLog(file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let ok = FileManager.default.isReadableFile(atPath: droneLogPath)
        if !ok { XCTFail("drone log not readable at \(droneLogPath) (sandboxed runner?)", file: file, line: line) }
        return ok
    }

    /// Float value of `key=` in a drone log line ("COMMAND_LONG 178 p1=1.0 p2=15.0 ...").
    private func value(_ key: String, in line: String) -> Double? {
        guard let r = line.range(of: key + "=") else { return nil }
        let rest = line[r.upperBound...]
        let tok = rest.prefix { "-0123456789.e+naif".contains($0) }
        return Double(tok)
    }

    private func shot(_ name: String) {
        guard let app, app.state == .runningForeground else { return }
        let a = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func note(_ text: String) {
        let a = XCTAttachment(string: text)
        a.name = "note-\(name)"
        a.lifetime = .keepAlways
        add(a)
        print("NOTE \(name): \(text)")
    }

    private func text(_ s: String) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", s)).firstMatch
    }

    private func connect(_ firmware: String = "ArduCopter", params: Bool = true) {
        let form = app.collectionViews.firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 5), "Connect sheet not shown")
        let connectBtn = form.buttons["connect.button"].firstMatch
        // lazy Form in a 1024x768 Catalyst window: the button is not in the AX tree until it is scrolled in, and the list grows with every
        // saved .tlog, so a full swipe can overshoot and leave it under the translucent navigation bar. Go to the top, then scroll in
        // small steps until the button is hittable.
        #if targetEnvironment(macCatalyst)
        for _ in 0..<4 { form.swipeDown(); usleep(200_000) }
        #endif
        scrollTo(connectBtn, in: form)
        connectBtn.tap()
        XCTAssertTrue(text(firmware).waitForExistence(timeout: 12), "no \(firmware) within 12 s")
        if params { sleep(3) }
    }

    private func screen(_ title: String) {
        let id = "screen." + (title.lowercased() == "data" ? "fly" : title.lowercased())
        app.buttons[id].firstMatch.tap(); sleep(1)
    }

    private func setupPage(_ title: String) {
        screen("Setup")
        let row = app.buttons[title].firstMatch.exists ? app.buttons[title].firstMatch : app.staticTexts[title].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3), "Setup row \(title) missing")
        row.tap()
        sleep(1)
    }

    private func assertRunning(_ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(app.state, .runningForeground, "app not running after: \(what)", file: file, line: line)
    }

    private func dialogButton(_ title: String) -> XCUIElement {
        for q in [app.alerts, app.sheets, app.dialogs] where q.buttons[title].exists { return q.buttons[title] }
        let all = app.buttons.matching(identifier: title)
        return all.count > 1 ? all.element(boundBy: all.count - 1) : all.firstMatch
    }

    /// Replaces the content of a TextField and commits it with Return.
    private func typeInto(_ field: XCUIElement, _ s: String) {
        let actions = app.scrollViews["drawer.actions"].firstMatch
        if !field.isHittable && actions.exists { scrollTo(field, in: actions) }
        field.tap()
        field.typeKey("a", modifierFlags: .command)
        // Cmd-A does not select on the iPad simulator, so delete every character.
        let n = (field.value as? String)?.count ?? 0
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: n + 1))
        field.typeText(s + "\n")
        usleep(300_000)
    }

    private func drawer(_ title: String) {
        let b = app.buttons[title].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 3), "Fly pill \(title) missing")
        b.tap(); sleep(1)
    }

    /// Opens the left setpoint card if it is collapsed to its pill.
    private func setpointCard() {
        let pill = app.buttons["setpoint.pill"].firstMatch
        if pill.exists { pill.tap(); sleep(1) }
    }

    /// A setpoint-card button by its identifier, else by its label. The card's own `.accessibilityIdentifier("setpoint.card")`
    /// can replace the children's identifiers on Catalyst when the card fits without its ScrollView.
    private func cardButton(_ id: String, _ label: String) -> XCUIElement {
        let byID = app.buttons[id].firstMatch
        if byID.exists { return byID }
        return app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func lastChangeSpeed() -> String? { newDroneLines().last { $0.contains("COMMAND_LONG 178 ") } }
    private func lastGuidedGoto() -> String? { newDroneLines().last { $0.contains("GUIDED goto") } }

    /// "GUIDED goto (-35.36, 149.16, 30.0)" -> 30.0
    private func gotoAltitude(_ line: String) -> Double? {
        guard let open = line.firstIndex(of: "("), let close = line.lastIndex(of: ")") else { return nil }
        let parts = line[line.index(after: open)..<close].split(separator: ",")
        return parts.count == 3 ? Double(parts[2].trimmingCharacters(in: .whitespaces)) : nil
    }

    // MARK: P-01 beginner cap: values typed in ActionsView, then applied from the setpoint card

    func test_P01_capSpeedTypedInActionsThenCardApply() {
        guard requireDroneLog() else { return }
        launch(novice: true, cap: true); connect()
        drawer("Actions")
        let speed = app.textFields["m/s"].firstMatch
        XCTAssertTrue(speed.waitForExistence(timeout: 3), "Actions speed field missing")
        typeInto(speed, "15")
        shot("P01-actions-15")
        drawer("Actions") // close the drawer; the card stays mounted
        setpointCard()
        let apply = cardButton("setpoint.apply", "Apply speed")
        XCTAssertTrue(apply.waitForExistence(timeout: 3), "setpoint.apply missing")
        XCTAssertTrue(apply.isEnabled, "Apply speed disabled")
        apply.tap()
        sleep(2)
        let line = lastChangeSpeed()
        note("drone: \(line ?? "no DO_CHANGE_SPEED")")
        XCTAssertNotNil(line, "P-01: no DO_CHANGE_SPEED sent")
        if let l = line, let p2 = value("p2", in: l) {
            XCTAssertLessThanOrEqual(p2, 5.0, "P-01: Apply speed sent \(p2) m/s under the beginner cap (≤ 5)")
        }
        // ActionsView's own button is capped too
        drawer("Actions")
        scrollTo(app.buttons["Change speed"].firstMatch, in: app.scrollViews["drawer.actions"].firstMatch)
        app.buttons["Change speed"].firstMatch.tap()
        sleep(2)
        if let l = lastChangeSpeed(), let p2 = value("p2", in: l) {
            XCTAssertLessThanOrEqual(p2, 5.0, "ActionsView Change speed sent \(p2) m/s under the cap")
        }
        shot("P01-speed-sent")
    }

    func test_P01_capAltitudeTypedInActionsThenCardApply() {
        guard requireDroneLog() else { return }
        drone("mode 4") // GUIDED: Apply altitude is enabled only in Guided
        launch(novice: true, cap: true); connect()
        drawer("Actions")
        let fields = app.textFields.matching(identifier: "m")
        XCTAssertTrue(fields.count >= 2, "expected the takeoff and the altitude field, got \(fields.count)")
        guard fields.count >= 2 else { return }
        typeInto(fields.element(boundBy: 1), "100")
        drawer("Actions")
        setpointCard()
        let apply = cardButton("setpoint.apply.alt", "Apply altitude")
        XCTAssertTrue(apply.waitForExistence(timeout: 3), "setpoint.apply.alt missing")
        XCTAssertTrue(apply.isEnabled, "Apply altitude disabled in GUIDED with a fresh position")
        apply.tap()
        sleep(2)
        let line = lastGuidedGoto()
        note("drone: \(line ?? "no guided goto")")
        XCTAssertNotNil(line, "P-01: no guided altitude target sent")
        if let l = line, let z = gotoAltitude(l) {
            XCTAssertLessThanOrEqual(z, 30.0, "P-01: Apply altitude sent \(z) m under the beginner cap (≤ 30)")
        }
    }

    /// A value stored above the cap (here forced through the argument domain, where the card's write-back can't reach it)
    /// must still be clamped at send time.
    func test_P01_storedValuesAboveCapClampedAtSendTime() {
        guard requireDroneLog() else { return }
        drone("mode 4")
        launch(["-actions.speed", "15", "-actions.alt", "100"], novice: true, cap: true); connect()
        setpointCard()
        cardButton("setpoint.apply", "Apply speed").tap()
        sleep(2)
        cardButton("setpoint.apply.alt", "Apply altitude").tap()
        sleep(2)
        if let l = lastChangeSpeed(), let p2 = value("p2", in: l) {
            XCTAssertLessThanOrEqual(p2, 5.0, "P-01: stored 15 m/s sent as \(p2)")
        } else { XCTFail("no DO_CHANGE_SPEED") }
        if let l = lastGuidedGoto(), let z = gotoAltitude(l) {
            XCTAssertLessThanOrEqual(z, 30.0, "P-01: stored 100 m sent as \(z)")
        } else { XCTFail("no guided target") }
        shot("P01-stored-values")
    }

    /// Control: in Pro mode nothing is clamped (proves the drone-log check can see a value above the cap).
    func test_P01_proModeSendsTypedValue() {
        guard requireDroneLog() else { return }
        launch(novice: false); connect()
        drawer("Actions")
        typeInto(app.textFields["m/s"].firstMatch, "12")
        drawer("Actions")
        setpointCard()
        cardButton("setpoint.apply", "Apply speed").tap()
        sleep(2)
        if let l = lastChangeSpeed(), let p2 = value("p2", in: l) {
            XCTAssertEqual(p2, 12, accuracy: 0.01, "Pro: typed 12 m/s should be sent as is")
        } else { XCTFail("no DO_CHANGE_SPEED") }
    }

    /// Takeoff typed 100 m under the cap: the confirmation and the command say 30 m.
    func test_P01_capTakeoffTyped100() {
        guard requireDroneLog() else { return }
        drone("mode 4"); drone("arm 1")
        launch(novice: true, cap: true, pinTakeoff: false); connect()
        drawer("Actions")
        let fields = app.textFields.matching(identifier: "m")
        guard fields.count >= 1 else { return XCTFail("takeoff field missing") }
        typeInto(fields.element(boundBy: 0), "100")
        let takeoff = app.buttons["Takeoff"].firstMatch
        XCTAssertTrue(takeoff.waitForExistence(timeout: 3) && takeoff.isEnabled, "Takeoff disabled (armed + GUIDED)")
        takeoff.tap()
        sleep(1)
        let title = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Take off to'")).firstMatch
        XCTAssertEqual(fields.element(boundBy: 0).value as? String, "100", "BUG-041: the field does not show what was typed")
        note("confirmation title: \(title.exists ? title.label : "(not in the accessibility tree on Catalyst)"); field: \(fields.element(boundBy: 0).value as? String ?? "?")")
        if title.exists { XCTAssertTrue(title.label.contains("30 m"), "P-01: takeoff confirmation says '\(title.label)'") }
        XCTAssertTrue(dialogButton("Take off").waitForExistence(timeout: 3), "takeoff confirmation not shown")
        dialogButton("Take off").tap()
        sleep(2)
        let line = newDroneLines().last { $0.contains("TAKEOFF to") } ?? ""
        note("drone: \(line)")
        XCTAssertTrue(line.hasSuffix("30.0"), "P-01: takeoff sent as '\(line)'")
    }

    // MARK: P-10 stale position disables Apply altitude / depth

    func test_P10_stalePositionDisablesApplyAltitude() {
        drone("mode 4")
        launch(); connect(params: false)
        setpointCard()
        let apply = cardButton("setpoint.apply.alt", "Apply altitude")
        XCTAssertTrue(apply.waitForExistence(timeout: 3))
        XCTAssertTrue(apply.isEnabled, "Apply altitude should be enabled with a fresh position in GUIDED")
        drone("fault no_position on")
        sleep(6) // stale after 3 s without GLOBAL_POSITION_INT, published at the 1 Hz tick
        shot("P10-stale")
        XCTAssertFalse(apply.isEnabled, "P-10: Apply altitude still enabled with a stale position")
        XCTAssertTrue(text("Position data is stale").exists, "P-10: no stale-position note")
        drone("fault no_position off")
        sleep(4)
        XCTAssertTrue(apply.isEnabled, "Apply altitude should re-enable once the position is fresh again")
    }

    /// The notice before the first flight says who carries the risk, its button is always in view, and accepting it opens Connect.
    /// On the Mac also in the smallest window, where the text has to scroll.
    func test_safetyNoticeSaysOwnRisk() {
        #if targetEnvironment(macCatalyst)
        let sizes = ["700x600", "1366x1024"]
        #else
        let sizes = ["full"]
        #endif
        for size in sizes {
            launch(["-MPShowSafety", "YES", "-safety.ack.v4", "NO"] + (size == "full" ? [] : ["-MPWindow", size]))
            let accept = app.buttons["safety.accept"].firstMatch
            XCTAssertTrue(accept.waitForExistence(timeout: 20), "\(size): no notice")
            sleep(1)
            shot("safety-\(size)")
            let risk = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'at your own risk' AND label CONTAINS 'not liable'")).firstMatch
            XCTAssertTrue(risk.exists && risk.isHittable, "\(size): the own-risk text is not on screen")
            XCTAssertTrue(accept.isHittable, "\(size): the button is out of reach")
            for id in ["safety.terms", "safety.privacy"] {
                let link = app.descendants(matching: .any)[id].firstMatch
                XCTAssertTrue(link.exists && link.isHittable, "\(size): \(id) is out of reach")
            }
            XCTAssertTrue(app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1).contains(accept.frame), "\(size): the button leaves the window")
            accept.tap()
            XCTAssertTrue(accept.waitForNonExistence(timeout: 5), "\(size): the notice stays")
            app.terminate()
        }
    }

    // MARK: BUG-042: a preset must select its own value, not its neighbour's

    /// Apple's "Legal" link has to stay visible: no open Fly panel may cover it.
    func test_mapLogoStaysFreeOfPanels() {
        launch(); connect()
        let legal = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Legal'")).firstMatch
        XCTAssertTrue(legal.waitForExistence(timeout: 10), "no Legal link on the map")
        for page in ["Quick", "Actions", "Checklist", "Messages", "Status", "Servo", "Graph"] {
            drawer(page)
            let title = app.descendants(matching: .any)["drawer.\(page.lowercased())"].firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 5), "\(page) did not open")
            // The identifier sits on the title only: the panel reaches from there to the Close button and down to the pills.
            let close = app.buttons["Close"].firstMatch.frame
            let panel = CGRect(x: title.frame.minX - 12, y: close.minY - 5, width: close.maxX - title.frame.minX + 24,
                               height: app.buttons[page].firstMatch.frame.minY - close.minY)
            note("\(page): panel \(panel), Legal \(legal.frame)")
            XCTAssertGreaterThan(panel.width, 250, "\(page): panel not measured")
            XCTAssertFalse(panel.intersects(legal.frame), "\(page) covers the Legal link")
            shot("logo-\(page)")
            drawer(page)
        }
    }

    func test_setpointPresets_selectTheirOwnValue() {
        // vehicle type, firmware, speed presets, second slider, its presets, step of "+"
        let cases: [(Int, String, [String], String?, [String], Double)] = [
            (2, "ArduCopter", ["2", "5", "10", "15"], "Target altitude", ["10", "25", "50", "100"], 1),
            (12, "ArduSub", ["0.5", "1", "1.5", "2.5"], "Target depth", ["0", "-5", "-15", "-30", "-50"], 0.5),
            (10, "ArduRover", ["1", "2.5", "5", "8"], nil, [], 0)]
        for (type, firmware, speeds, second, presets, step) in cases {
            drone("vtype \(type)")
            launch(cap: false); connect(firmware, params: false)
            setpointCard()
            func check(_ slider: XCUIElement, _ range: ClosedRange<Double>, _ labels: [String], last: Bool, step: Double) {
                func number() -> Double {
                    // Mac Catalyst gives the knob's place (0...1) instead of the accessibility value.
                    if let place = slider.value as? NSNumber { return range.lowerBound + place.doubleValue * (range.upperBound - range.lowerBound) }
                    return (slider.value as? String).flatMap { Double($0.split(separator: " ").first ?? "") } ?? .nan
                }
                // speed and altitude share some labels ("10"): the speed row comes first
                func button(_ label: String) -> XCUIElement {
                    let q = app.otherElements["setpoint.card"].firstMatch.buttons.matching(NSPredicate(format: "label == %@", label))
                    return q.element(boundBy: last ? max(q.count - 1, 0) : 0)
                }
                for l in labels.reversed() + labels {
                    button(l).tap()
                    XCTAssertEqual(number(), Double(l) ?? 0, accuracy: 0.001, "\(firmware): preset \(l) selected \(slider.value ?? "nothing")")
                }
                button(labels[1]).tap()
                let from = Double(labels[1]) ?? 0
                button("Increase").tap()
                XCTAssertEqual(number(), from + step, accuracy: 0.001, "\(firmware): + after \(labels[1])")
                button("Decrease").tap()
                XCTAssertEqual(number(), from, accuracy: 0.001, "\(firmware): - after +")
            }
            check(app.sliders["Target speed"].firstMatch, 0...(type == 12 ? 3 : type == 10 ? 12 : 20), speeds, last: false, step: type == 12 ? 0.1 : 0.5)
            if let second { check(app.sliders[second].firstMatch, type == 12 ? -100...0 : 0...120, presets, last: true, step: step) }
            shot("presets-\(firmware)")
            app.terminate()
        }
        drone("vtype 2")
    }

    // MARK: Sub depth (G7): frame 6, type_mask 4088, depth ≤ 0

    func test_G7_subDepthMessageOnTheWire() {
        guard requireDroneLog() else { return }
        drone("vtype 12"); drone("mode 4")
        launch(); connect("ArduSub", params: false)
        setpointCard()
        let chip = app.buttons["-5"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 3), "depth chip -5 missing")
        chip.tap()
        let apply = cardButton("setpoint.apply.depth", "Apply depth")
        XCTAssertTrue(apply.waitForExistence(timeout: 3) && apply.isEnabled, "Apply depth disabled")
        apply.tap()
        sleep(2)
        let line = newDroneLines().last { $0.contains("SET_POSITION_TARGET_GLOBAL_INT") } ?? ""
        note("drone: \(line)")
        XCTAssertTrue(line.contains("frame=6"), "G7: frame must be 6 (GLOBAL_RELATIVE_ALT_INT): \(line)")
        XCTAssertTrue(line.contains("type_mask=4088"), "G7: type_mask must be 4088: \(line)")
        XCTAssertEqual(value("alt", in: line) ?? 99, -5, accuracy: 0.01, "G7: depth -5 m must be sent as alt -5 (positive up)")
        XCTAssertFalse(line.contains("lat=0 ") , "G7: the current position must be sent, not 0,0")
        // stale position disables it
        drone("fault no_position on")
        sleep(6)
        XCTAssertFalse(apply.isEnabled, "P-10: Apply depth enabled with a stale position")
        shot("G7-sub-depth")
    }

    // MARK: SIM-10 DecimalInput (locale-tolerant numeric fields), through ActionsView's speed field in Pro

    /// Types `typed` after resetting the field to 4, presses Change speed and returns (value on the wire, field text).
    private func speedAfterTyping(_ field: XCUIElement, _ change: XCUIElement, _ typed: String) -> (Double?, String) {
        typeInto(field, "4")
        change.tap(); usleep(700_000)
        typeInto(field, typed)
        change.tap(); sleep(1)
        let p2 = lastChangeSpeed().flatMap { value("p2", in: $0) }
        return (p2, field.value as? String ?? "?")
    }

    func test_SIM10_decimalInputSpeedField() {
        guard requireDroneLog() else { return }
        launch(novice: false); connect(params: false)
        drawer("Actions")
        let field = app.textFields["m/s"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3), "speed field missing")
        let change = app.buttons["Change speed"].firstMatch
        // (typed, expected on the wire): rejected input keeps the previous value (4)
        let cases: [(String, Double)] = [("1,64", 1.64), ("1.64", 1.64), (" 2.5 ", 2.5), ("+7", 7), ("3,", 3), ("12,5", 12.5),
                                         ("nan", 4), ("inf", 4), ("abc", 4), ("", 4), ("-", 4)]
        var report: [String] = []
        for (typed, want) in cases {
            let (p2, shown) = speedAfterTyping(field, change, typed)
            report.append("'\(typed)' -> \(p2.map { String($0) } ?? "none") field='\(shown)'")
            XCTAssertEqual(p2 ?? -1, want, accuracy: 0.001, "SIM-10: typed '\(typed)' sent \(String(describing: p2)), expected \(want)")
        }
        note(report.joined(separator: "\n"))
        shot("SIM10-decimal")
    }

    /// NT-09 (fixed, review PR #11 R8/R9): input with two decimal marks is refused. It used to keep the longest valid prefix
    /// ("1,234.5" was sent as 1.234). The button is disabled meanwhile, so the last speed sent must still be 4.
    func test_Z_NT09_decimalInputTwoMarksKeepsPrefix() {
        guard requireDroneLog() else { return }
        launch(novice: false); connect(params: false)
        drawer("Actions")
        let field = app.textFields["m/s"].firstMatch
        let change = app.buttons["Change speed"].firstMatch
        var report: [String] = []
        for typed in ["1,234.5", "1.2.3", "12.5.1"] {
            let (p2, shown) = speedAfterTyping(field, change, typed)
            report.append("'\(typed)' -> \(p2.map { String($0) } ?? "none") field='\(shown)'")
            XCTAssertEqual(p2 ?? -1, 4, accuracy: 0.001, "NT-09: '\(typed)' should be refused (keep 4), sent \(String(describing: p2)) field '\(shown)'")
        }
        note(report.joined(separator: "\n"))
    }

    // MARK: ArduCopter 4.7 parameter names (ATC_ANGLE_MAX in degrees, WP_SPD in m/s ...)

    private func paramSets(since start: Int) -> [String] {
        droneLines().dropFirst(start).filter { $0.contains("PARAM_SET ") }.compactMap { $0.components(separatedBy: "PARAM_SET ").last }
    }

    /// The drone keeps its parameters between tests: start from values the Gentle preset changes. Call before `names_47`.
    private func resetRates() {
        for p in ["ACRO_RP_RATE 360", "ACRO_Y_RATE 202.5", "ANGLE_MAX 3000"] { drone("param \(p)") }
    }

    private func writeGentlePreset() -> [String] {
        let gentle = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Gentle'")).firstMatch
        scrollTo(gentle, in: app.collectionViews.allElementsBoundByIndex.last ?? app.collectionViews.firstMatch, maxSwipes: 8)  // lower on small iPads
        XCTAssertTrue(gentle.waitForExistence(timeout: 5), "preset Gentle missing (rates page not available?)")
        gentle.tap()
        sleep(1)
        let write = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Write '")).firstMatch
        for _ in 0..<8 where !(write.exists && write.isHittable) { app.collectionViews.allElementsBoundByIndex.last?.swipeUp(); usleep(400_000) }
        XCTAssertTrue(write.exists && write.isEnabled, "Write button disabled after staging a preset")
        shot("rates-staged")
        let start = droneLines().count
        write.tap()
        sleep(1)
        dialogButton("Write").tap()
        sleep(4)
        return paramSets(since: start)
    }

    func test_names47_ratesPageWritesDegrees() {
        guard requireDroneLog() else { return }
        resetRates()
        drone("fault names_47 on")
        launch(); connect()
        setupPage("Rates & expo")
        let sets = writeGentlePreset()
        XCTAssertTrue(sets.contains { $0.hasPrefix("ATC_ANGLE_MAX=25.0") }, "\(sets)")
        XCTAssertFalse(sets.contains { $0.hasPrefix("ANGLE_MAX=") }, "\(sets)")
    }

    func test_names46_ratesPageWritesCentidegrees() {
        guard requireDroneLog() else { return }
        resetRates()
        launch(); connect()
        setupPage("Rates & expo")
        let sets = writeGentlePreset()
        XCTAssertTrue(sets.contains { $0.hasPrefix("ANGLE_MAX=2500.0") }, "\(sets)")
    }

    private func ratesWriteButton() -> XCUIElement {
        let write = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Write '")).firstMatch
        for _ in 0..<8 where !(write.exists && write.isHittable) { app.collectionViews.allElementsBoundByIndex.last?.swipeUp(); usleep(400_000) }
        return write
    }

    /// Review of #15: the 30 deg placeholder was offered as a change when the lean angle came after the page opened.
    func test_rates_lateLeanAngleIsNotReplacedByPlaceholder() {
        drone("param ANGLE_MAX none")
        defer { drone("param ANGLE_MAX 3000") }
        launch(); connect()
        setupPage("Rates & expo")
        drone("param ANGLE_MAX 4500 send")
        sleep(3)
        let write = ratesWriteButton()
        shot("rates-late-angle")
        XCTAssertTrue(text("45 deg").exists, "the late lean angle is not shown")
        XCTAssertEqual(write.label, "Write 0 changes")
        XCTAssertFalse(write.isEnabled)
    }

    func test_names47_tuningPageShowsNewRowsWithUnits() {
        drone("fault names_47 on")
        launch(); connect()
        setupPage("Tuning")
        let row = app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] 'WP_SPD)'")).firstMatch
        scrollTo(row, in: app.collectionViews.allElementsBoundByIndex.last ?? app.collectionViews.firstMatch, maxSwipes: 20)
        shot("tuning-47")
        XCTAssertTrue(row.exists, "WP_SPD row missing on the Tuning page")
        // The heading names the parameter; its field and unit are the row right below it, maybe still off screen.
        func unitBelowHeading() -> Bool {
            app.staticTexts.matching(NSPredicate(format: "label == 'm/s'")).allElementsBoundByIndex
                .contains { (0..<80).contains($0.frame.midY - row.frame.midY) }
        }
        if !unitBelowHeading() {
            let list = app.collectionViews.allElementsBoundByIndex.last ?? app.collectionViews.firstMatch
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                .press(forDuration: 0.1, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
            sleep(1)
        }
        XCTAssertTrue(unitBelowHeading(), "unit m/s missing in the WP_SPD row")
    }

    // MARK: P-11 the vehicle arms while a write confirmation is open

    func test_P11_ratesWriteRefusedWhenArmedWhileDialogOpen() {
        guard requireDroneLog() else { return }
        resetRates()
        launch(); connect()
        setupPage("Rates & expo")
        let gentle = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Gentle'")).firstMatch
        scrollTo(gentle, in: app.collectionViews.allElementsBoundByIndex.last ?? app.collectionViews.firstMatch, maxSwipes: 8)  // lower on small iPads
        XCTAssertTrue(gentle.waitForExistence(timeout: 3), "preset Gentle missing (rates page not available?)")
        gentle.tap()
        sleep(1)
        shot("P11-after-preset")
        let write = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Write '")).firstMatch
        for _ in 0..<8 where !(write.exists && write.isHittable) { app.collectionViews.allElementsBoundByIndex.last?.swipeUp(); usleep(400_000) } // lazy Form
        XCTAssertTrue(write.waitForExistence(timeout: 3) && write.isEnabled, "Write button disabled after staging a preset")
        write.tap()
        sleep(1)
        drone("arm 1") // armed from the transmitter while the dialog is up
        sleep(3)
        shot("P11-dialog-armed")
        let confirm = dialogButton("Write")
        if confirm.exists { confirm.tap() }
        sleep(2)
        let sets = newDroneLines().filter { $0.contains("PARAM_SET ACRO_") }
        note("PARAM_SETs: \(sets)")
        XCTAssertTrue(sets.isEmpty, "P-11: \(sets.count) rate parameters written after the vehicle armed")
        XCTAssertTrue(text("Not written").exists || text("armed").exists, "P-11: no explanation shown")
        assertRunning("rates write while armed")
    }

    // MARK: BUG-040 menus kept still by `Steady` still write the right thing

    /// The pickers of this page sit in list rows that show live values. Thirty taps at different moments of the telemetry second.
    func test_steadyPicker_flightModeWritesTheChosenPosition() throws {
        #if targetEnvironment(macCatalyst)
        throw XCTSkip("iPad only: a menu's options are not buttons on the Mac")
        #endif
        guard requireDroneLog() else { return }
        launch(); connect()
        setupPage("Flight modes")
        // Two rows and changing modes: a menu kept from an earlier state would write the wrong value or position.
        let once = [("FLTMODE2", "Loiter", 5), ("FLTMODE5", "RTL", 6), ("FLTMODE2", "AltHold", 2), ("FLTMODE5", "Land", 9),
                     ("FLTMODE2", "Guided", 4), ("FLTMODE5", "Circle", 7), ("FLTMODE2", "Acro", 1), ("FLTMODE5", "Auto", 3),
                     ("FLTMODE2", "AltHold", 2), ("FLTMODE5", "Land", 9)]
        let steps = once + once + once // before the BUG-040 root fix 1 to 3 of 30 were lost
        var lost: [Int] = []
        for (n, (row, mode, value)) in steps.enumerated() {
            let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", row)).firstMatch
            XCTAssertTrue(picker.waitForExistence(timeout: 5), "picker \(row) missing")
            let before = newDroneLines().count
            picker.tap()
            let item = app.buttons[mode].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "option \(mode) missing")
            usleep(useconds_t(700_000 + (n % 10) * 130_000))
            item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            sleep(2)
            let sent = newDroneLines().dropFirst(before).filter { $0.contains("PARAM_SET FLTMODE") }
            if sent.isEmpty {
                lost.append(n)
                app.staticTexts["Mode switch channel"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() // closes the menu
                sleep(1)
            } else {
                XCTAssertTrue(sent.allSatisfy { $0.contains("PARAM_SET \(row)=\(value)") }, "step \(n): \(sent)")
            }
        }
        shot("steady-flight-modes")
        XCTAssertEqual(lost, [], "menu taps lost out of \(steps.count)")
    }

    // MARK: P-09 non-finite / huge parameters on the new pages

    private func openNewPagesSurvives(_ label: String) {
        launch(); connect()
        for p in ["Frame type", "Motor test", "Motor direction", "Backups & diff", "Field CLI", "Tuning"] {
            setupPage(p)
            shot("\(label)-\(p)")
            assertRunning("\(label): Setup › \(p)")
            if app.state != .runningForeground { return }
        }
        screen("Novice")
        for t in ["AutoTune", "Build"] {
            let b = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", t)).firstMatch
            if b.exists { b.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); sleep(1) }
            shot("\(label)-novice-\(t)")
            assertRunning("\(label): Novice › \(t)")
        }
    }

    func test_P09_paramNaN_newPagesDoNotCrash() {
        drone("fault param_nan on")
        openNewPagesSurvives("nan")
    }

    func test_P09_paramHuge_newPagesDoNotCrash() {
        drone("fault param_huge on")
        openNewPagesSurvives("huge")
    }

    /// NT-03: ACRO_RP_RATE = +inf / NaN / 1e20 traps in RatesPage.curve (`Int(top)`, SetupRatesPage.swift:166).
    func test_ZZ_NT03_ratesPageWithNaNParamsCrashes() {
        drone("fault param_nan on")
        launch(); connect()
        setupPage("Rates & expo")
        sleep(2)
        shot("NT03-rates-nan")
        XCTAssertEqual(ratesWriteButton().label, "Write 0 changes", "placeholders for broken values are offered as changes")
        assertRunning("NT-03: Setup › Rates & expo with ACRO_RP_RATE = inf")
    }

    func test_ZZ_NT03_ratesPageWithHugeParamsCrashes() {
        drone("fault param_huge on")
        launch(); connect()
        setupPage("Rates & expo")
        sleep(2)
        assertRunning("NT-03: Setup › Rates & expo with ACRO_RP_RATE = 1e20")
    }

    // MARK: P-08 / G11 Field CLI weird input

    private func cli(_ command: String) {
        let input = app.textFields["cli.input"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 3), "cli.input missing")
        input.tap()
        input.typeText(command + "\n")
        usleep(600_000)
    }

    func test_G11_cliWeirdInput() {
        guard requireDroneLog() else { return }
        launch(); connect()
        setupPage("Field CLI")
        let weird = ["   ", "set", "set ACRO_RP_RATE", "set ACRO_RP_RATE nan", "set ACRO_RP_RATE 1e40", "set ACRO_RP_RATE -inf",
                     "set ACRO_RP_RATE 5000", "set NOT_A_PARAM 1", "set ACRO_RP_RATE ３００", "set ACRO_RP_RATE 3 00",
                     "sét ACRO_RP_RATE 300", "set 🚁 1", "get", "get zzz", "frobnicate"]
        // Each answer must be in view right after its command: the output is lazy and shows only a few lines on an iPad mini.
        var noDocs = false
        for w in weird {
            cli(w)
            switch w {
            case "set": XCTAssertTrue(text("usage: set NAME VALUE").waitForExistence(timeout: 2), "usage not shown")
            case "set ACRO_RP_RATE nan", "set ACRO_RP_RATE 1e40":
                XCTAssertTrue(text("not a finite number").waitForExistence(timeout: 2), "\(w) not refused as non-finite")
            case "set ACRO_RP_RATE 5000":
                // After LIC-03 descriptions are downloaded at runtime; without them the CLI refuses every `set` (no range check possible).
                noDocs = text("no parameter descriptions").waitForExistence(timeout: 2)
                XCTAssertTrue(noDocs || text("outside the range").exists, "5000 not refused (by range, or for missing descriptions)")
            case "set NOT_A_PARAM 1":
                XCTAssertTrue(text("Unknown parameter NOT_A_PARAM").waitForExistence(timeout: 2), "unknown name not reported")
            case "frobnicate":
                XCTAssertTrue(text("Unknown command 'frobnicate'").waitForExistence(timeout: 2), "the last answer is not in view")
            default: break
            }
        }
        shot("G11-cli-keyboard")
        assertRunning("CLI weird input")
        sleep(1)
        XCTAssertTrue(newDroneLines().filter { $0.contains("PARAM_SET") }.isEmpty, "weird CLI input wrote a parameter")
        cli("set acro_rp_rate = 300") // single spaces: a double space becomes ". " on Catalyst/iPad (NT-08)
        sleep(2)
        let sets = newDroneLines().filter { $0.contains("PARAM_SET ACRO_RP_RATE=") }
        note("PARAM_SETs: \(sets)")
        if noDocs {
            XCTAssertTrue(sets.isEmpty, "without descriptions the CLI must not write: \(sets)")
        } else {
            XCTAssertEqual(sets.count, 1, "the valid 'set acro_rp_rate = 300' should write exactly once")
            XCTAssertTrue(sets.first?.contains("=300.0") ?? false, "value written: \(sets)")
        }
        cli("set ACRO_RP_RATE 360") // restore
        shot("G11-cli")
    }

    /// NT-08: the CLI field keeps the system "double space inserts a period" shortcut, so "set  X  300" becomes "set. X. 300".
    func test_Z_NT08_cliDoubleSpaceBecomesPeriod() {
        launch(); connect()
        setupPage("Field CLI")
        cli("set  ACRO_RP_RATE  360")
        shot("NT08-cli-double-space")
        XCTAssertFalse(text("Unknown command 'set.'").exists, "NT-08: 'set  ACRO_RP_RATE  360' arrived as 'set. …'")
    }

    func test_P08_cliRefusedInNoviceAndWhenArmed() {
        guard requireDroneLog() else { return }
        launch(novice: true); connect()
        setupPage("Field CLI")
        cli("set ACRO_RP_RATE 310")
        XCTAssertTrue(text("Switch to Pro").waitForExistence(timeout: 2), "P-08: Novice set not refused")
        app.terminate()
        launch(novice: false); connect()
        drone("arm 1")
        sleep(2)
        setupPage("Field CLI")
        cli("set ACRO_RP_RATE 320")
        XCTAssertTrue(text("armed").waitForExistence(timeout: 2), "armed set not refused")
        sleep(1)
        XCTAssertTrue(newDroneLines().filter { $0.contains("PARAM_SET ACRO_RP_RATE") }.isEmpty, "P-08/P-11: a CLI write went out")
    }

    // MARK: P-02 4G host warning (ConnectView.looksLikeVPNOrPrivateHost)

    func test_P02_connect4GHostWarning() {
        let warning = "does not look like a VPN"
        let cases: [(String, Bool)] = [("100.101.102.103", false), ("8.8.8.8", true), ("drone.tail1234.ts.net", false),
                                       ("drone.example.com", true), ("192.168.1.20", false), ("fd7a:115c:a1e0::1", false),
                                       ("100.128.0.1", true)]
        // Stored hosts, one launch each: on iOS 26 the simulator can wait a minute per key press on this sheet.
        for (h, warn) in cases {
            launch(["-link.4g.host", h], kind: "4G / Internet")
            XCTAssertTrue(app.textFields["VPN IP or hostname (e.g. 100.x.y.z)"].firstMatch.waitForExistence(timeout: 8), "4G host field missing")
            sleep(1)
            XCTAssertEqual(text(warning).exists, warn, "P-02: host \(h) warning shown=\(text(warning).exists), expected \(warn)")
        }
        XCTAssertTrue(text("never expose port 5760").exists || text("no encryption").exists, "P-02: security footer missing")
        shot("P02-4g")
        // Typed: the warning follows the text.
        launch(kind: "4G / Internet")
        let host = app.textFields["VPN IP or hostname (e.g. 100.x.y.z)"].firstMatch
        XCTAssertTrue(host.waitForExistence(timeout: 8), "4G host field missing")
        for (h, warn) in [("8.8.8.8", true), ("100.101.102.103", false)] {
            typeInto(host, h)
            sleep(2)
            XCTAssertEqual(host.value as? String, h, "P-02: the field does not show what was typed")
            XCTAssertEqual(text(warning).exists, warn, "P-02: typed \(h), warning shown=\(text(warning).exists), expected \(warn)")
        }
    }

    // MARK: G8 AutoTune banner (mode 15)

    func test_G8_autotuneBanner() {
        guard requireDroneLog() else { return }
        launch(); connect(params: false)
        drone("mode 15")
        let banner = app.otherElements["autotune.banner"].firstMatch
        let headline = text("AutoTune: Tuning")
        XCTAssertTrue(headline.waitForExistence(timeout: 4) || banner.exists, "G8: banner not shown in mode 15")
        drone("text 6 AutoTune: Success")
        XCTAssertTrue(text("Tuning finished").waitForExistence(timeout: 4), "G8: Success did not change the headline")
        let discard = app.buttons["autotune.discard"].firstMatch.exists ? app.buttons["autotune.discard"].firstMatch
            : app.buttons.matching(NSPredicate(format: "label CONTAINS 'Switch to LOITER'")).firstMatch
        XCTAssertTrue(discard.exists, "G8: discard button missing")
        discard.tap()
        sleep(2)
        XCTAssertTrue(newDroneLines().contains { $0.contains("mode -> LOITER") }, "G8: discard did not switch to LOITER")
        XCTAssertFalse(text("AutoTune: Tuning").exists, "banner still shown after leaving AutoTune")
        shot("G8-autotune")
    }

    func test_conditionsAndNFZ_liveAndProviders() {
        launch(["-map.showNFZ", "YES"])
        connect()
        setupPage("Conditions & NFZ")

        let searchField = app.textFields["setup.conditions.searchField"].firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 3), "Conditions search field missing")
        typeInto(searchField, "37.6213, -122.3790")

        let verdict = app.staticTexts["setup.conditions.verdict"].firstMatch
        XCTAssertTrue(verdict.waitForExistence(timeout: 3), "Conditions verdict badge missing")

        // Only a fetched result or an explicit failure matches (tile titles and "Weather not loaded" do not), so
        // this holds online and offline.
        let outcome = app.staticTexts.matching(identifier: "setup.conditions.dataStatus").matching(
            NSPredicate(format: "label BEGINSWITH 'Weather fetched' OR label BEGINSWITH 'Weather unavailable'")
        ).firstMatch
        XCTAssertTrue(outcome.waitForExistence(timeout: 20), "Weather lookup ended in neither a result nor an error")
        // KSFO is inside Class B: NO-GO with airspace data, UNKNOWN without it, never GO.
        XCTAssertNotEqual(verdict.label, "GO", "KSFO must not read GO")
        sleep(2)
        assertRunning("Conditions & NFZ live lookup")
        shot("live-conditions-sfo")

        screen("Fly")
        XCTAssertTrue(app.buttons["map.nfz"].waitForExistence(timeout: 3), "Fly map.nfz button missing")
        XCTAssertTrue(app.buttons["map.nfzSearch"].waitForExistence(timeout: 3), "Fly map.nfzSearch button missing")
        sleep(2)
        shot("live-fly-nfz")
        assertRunning("Fly map with live NFZ overlays")
    }

    /// Nothing is looked up before the user said yes once; a searched place has to be picked on the map.
    func test_lookupsAskFirst_andSearchedPlaceIsPickedOnTheMap() {
        launch(["-lookups.consent.v1", "NO", "-MPScreen", "setup", "-MPSetupPage", "conditions"])
        connect()
        setupPage("Conditions & NFZ")
        let field = app.textFields["setup.conditions.searchField"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Conditions search field missing")
        typeInto(field, "37.6213, -122.3790")
        let allow = app.buttons["Allow"].firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 5), "no question before the first lookup")
        shot("lookups-question")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(text("Online lookups are off").waitForExistence(timeout: 5), "a refused lookup is not explained")
    }

    /// NT-07: the banner reads STATUSTEXT from up to 30 s before it appeared, so re-entering AutoTune shortly after a
    /// finished session starts with "Tuning finished" for the NEW session.
    func test_Z_NT07_autotuneBannerShowsStaleResult() {
        launch(); connect(params: false)
        drone("mode 15")
        sleep(2)
        drone("text 6 AutoTune: Success")
        sleep(2)
        drone("mode 5")
        sleep(3)
        drone("mode 15") // a new AutoTune session (e.g. the next axis) within 30 s
        sleep(3)
        shot("NT07-reentry")
        XCTAssertFalse(text("Tuning finished").exists, "NT-07: a new AutoTune session already says 'Tuning finished'")
    }
}
