import XCTest

/// FA-01: the app in every window size iPadOS can give it (Split View, Slide Over, Stage Manager, portrait). Mac Catalyst
/// only, where `-MPWindow WxH` sets the size. Every size is also saved as a picture (testing/artifacts/catalyst/...).
///   testing/sim/catalyst.sh uitest BreakTestUITestsWindow
final class BreakTestUITestsWindow: XCTestCase {
    #if targetEnvironment(macCatalyst)
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = true }
    override func tearDown() { app.terminate() }

    private func open(_ size: String, _ screen: String, _ extra: [String] = []) {
        app.terminate()
        trimSavedLogs()
        app.launchArguments = ["-lookups.consent.v1", "YES", "-MPAutoConnect", "tcp:127.0.0.1:5799", "-MPScreen", screen, "-MPWindow", size,
                               "-speech.enabled", "<false/>", "-camera.on", "NO", "-pilot.novice", "NO",
                               "-MPResetAirspace", "YES", "-map.showNFZ", "NO", "-map.showHazards", "NO"] + extra
        if let home = ProcessInfo.processInfo.environment["BREAKTEST_HOME"] { app.launchEnvironment["CFFIXED_USER_HOME"] = home }
        turnToLandscape()
        app.launch()
        sleep(6)
        let a = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        a.name = "WIN-\(size)-\(screen)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// Inside the window, and tappable.
    private func reachable(_ id: String, _ size: String, file: StaticString = #filePath, line: UInt = #line) {
        let e = element(id)
        guard e.waitForExistence(timeout: 6) else { return XCTFail("\(size): \(id) missing", file: file, line: line) }
        let window = app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1)
        XCTAssertTrue(window.contains(e.frame), "\(size): \(id) \(e.frame) leaves the window \(window)", file: file, line: line)
        XCTAssertTrue(e.isHittable, "\(size): \(id) is covered", file: file, line: line)
    }

    private func apart(_ a: String, _ b: String, _ size: String, file: StaticString = #filePath, line: UInt = #line) {
        let (x, y) = (element(a), element(b))
        guard x.exists, y.exists else { return }
        XCTAssertFalse(x.frame.insetBy(dx: 1, dy: 1).intersects(y.frame.insetBy(dx: 1, dy: 1)),
                       "\(size): \(a) \(x.frame) and \(b) \(y.frame) overlap", file: file, line: line)
    }

    /// One size per test, so that a failure names the size and the tests can run on their own.
    private func checkFly(_ size: String) {
        open(size, "fly")
        for id in ["dock.arm", "dock.takeoff", "dock.hold", "dock.rtl", "dock.land", "map.menu", "map.zoomIn", "map.hazards",
                   "topbar.mode"] { reachable(id, size) }
        for tool in ["map.hazards", "map.clearTrail", "map.centerHome"] { apart("dock.arm", tool, size) }
        // The slide-to-confirm bar has to fit between the HUD and the dock.
        element("dock.arm").tap()
        sleep(1)
        let bar = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        bar.name = "WIN-\(size)-fly-confirm"
        bar.lifetime = .keepAlways
        add(bar)
        XCTAssertEqual(app.state, .runningForeground, size)
    }

    func test_fly_1366x1024() { checkFly("1366x1024") }
    func test_fly_1180x820() { checkFly("1180x820") }
    func test_fly_980x740() { checkFly("980x740") }
    func test_fly_820x1100() { checkFly("820x1100") }
    func test_fly_700x600() { checkFly("700x600") }
    func test_fly_590x820() { checkFly("590x820") }

    /// The manual-control panel (rover) may never cover the dock with ARM and RTL, also with the flight display open.
    func test_controlPanelStaysOffTheDock() {
        drone("vtype 10")
        defer { drone("vtype 2") }
        for (size, hud) in [("1180x820", "NO"), ("1024x768", "NO"), ("820x1100", "YES"), ("700x600", "YES"), ("700x600", "NO"),
                            ("590x820", "YES"), ("507x820", "YES")] {
            open(size, "fly", ["-manual.useGamepad", "NO", "-MPTab", "control", "-fly.hudHiddenNarrow", hud, "-fly.hudHidden", hud])
            sleep(3)
            let panel = element("drawer.control")
            guard panel.waitForExistence(timeout: 6) else { XCTFail("\(size): no control panel"); continue }
            let name = "\(size) flight display \(hud == "YES" ? "small" : "open")"
            XCTAssertTrue(app.staticTexts["Left: throttle"].firstMatch.exists || element("Left: throttle").exists, "\(name): no sticks")
            // The identifier sits on the title only: Close is at the right edge, and a wider page would push it out.
            let right = app.buttons["Close"].firstMatch.frame.maxX + 12
            XCTAssertGreaterThan(right - panel.frame.minX, 100, "\(name): panel not measured")
            for id in ["dock.arm", "dock.rtl"] {
                XCTAssertLessThanOrEqual(right, element(id).frame.minX + 1, "\(name): the panel covers \(id)")
                XCTAssertTrue(element(id).isHittable, "\(name): \(id) is covered")
            }
            let a = XCTAttachment(string: "\(name): panel \(panel.frame.minX - 12) to \(right), ARM \(element("dock.arm").frame)")
            a.name = "NOTE-control-\(size)-\(hud)"; a.lifetime = .keepAlways; add(a)
        }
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

    func test_otherScreens_everySize() {
        for size in ["1180x820", "820x1100", "700x600", "590x820"] {
            for screen in ["plan", "setup", "params", "novice"] {
                open(size, screen)
                reachable("screen.fly", size)
                XCTAssertEqual(app.state, .runningForeground, "\(size) \(screen)")
            }
        }
    }

    func test_tooSmall_showsTheCoverAndNoControls() {
        open("400x700", "fly")
        XCTAssertTrue(element("window.tooSmall").waitForExistence(timeout: 6))
        XCTAssertFalse(element("dock.arm").isHittable, "a flight control is reachable under the cover")
    }
    #endif
}
