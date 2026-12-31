// Setup › Claude access: off at every launch, consent before the first switch-on, then address, code and command; off again.
//   testing/sim/sim.sh uitest BreakTestUITestsClaudeAccess
import XCTest

final class BreakTestUITestsClaudeAccess: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = true }
    override func tearDown() {
        shot("end")
        app?.terminate()
    }

    private func launch() {
        app = XCUIApplication()
        app.launchArguments = ["-lookups.consent.v1", "YES", "-MPScreen", "setup", "-MPSetupPage", "claude", "-speech.enabled", "<false/>", "-camera.on", "NO",
                               "-safety.ack.v4", "YES", "-claudeAccess.consent.v1", "NO"]
        if let home = ProcessInfo.processInfo.environment["BREAKTEST_HOME"] { app.launchEnvironment["CFFIXED_USER_HOME"] = home }
        turnToLandscape()
        app.launch()
    }

    private func shot(_ name: String) {
        guard let app, app.state == .runningForeground else { return }
        let a = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        a.name = "CLAUDE-\(name)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func flip() {
        // The row is one element; the switch itself is inside it.
        app.switches["claude.toggle"].switches.firstMatch.tap()
    }

    private func waitFor(_ id: String, label: String) -> Bool {
        app.staticTexts.matching(identifier: id).matching(NSPredicate(format: "label ENDSWITH %@", ", " + label)).firstMatch.waitForExistence(timeout: 8)
    }

    func test_offByDefault_consent_on_off() {
        launch()
        // With no vehicle the Connect sheet opens by itself and covers the page.
        let close = app.buttons["Close"].firstMatch
        if close.waitForExistence(timeout: 20) { close.tap() }
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: close)
        waitForExpectations(timeout: 10)
        let toggle = app.switches["claude.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 20), "Claude access page not shown")
        XCTAssertEqual(toggle.value as? String, "0", "must be off at launch")
        XCTAssertFalse(element("claude.code").exists, "no code while off")
        shot("off")

        flip()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "no consent question")
        shot("consent")
        alert.buttons["Cancel"].tap()
        XCTAssertEqual(toggle.value as? String, "0", "Cancel must leave it off")

        flip()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Allow and switch on"].tap()
        XCTAssertTrue(waitFor("claude.state", label: "On"), "not listening")
        XCTAssertEqual(toggle.value as? String, "1")
        let code = element("claude.code")
        XCTAssertTrue(code.waitForExistence(timeout: 5), "no code shown")
        let shown = code.label.components(separatedBy: ", ").last ?? ""
        XCTAssertEqual(shown.count, 30, code.label) // 26 characters and 4 dashes
        XCTAssertTrue(element("claude.address").exists, "no address shown")
        XCTAssertTrue(element("claude.port").label.contains("8765"))
        shot("on")
        let command = element("claude.command")
        scrollTo(command, in: app.collectionViews.firstMatch)
        XCTAssertTrue(command.label.contains("claude mcp add --transport http possum http://"), command.label)
        XCTAssertTrue(command.label.contains("Authorization: Bearer " + shown), "the command carries the code")
        shot("command")
        for _ in 0..<3 where !toggle.isHittable { app.collectionViews.firstMatch.swipeDown() }

        flip()
        XCTAssertTrue(waitFor("claude.state", label: "Off"))
        XCTAssertFalse(element("claude.code").exists, "code still shown after off")
        shot("off-again")
    }
}
