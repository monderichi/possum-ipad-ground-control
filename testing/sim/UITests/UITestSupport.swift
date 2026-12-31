import XCTest

// Shared helpers for the Catalyst UI tests (macOS 26: lazy Forms, ever-growing saved-log list).
extension XCTestCase {
    /// Taps an item of an open menu. On iPadOS 26 XCUITest calls menu items "not hittable" although they are open and in
    /// the right place, and `tap()` then fails: tap the item's centre.
    func tapMenuItem(_ item: XCUIElement) {
        #if targetEnvironment(macCatalyst)
        item.tap()
        #else
        sleep(1)  // the menu is still growing
        item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        #endif
    }

    /// Call before every launch. The app is landscape only: on an iPad standing in portrait, iPadOS shows it shrunk between
    /// black bars, and XCUITest then reports menu items in screen coordinates while the rest uses the app's own.
    func turnToLandscape() {
        #if targetEnvironment(macCatalyst)
        // "Your computer was restarted because of a problem" stays above every window and takes the clicks.
        let ignore = XCUIApplication(bundleIdentifier: "com.apple.DiagnosticsReporter").buttons["Ignore"].firstMatch
        if ignore.exists { ignore.tap() }
        #else
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
    }

    /// A SwiftUI `Menu` is a button on the iPad and a menu or pop-up button on Mac Catalyst.
    func mapMenu(_ app: XCUIApplication) -> XCUIElement {
        let kinds = [app.buttons, app.menuButtons, app.popUpButtons].map { $0["map.menu"].firstMatch }
        return kinds.first(where: { $0.exists }) ?? kinds[0]
    }

    /// Opens Offline maps from the Fly map's menu.
    func openOfflineMaps(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        mapMenu(app).tap()
        #if targetEnvironment(macCatalyst)
        let item = app.menuItems["Offline maps\u{2026}"].firstMatch
        #else
        let item = app.buttons["Offline maps\u{2026}"].firstMatch
        #endif
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Offline maps menu item missing", file: file, line: line)
        tapMenuItem(item)
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 8), "Offline maps did not open", file: file, line: line)
    }

    /// Scrolls `container` in small steps until `el` is in the accessibility tree and hittable (SwiftUI Forms/Lists are lazy).
    func scrollTo(_ el: XCUIElement, in container: XCUIElement, maxSwipes: Int = 30) {
        #if targetEnvironment(macCatalyst)
        let maxSwipes = maxSwipes * 3 // smaller steps
        #endif
        for _ in 0..<maxSwipes where !(el.exists && el.isHittable) {
            #if targetEnvironment(macCatalyst)
            // A swipe flings the list by a page or more on the Mac, past the row that is looked for.
            // By position: XCUITest finds no hit point of its own for some scroll views.
            container.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).scroll(byDeltaX: 0, deltaY: -160)
            #else
            container.swipeUp(velocity: .slow)
            #endif
            usleep(300_000)
        }
    }

    /// Every app run saves a .tlog and the Connect sheet lists them all, so the sheet grows over a long suite and the
    /// Connect button drifts out of reach. Keep only the newest few (replay tests still find one).
    func trimSavedLogs(keep: Int = 3) {
        guard let home = ProcessInfo.processInfo.environment["BREAKTEST_HOME"] else { return }
        let dir = home + "/Documents/logs"
        let fm = FileManager.default
        let logs = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".tlog") }.sorted()
        for f in logs.dropLast(keep) { try? fm.removeItem(atPath: dir + "/" + f) }
    }
}
