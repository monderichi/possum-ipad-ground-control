// Camera feed behind the horizon, against testing/sim/fake_camera.py (real H.264 / H.265 / MJPEG pictures: left half green,
// right half magenta):   testing/sim/sim.sh uitest BreakTestUITestsCamera
// The colour checks look at the screen itself, so "live" without a picture on screen fails.
import XCTest

final class BreakTestUITestsCamera: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = true }
    override func tearDown() {
        shot("end")
        app?.terminate()
    }

    private func launch(_ address: String?, _ extra: [String] = []) throws {
        #if targetEnvironment(macCatalyst)
        try XCTSkipUnless(Self.answers(), "catalyst.sh starts no fake camera")
        #else
        XCTAssertTrue(Self.answers(), "fake_camera.py is not running")
        #endif
        app = XCUIApplication()
        app.launchArguments = ["-lookups.consent.v1", "YES", "-MPAutoConnect", "tcp:127.0.0.1:5799", "-MPScreen", "fly", "-speech.enabled", "<false/>",
                               "-pilot.novice", "NO", "-camera.source", "network", "-nfz.provider", "FAA Open Data (US · Free)", "-MPResetAirspace", "YES"]
            + (address.map { ["-camera.on", "YES", "-camera.address", $0] } ?? ["-camera.on", "NO"]) + extra
        if let home = ProcessInfo.processInfo.environment["BREAKTEST_HOME"] {
            app.launchEnvironment["CFFIXED_USER_HOME"] = home
        }
        turnToLandscape()
        app.launch()
        XCTAssertTrue(app.buttons["screen.fly"].waitForExistence(timeout: 20), "app not ready")
        let pill = app.buttons["hud.pill"]
        if pill.waitForExistence(timeout: 2) { pill.tap() } // the app remembers a hidden flight display
        XCTAssertTrue(app.buttons["hud.camera"].waitForExistence(timeout: 20), "camera button missing")
    }

    /// A 404 is an answer too.
    private static func answers() -> Bool {
        guard let url = URL(string: "http://127.0.0.1:5796/nothing") else { return false }
        let done = DispatchSemaphore(value: 0)
        var ok = false
        URLSession.shared.dataTask(with: url) { _, r, _ in ok = r != nil; done.signal() }.resume()
        _ = done.wait(timeout: .now() + 5)
        return ok
    }

    private func shot(_ name: String) {
        guard let app, app.state == .runningForeground else { return }
        let a = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        a.name = "CAM-\(name)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func status(_ part: String, _ timeout: TimeInterval) -> Bool {
        app.descendants(matching: .any).matching(identifier: "hud.cameraStatus")
            .matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch.waitForExistence(timeout: timeout)
    }

    /// Share of green and magenta points in the flight display (both about a third or more when the test picture is shown).
    private func colours() throws -> (green: Double, magenta: Double) {
        let button = app.buttons["hud.camera"].frame
        let window = app.windows.firstMatch
        // Redrawn upright: the raw pixels of a landscape screenshot can be portrait with a rotation flag.
        let raw = window.screenshot().image
        let image = try XCTUnwrap(UIGraphicsImageRenderer(size: raw.size).image { _ in raw.draw(at: .zero) }.cgImage)
        let scale = CGFloat(image.width) / window.frame.width
        // The display is 348 x 206 pt; the button sits 6 pt from its bottom right corner.
        let area = CGRect(x: (button.maxX + 6 - 348) * scale, y: (button.maxY + 6 - 206) * scale, width: 348 * scale, height: 206 * scale)
        let part = try XCTUnwrap(image.cropping(to: area))
        let w = 58, h = 34
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let c = try XCTUnwrap(CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        c.draw(part, in: CGRect(x: 0, y: 0, width: w, height: h))
        var green = 0, magenta = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            let (r, g, b) = (Int(px[i]), Int(px[i + 1]), Int(px[i + 2]))
            if g > r + 60 && g > b + 60 { green += 1 }
            if r > g + 60 && b > g + 60 { magenta += 1 }
        }
        return (Double(green) / Double(w * h), Double(magenta) / Double(w * h))
    }

    private func assertPicture(_ shown: Bool, _ name: String) throws {
        let c = try colours()
        shot(name)
        if shown {
            XCTAssertTrue(c.green > 0.2 && c.magenta > 0.2, "\(name): the camera picture is not on screen (\(c))")
        } else {
            XCTAssertTrue(c.green < 0.05 && c.magenta < 0.05, "\(name): a camera picture is still on screen (\(c))")
        }
    }

    func test_addCamera_fromTheFlightDisplay() throws {
        try launch(nil)
        try assertPicture(false, "before")
        app.buttons["hud.camera"].tap()
        let field = app.textFields["camera.address"]
        XCTAssertTrue(field.waitForExistence(timeout: 8), "camera sheet not shown")
        field.tap()
        if let old = field.value as? String, old.hasPrefix("rtsp") || old.hasPrefix("http"), old != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText("127.0.0.1:5797/live") // rtsp:// is added
        // The announced camera adds rows while the field has the focus: it stays in sight, and so does Connect (BUG-044).
        sleep(1)
        shot("typing")
        XCTAssertTrue(field.isHittable, "the address field is covered")
        let keys = app.keyboards.firstMatch
        if keys.exists {
            XCTAssertTrue(field.exists && field.frame.maxY <= keys.frame.minY + 1 && field.frame.minY > 0, "the address is typed out of sight")
            XCTAssertTrue(app.buttons["camera.connect"].isHittable, "Connect is out of reach with the keyboard up")
        }
        app.buttons["camera.connect"].tap()
        let live = app.staticTexts.matching(identifier: "camera.status").matching(NSPredicate(format: "label == 'Live'")).firstMatch
        XCTAssertTrue(live.waitForExistence(timeout: 15), "not live in the sheet")
        shot("sheet")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(status("live", 5), "HUD does not say live")
        sleep(1)
        try assertPicture(true, "h264")
        // Off again: the drawn horizon is back.
        app.buttons["hud.camera"].tap()
        let toggle = app.switches["camera.on"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        app.buttons["Done"].firstMatch.tap()
        sleep(2)
        try assertPicture(false, "off")
    }

    /// One tap for the camera of the Pi that also passes on the telemetry.
    func test_cameraOfTheDronesPi() throws {
        try launch(nil, ["-link.kind", "4G / Internet", "-link.4g.host", "127.0.0.1"])
        app.buttons["hud.camera"].tap()
        let pi = app.buttons["camera.companion"]
        XCTAssertTrue(app.textFields["camera.address"].waitForExistence(timeout: 8), "camera sheet not shown")
        for _ in 0..<4 where !(pi.exists && pi.isHittable) { app.collectionViews.firstMatch.swipeUp() }
        pi.tap()
        let live = app.staticTexts.matching(identifier: "camera.status").matching(NSPredicate(format: "label == 'Live'")).firstMatch
        XCTAssertTrue(live.waitForExistence(timeout: 15), "not live")
        shot("pi")
    }

    func test_otherFormats_andPacketLoss() throws {
        for (name, address) in [("mjpeg", "http://127.0.0.1:5796/mjpeg"), ("mjpeg-plain", "http://127.0.0.1:5796/plain"),
                                ("hevc", "rtsp://127.0.0.1:5797/hevc"), ("lossy", "rtsp://127.0.0.1:5797/lossy")] {
            try launch(address)
            XCTAssertTrue(status("live", 20), "\(name): not live")
            sleep(1)
            try assertPicture(true, name)
            app.terminate()
        }
    }

    /// QGroundControl's default way: the camera sends RTP to port 5600; the codec is found out.
    func test_udpVideo_bothCodecs() throws {
        for port in ["5600", "5601"] {
            try launch("", ["-camera.source", "udp", "-camera.port", port])
            XCTAssertTrue(status("live", 20), "UDP \(port): not live")
            sleep(1)
            try assertPicture(true, "udp-\(port)")
            app.terminate()
        }
        try launch("", ["-camera.source", "udp", "-camera.port", "14550"])
        XCTAssertTrue(status("telemetry", 10), "a telemetry port is accepted for video")
        app.terminate()
        try launch("", ["-camera.source", "udp", "-camera.port", "5777"])
        XCTAssertTrue(status("Waiting for video on port 5777", 10), "nothing says what the app waits for")
    }

    /// The vehicle announces its camera over MAVLink (fake_drone.py answers MAV_CMD_REQUEST_MESSAGE 269).
    func test_cameraAnnouncedByTheVehicle() throws {
        try launch(nil)
        sleep(3)
        app.buttons["hud.camera"].tap()
        let found = app.buttons["camera.announced"].firstMatch
        if !found.waitForExistence(timeout: 6) { app.buttons["camera.ask"].firstMatch.tap() }
        XCTAssertTrue(found.waitForExistence(timeout: 8), "announced camera not listed")
        shot("announced")
        found.tap()
        let live = app.staticTexts.matching(identifier: "camera.status").matching(NSPredicate(format: "label == 'Live'")).firstMatch
        XCTAssertTrue(live.waitForExistence(timeout: 15), "announced camera not live")
        app.buttons["Done"].firstMatch.tap()
        sleep(1)
        try assertPicture(true, "announced")
    }

    /// Pictures that arrive, but later and later, are not live either.
    func test_latePicture_isTakenAway() throws {
        try launch("rtsp://127.0.0.1:5797/slow")
        XCTAssertTrue(status("live", 20), "not live")
        XCTAssertTrue(status("too late", 15), "a stream that lags behind still counts as live")
        try assertPicture(false, "late")
    }

    /// Connect again and again while pictures arrive: no crash, one stream at a time, the last camera wins.
    func test_reconnectWhileStreaming() throws {
        try launch("rtsp://127.0.0.1:5797/live")
        XCTAssertTrue(status("live", 20), "not live")
        app.buttons["hud.camera"].tap()
        let connect = app.buttons["camera.connect"]
        for _ in 0..<4 where !(connect.exists && connect.isHittable) { app.collectionViews.firstMatch.swipeUp() }
        for _ in 0..<10 { connect.tap() }
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(status("live", 15), "not live after connecting ten times")
        sleep(1)
        try assertPicture(true, "reconnected")
        XCTAssertEqual(Self.viewers(), "1", "old streams are still open")
    }

    private static func viewers() -> String? {
        URL(string: "http://127.0.0.1:5796/viewers").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    /// The safety rule: a frozen picture must disappear, and come back when the camera sends again.
    func test_frozenPicture_isTakenAway() throws {
        try launch("rtsp://127.0.0.1:5797/freeze")
        XCTAssertTrue(status("live", 20), "not live")
        XCTAssertTrue(status("No video", 15), "a frozen stream still counts as live")
        try assertPicture(false, "frozen")
        XCTAssertTrue(status("live", 20), "no new connection after the freeze")
    }

    func test_problems_areNamed() throws {
        try launch("rtsp://127.0.0.1:5797/wrong")
        XCTAssertTrue(status("404", 15), "404 not named")
        app.terminate()
        try launch("rtsp://127.0.0.1:5797/secure", ["-camera.user", ""])
        XCTAssertTrue(status("password", 15), "login not asked for")
        app.buttons["hud.camera"].tap()
        let user = app.textFields["camera.user"]
        XCTAssertTrue(user.waitForExistence(timeout: 8))
        user.tap(); user.typeText("pilot")
        let password = app.secureTextFields["camera.password"]
        password.tap(); password.typeText("test pass\n") // Return connects
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(status("live", 15), "login with the right password fails")
        // Another host, typed over the old address: it must not get this camera's login.
        app.buttons["hud.camera"].tap()
        let address = app.textFields["camera.address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40) + "rtsp://localhost:5797/secure\n")
        let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'rtsp://localhost:5797/secure'"), object: address)
        // XCTest gets the new text some seconds late (the recording shows it at once).
        XCTAssertEqual(XCTWaiter.wait(for: [typed], timeout: 20), .completed, "address shows \(address.value ?? "nothing")")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(status("password", 15), "the login went to another host")
    }

    /// Leaving Fly ends the stream, coming back starts it; hiding the flight display too.
    func test_cameraStopsWithTheDisplay_andReturns() throws {
        try launch("rtsp://127.0.0.1:5797/live")
        XCTAssertTrue(status("live", 20), "not live")
        app.buttons["Setup"].firstMatch.tap()
        sleep(3)
        XCTAssertEqual(Self.viewers(), "0", "the stream goes on although nobody can see it")
        app.buttons["Fly"].firstMatch.tap()
        XCTAssertTrue(status("live", 15), "not live after coming back")
        app.buttons["hud.hide"].tap()
        XCTAssertTrue(app.buttons["hud.pill"].waitForExistence(timeout: 5))
        app.buttons["hud.pill"].tap()
        XCTAssertTrue(status("live", 15), "not live after hiding the display")
        #if !targetEnvironment(macCatalyst)
        XCUIDevice.shared.press(.home)
        sleep(4)
        app.activate()
        XCTAssertTrue(status("live", 20), "not live after the background")
        #endif
        sleep(1)
        try assertPicture(true, "after-background")
    }
}
