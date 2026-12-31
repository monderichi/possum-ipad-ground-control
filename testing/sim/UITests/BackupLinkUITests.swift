import XCTest

/// ExpressLRS as the backup of the 4G link, as a pilot sees it. sim.sh and catalyst.sh start the simulated drone with two links:
/// TCP 5799 ("4G") and UDP 5788 ("the backpack"); "link main off" cuts the first one like a dead cell.
final class BreakTestUITestsBackup: XCTestCase {
    private var app: XCUIApplication!

    override func tearDown() {
        drone("link main on")
        drone("link backup on")
        drone("reset")
        app?.terminate()
    }

    private func launch(_ extra: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-lookups.consent.v1", "YES", "-MPScreen", "fly", "-speech.enabled", "<false/>", "-pilot.novice", "NO", "-camera.on", "NO",
                               "-link.kind", "4G / Internet", "-link.4g.host", "127.0.0.1", "-link.4g.port", "5799",
                               "-map.showNFZ", "NO", "-map.showHazards", "NO"] + extra
        if let home = ProcessInfo.processInfo.environment["BREAKTEST_HOME"] { app.launchEnvironment["CFFIXED_USER_HOME"] = home }
        turnToLandscape()
        app.launch()
        if !sheet.waitForExistence(timeout: 10) { app.buttons["status.link"].firstMatch.tap() }
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "Connect sheet not shown")
    }

    private var sheet: XCUIElement { app.collectionViews.firstMatch }
    private var connect: XCUIElement { app.buttons["connect.button"] }
    private var pill: String { app.buttons["status.link"].firstMatch.value as? String ?? "-" }

    private func scroll(to e: XCUIElement) {
        for _ in 0..<8 where !(e.exists && e.isHittable) {
            #if targetEnvironment(macCatalyst)
            sheet.scroll(byDeltaX: 0, deltaY: -150)
            #else
            sheet.swipeUp(velocity: .slow)
            #endif
        }
    }

    private func wait(_ seconds: Double, _ what: String, _ ok: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if ok() { return }; usleep(300_000) }
        shot("failed")
        XCTFail("\(what): link '\(pill)'")
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        a.name = "backup-" + name
        a.lifetime = .keepAlways
        add(a)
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
    }

    func test_4gFails_expressLRSTakesOver_and4GReturns() {
        continueAfterFailure = false
        launch(["-link.4g.backup", "YES", "-link.4g.backup.host", "127.0.0.1", "-link.4g.backup.port", "5788"])
        scroll(to: connect)
        shot("connect")
        connect.tap()
        wait(20, "backup not ready") { pill.hasSuffix("Backup: Ready") }
        shot("ready")
        drone("link main off")
        wait(9, "ExpressLRS did not take over") { pill.contains("ExpressLRS backup") && pill.contains("In use") }
        shot("in-use")
        drone("mode 5") // a mode change of the vehicle is seen over the backup
        wait(5, "no telemetry over ExpressLRS") { (app.buttons["topbar.mode"].firstMatch.label
            + (app.buttons["topbar.mode"].firstMatch.value as? String ?? "")).uppercased().contains("LOITER") }
        drone("link main on")
        wait(40, "4G did not return") { pill.hasSuffix("Backup: Ready") && !pill.contains("ExpressLRS backup") }
        shot("back")
    }

    func test_backupSettings_onlyWhenSwitchedOn_andChecked() {
        launch(["-link.4g.backup", "NO"])
        let toggle = app.switches["connect.backup"].firstMatch
        scroll(to: toggle)
        XCTAssertTrue(toggle.isHittable, "no backup switch in the 4G settings")
        XCTAssertFalse(app.staticTexts["Backpack IP"].exists)
        app.terminate()
        launch(["-link.4g.backup", "YES", "-link.4g.backup.port", "0"])
        scroll(to: connect)
        XCTAssertFalse(connect.isEnabled, "Connect works with an invalid backup port")
        shot("invalid-port")
    }
}
