import XCTest

/// Takes the README pictures for `scripts/readme_screenshots.sh`; skipped in every other run.
/// A UI test, because only XCUITest can turn the simulator to landscape without clicking in the Simulator app.
final class BreakTestUITestsReadme: XCTestCase {
    #if !targetEnvironment(macCatalyst)
    func test_readmeScreenshots() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["README_SHOTS"] == "1", "only for readme_screenshots.sh")
        // The simulated copter waits on the ground for Plan, Setup, Params and Novice and flies its mission for the Fly pictures.
        drone("reset"); drone("vtype 2"); drone("tour")
        defer { drone("reset") }
        for (name, screen, wait) in [("02-plan", "plan", 10), ("03-setup", "setup", 10), ("04-params", "params", 12),
                                     ("05-novice", "novice", 8), ("01-fly", "fly", 8), ("06-actions", "fly", 8)] {
            let app = XCUIApplication()
            // No zones or hazards left over from other tests in a store picture.
            app.launchArguments = ["-lookups.consent.v1", "YES", "-MPAutoConnect", "tcp:127.0.0.1:5799", "-MPScreen", screen, "-speech.enabled", "<false/>", "-camera.on", "NO",
                                   "-MPResetAirspace", "YES", "-map.showNFZ", "NO", "-map.showHazards", "NO"]
            turnToLandscape()
            app.launch()
            sleep(UInt32(wait))
            if screen == "plan" || screen == "fly" { readMission(app) }
            if screen == "fly" {
                app.buttons["screen.fly"].firstMatch.tap()
                drone("reset"); drone("tour"); sleep(2)
                app.buttons["map.clearTrail"].firstMatch.tap()
                let note = app.buttons["Dismiss"].firstMatch // "Read 7 mission items"
                if note.exists { note.tap() }
                drone("arm 1"); drone("mode 3")
                sleep(46) // on the way between the second and the third waypoint
                if name == "06-actions" { app.buttons["Actions"].firstMatch.tap(); sleep(2) }
            }
            XCTAssertEqual(app.state, .runningForeground, "\(name): app not running")
            // Redrawn, so that the pixels are upright: the raw picture is portrait or carries a rotation flag.
            let raw = XCUIScreen.main.screenshot().image
            let format = UIGraphicsImageRendererFormat()
            format.scale = raw.scale
            format.opaque = true
            let upright = UIGraphicsImageRenderer(size: raw.size, format: format).image { _ in raw.draw(at: .zero) }
            XCTAssertGreaterThan(upright.size.width, upright.size.height, "\(name): not landscape")
            let a = XCTAttachment(image: upright, quality: .original)
            a.name = "README-\(name)"
            a.lifetime = .keepAlways
            add(a)
            app.terminate()
        }
    }

    private func readMission(_ app: XCUIApplication) {
        app.buttons["screen.plan"].firstMatch.tap()
        sleep(3)
        let read = app.buttons["Read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 5), "no Read button")
        read.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '7 in mission'")).firstMatch.waitForExistence(timeout: 10),
                      "the mission was not read")
        sleep(3)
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
    #endif
}
