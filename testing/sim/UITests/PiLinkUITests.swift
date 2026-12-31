import XCTest

/// The whole way over a companion computer: flight controller - serial - mavlink-router - network - app, and `tools/pi_camera.sh`
/// next to it. Runs only with TEST_RUNNER_PI_HOST=<address> (see testing/README.md); the drone there must be a simulated one.
/// With TEST_RUNNER_PI_PHASES=1 the network at the other end changes while flying: `testing/sim/pi_link_phases.sh`.
final class BreakTestUITestsPiLink: XCTestCase {
    private var app: XCUIApplication!

    private func label(_ id: String) -> String {
        let e = app.descendants(matching: .any).matching(identifier: id).firstMatch
        return e.exists ? "\(e.label) \(e.value as? String ?? "")" : "-"
    }

    /// Armed and at the takeoff height (10 m), as the altitude card shows it.
    private var flying: Bool {
        label("topbar.armed").uppercased().contains("ARMED") && !label("topbar.armed").uppercased().contains("DISARMED")
            && app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Now 9.' OR label CONTAINS 'Now 10.'")).firstMatch.exists
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        a.name = "pi-" + name
        a.lifetime = .keepAlways
        add(a)
    }

    private func wait(_ seconds: Double, _ what: String, _ ok: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if ok() { return }; usleep(400_000) }
        shot("failed")
        XCTFail("\(what): link '\(label("status.link"))', mode '\(label("topbar.mode"))', armed '\(label("topbar.armed"))', camera '\(label("hud.cameraStatus"))'")
    }

    private func slide() {
        let s = app.descendants(matching: .any).matching(identifier: "confirm.slider").firstMatch
        XCTAssertTrue(s.waitForExistence(timeout: 5), "no slider")
        let y = s.frame.height / 2
        let o = s.coordinate(withNormalizedOffset: .zero)
        o.withOffset(CGVector(dx: 20, dy: y)).press(forDuration: 0.1, thenDragTo: o.withOffset(CGVector(dx: s.frame.width - 4, dy: y)))
    }

    func test_flyOverThePi() throws {
        let env = ProcessInfo.processInfo.environment
        guard let host = env["PI_HOST"] else { throw XCTSkip("PI_HOST is not set") }
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-lookups.consent.v1", "YES", "-MPScreen", "fly", "-speech.enabled", "<false/>", "-pilot.novice", "NO", "-camera.on", "NO",
                               "-camera.source", "network", "-link.kind", "4G / Internet", "-link.4g.host", host, "-link.4g.port", "5760",
                               "-actions.takeoffAlt", "10", "-map.showNFZ", "NO", "-map.showHazards", "NO"]
        turnToLandscape()
        app.launch()

        // Connect like a pilot: the Connect sheet, link type 4G.
        let connect = app.buttons["connect.button"]
        if !app.collectionViews.firstMatch.waitForExistence(timeout: 10) { app.buttons["status.link"].firstMatch.tap() }
        XCTAssertTrue(app.collectionViews.firstMatch.waitForExistence(timeout: 5), "Connect sheet not shown")
        for _ in 0..<5 where !(connect.exists && connect.isHittable) { app.collectionViews.firstMatch.swipeUp() }
        shot("connect")
        connect.tap()
        wait(40, "no telemetry over the Pi") { label("topbar.mode").contains("Stabilize") }

        // One tap for the camera.
        app.buttons["hud.camera"].tap()
        let pi = app.buttons["camera.companion"]
        XCTAssertTrue(app.textFields["camera.address"].waitForExistence(timeout: 8), "camera sheet not shown")
        for _ in 0..<4 where !(pi.exists && pi.isHittable) { app.collectionViews.firstMatch.swipeUp() }
        pi.tap()
        wait(20, "camera of the Pi") { label("camera.status").hasPrefix("Live") }
        shot("camera-sheet")
        app.buttons["Done"].firstMatch.tap()
        wait(8, "camera behind the horizon") { label("hud.cameraStatus").contains("live") }

        // Guided, arm, take off to 10 m. The simulated drone needs up to a minute for its position first.
        app.buttons["dock.takeoff"].tap()
        let guided = app.buttons["takeoff.guided"]
        XCTAssertTrue(guided.waitForExistence(timeout: 5), "takeoff panel not shown")
        shot("takeoff-panel")
        for _ in 0..<12 where guided.waitForExistence(timeout: 2) { guided.tap(); sleep(5) }
        wait(10, "Guided") { label("topbar.mode").contains("Guided") }
        // ArduPilot disarms by itself after 10 s on the ground, so launch right after arming, and try again if it was too late.
        for _ in 0..<8 where !flying {
            app.buttons["dock.arm"].tap()
            slide()
            let launch = app.buttons["takeoff.launch"]
            if !launch.waitForExistence(timeout: 1) { app.buttons["dock.takeoff"].tap() }
            let end = Date().addingTimeInterval(5)
            while Date() < end, !launch.isEnabled { usleep(200_000) }
            if launch.isEnabled { launch.tap() }
            let up = Date().addingTimeInterval(12)
            while Date() < up, !flying { usleep(500_000) }
        }
        XCTAssertTrue(flying, "did not take off: \(label("topbar.armed"))")
        sleep(3)
        shot("flying")

        guard env["PI_PHASES"] == "1" else { return }
        // Seconds from here, as in pi_link_phases.sh.
        let phases = [("good", 0.0), ("4g", 20), ("weak", 50), ("outage", 85), ("back", 100)]
        var seen: [String: [(camera: String, link: String)]] = [:]
        let start = Date()
        NSLog("PI-PHASES-START")
        var last = ""
        while Date().timeIntervalSince(start) < 145 {
            let t = Date().timeIntervalSince(start)
            let phase = phases.last { t >= $0.1 }!
            let now = (label("hud.cameraStatus"), app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN {'banner.link.lost', 'banner.noHeartbeat'}")).firstMatch.exists ? "lost" : "ok")
            NSLog("PI %@ %.0f camera '%@' link %@", phase.0, t, now.0, now.1)
            if t > phase.1 + 10 { // give each change time to show
                seen[phase.0, default: []].append(now)
                if last != phase.0 { last = phase.0; shot("phase-" + phase.0) }
            }
            sleep(2)
        }
        func live(_ p: String) -> Double {
            let s = seen[p] ?? []
            return Double(s.filter { $0.camera.contains("live") }.count) / Double(max(1, s.count))
        }
        continueAfterFailure = true
        for p in phases { XCTAssertGreaterThanOrEqual(seen[p.0]?.count ?? 0, 2, "\(p.0): too few samples, nothing proven") }
        XCTAssertEqual(live("good"), 1, "good link: picture lost")
        XCTAssertGreaterThan(live("4g"), 0.8, "4G-like link: picture lost")
        XCTAssertFalse((seen["4g"] ?? []).contains { $0.link == "lost" }, "4G-like link: telemetry lost")
        XCTAssertFalse((seen["weak"] ?? []).contains { $0.link == "lost" }, "weak link: telemetry lost")
        XCTAssertEqual(live("outage"), 0, "no link at all, but the camera still says live")
        XCTAssertTrue((seen["outage"] ?? []).contains { $0.link == "lost" }, "no link at all, but no warning")
        if env["PI_LOW"] == "1" { XCTAssertGreaterThan(live("weak"), 0.8, "weak link: the small picture should get through") }
        // Needs a picture that fills its 2 Mbit/s: `v4l2-ctl -c test_pattern=21` (noise) on the stand-in Pi.
        else { XCTAssertTrue((seen["weak"] ?? []).contains { $0.camera.contains("too late") }, "weak link: the late picture was not noticed") }
        wait(20, "camera back after the outage") { label("hud.cameraStatus").contains("live") }
        wait(20, "telemetry back after the outage") {
            !app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN {'banner.link.lost', 'banner.noHeartbeat'}")).firstMatch.exists && label("topbar.mode").contains("Guided")
        }
        XCTAssertTrue(flying, "not flying any more: \(label("topbar.armed"))")
        shot("after")
    }
}
