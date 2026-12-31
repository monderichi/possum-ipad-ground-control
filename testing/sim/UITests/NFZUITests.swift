// No-fly zones inside the app (Fly map, map-point card, Plan map, Conditions page), on the iPad simulator:
//   testing/sim/sim.sh uitest BreakTestUITestsNFZ
// Zones come from testing/sim/nfz_server.py (127.0.0.1:5798), placed around the fake drone's home. The FAA test is live.
import XCTest

final class BreakTestUITestsNFZ: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        #if targetEnvironment(macCatalyst)
        throw XCTSkip("iPad only: drags the Connect sheet with a finger, and catalyst.sh starts no nfz_server.py")
        #endif
    }
    override func tearDown() {
        shot("end")
        app?.terminate()
    }

    private func launch(_ extra: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-lookups.consent.v1", "YES", "-link.kind", "TCP", "-link.host", "127.0.0.1", "-link.port", "5799",
                               "-speech.enabled", "<false/>", "-camera.on", "NO", "-pilot.novice", "NO"] + extra
        if let home = ProcessInfo.processInfo.environment["BREAKTEST_HOME"] {
            app.launchEnvironment["CFFIXED_USER_HOME"] = home
        }
        turnToLandscape()
        app.launch()
    }

    private func launchCustom(_ file: String) throws {
        let url = "http://127.0.0.1:5798/\(file)"
        if file != "broken.geojson" {
            let up = (try? Data(contentsOf: XCTUnwrap(URL(string: url)))) != nil
            try XCTSkipUnless(up, "nfz_server.py is not running")
        }
        launch(["-nfz.provider", "Custom GeoJSON / URL", "-nfz.customURL", url, "-map.showNFZ", "YES",
                "-MPResetAirspace", "YES"])
        connect()
    }

    private func shot(_ name: String) {
        guard let app, app.state == .runningForeground else { return }
        let a = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        a.name = "NFZ-\(name)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func text(_ s: String) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", s)).firstMatch
    }

    private func connect() {
        let form = app.collectionViews.firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 15), "Connect sheet not shown")
        let button = form.buttons["connect.button"].firstMatch
        for _ in 0..<12 where !(button.exists && button.isHittable) {
            let from = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            from.press(forDuration: 0.05, thenDragTo: form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
        }
        button.tap()
        XCTAssertTrue(text("ArduCopter").waitForExistence(timeout: 20), "no vehicle")
        sleep(4) // the map centres on the vehicle
    }

    private func searchHere() {
        let search = app.buttons["map.nfzSearch"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), "NFZ search button missing")
        search.tap()
        sleep(4)
    }

    /// Long press on the vehicle, which is at the map centre while Follow is on.
    private func pressMapCentre() {
        app.maps.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.2)
        XCTAssertTrue(text("Map point").waitForExistence(timeout: 5), "map-point card not shown")
    }

    /// Every long press must open the card: MapKit's own gestures used to cancel ours now and then.
    func test_flyMap_longPress_isReliable() throws {
        try launchCustom("inside.geojson")
        let map = app.maps.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        var missed: [Int] = []
        for i in 1...12 {
            map.press(forDuration: 1.2)
            if text("Map point").waitForExistence(timeout: 5) {
                app.buttons["Cancel"].firstMatch.tap()
                XCTAssertTrue(text("Map point").waitForNonExistence(timeout: 5), "card still open after press \(i)")
            } else {
                missed.append(i)
            }
        }
        XCTAssertEqual(missed, [], "long presses that did not open the map-point card")
    }

    func test_flyMap_insideProhibitedZone_warns() throws {
        try launchCustom("inside.geojson")
        searchHere()
        shot("fly-inside")
        pressMapCentre()
        XCTAssertTrue(text("NFZ warning: TEST PROHIBITED (Prohibited)").exists, "no warning inside a prohibited zone")
        shot("fly-inside-card")
    }

    func test_flyMap_outsideZones_isNotCalledClear() throws {
        try launchCustom("outside.geojson")
        searchHere()
        pressMapCentre()
        XCTAssertFalse(text("NFZ warning").exists, "warning outside every zone")
        XCTAssertTrue(text("Airspace data incomplete").exists, "a custom source must not read as clear")
        XCTAssertEqual(app.buttons["map.nfz"].firstMatch.label, "NFZ: ?")
        shot("fly-outside-card")
    }

    func test_flyMap_failedSearch_isNotCalledClear() throws {
        try launchCustom("broken.geojson")
        searchHere()
        pressMapCentre()
        XCTAssertTrue(text("Airspace search failed").exists || text("Airspace not checked").exists
                      || text("Airspace data").exists, "a failed search must be visible")
        XCTAssertEqual(app.buttons["map.nfz"].firstMatch.label, "NFZ: ?")
        shot("fly-failed-card")
    }

    func test_planMap_showsSameZones() throws {
        try launchCustom("inside.geojson")
        searchHere()
        app.buttons["screen.plan"].firstMatch.tap()
        XCTAssertTrue(app.buttons["plan.nfz"].waitForExistence(timeout: 5), "Plan NFZ button missing")
        sleep(3)
        shot("plan-inside")
    }

    func test_flyBanner_insideZone() throws {
        try launchCustom("inside.geojson")
        searchHere()
        let banner = app.staticTexts["fly.nfzWarning"].firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "no fly banner inside a prohibited zone")
        XCTAssertTrue(banner.label.contains("INSIDE NO-FLY ZONE: TEST PROHIBITED"), banner.label)
        shot("fly-banner")
    }

    func test_flyBanner_outsideZones_isAbsent() throws {
        try launchCustom("outside.geojson")
        searchHere()
        sleep(3) // a banner from cached zones must be gone after the new search
        XCTAssertFalse(app.staticTexts["fly.nfzWarning"].exists, "fly banner outside every zone")
    }

    func test_flyHere_intoRedZone_asksFirst() throws {
        try launchCustom("inside.geojson")
        searchHere()
        pressMapCentre()
        app.buttons["Fly here"].firstMatch.tap()
        XCTAssertTrue(app.alerts.buttons["Fly here anyway"].waitForExistence(timeout: 5), "no confirmation")
        shot("fly-here-confirm")
        app.alerts.buttons["Cancel"].tap()
    }

    /// Home (the fake drone) is inside the zone, so any waypoint gives a leg that starts in it.
    func test_planBanner_missionInZone_andWriteAsks() throws {
        try launchCustom("inside.geojson")
        searchHere()
        app.buttons["screen.plan"].firstMatch.tap()
        XCTAssertTrue(app.buttons["plan.nfz"].waitForExistence(timeout: 5), "Plan NFZ button missing")
        sleep(3)
        app.maps.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.6)).tap()
        let banner = app.staticTexts["plan.nfzWarning"].firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "no Plan banner")
        XCTAssertTrue(banner.label.contains("TEST PROHIBITED"), banner.label)
        shot("plan-banner")
        app.buttons["Write"].firstMatch.tap()
        XCTAssertTrue(app.alerts.buttons["Write anyway"].waitForExistence(timeout: 5), "Write did not ask")
        shot("plan-write-confirm")
        app.alerts.buttons["Cancel"].tap()
        // "Fly to this waypoint now" names the zone too.
        app.staticTexts.matching(NSPredicate(format: "label == 'Waypoint'")).firstMatch.tap()
        let fly = app.buttons["Fly to this waypoint now"].firstMatch
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5), "item editor did not open")
        // Dragged in the middle of the screen: the first list is the one of the Plan card, behind the editor.
        for _ in 0..<6 where !(fly.exists && fly.isHittable) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
            sleep(1)
        }
        fly.tap()
        let named = app.alerts.staticTexts.containing(NSPredicate(format: "label CONTAINS 'TEST PROHIBITED'")).firstMatch
        XCTAssertTrue(named.waitForExistence(timeout: 5), "the waypoint question does not name the zone")
        shot("plan-fly-to-waypoint")
        app.alerts.buttons["Cancel"].tap()
    }

    func test_conditionsPage_insideProhibitedZone_isNoGo() throws {
        try launchCustom("inside.geojson")
        searchHere()
        openConditions()
        let verdict = app.staticTexts["setup.conditions.verdict"].firstMatch
        XCTAssertTrue(verdict.waitForExistence(timeout: 5), "verdict missing")
        XCTAssertEqual(verdict.label, "NO-GO", "vehicle is inside a prohibited zone")
        shot("conditions-inside")
    }

    /// Live FAA data: P-56 in Washington DC must be listed as prohibited and give NO-GO.
    func test_liveFAA_washingtonP56() throws {
        launch(["-nfz.provider", "FAA Open Data (US · Free)"])
        connect()
        openConditions()
        let field = app.textFields["setup.conditions.searchField"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "search field missing")
        field.tap()
        field.typeText("38.8977, -77.0365\n")
        sleep(20)
        let status = app.staticTexts["setup.conditions.airspaceStatus"].firstMatch
        try XCTSkipIf(status.exists && status.label.contains("failed"), "FAA service not reachable: \(status.label)")
        shot("conditions-live-dc")
        XCTAssertEqual(app.staticTexts["setup.conditions.verdict"].firstMatch.label, "NO-GO")
    }

    private var customInside: [String] {
        ["-nfz.provider", "Custom GeoJSON / URL", "-nfz.customURL", "http://127.0.0.1:5798/inside.geojson",
         "-map.showNFZ", "YES"]
    }

    private func openOfflineSheetAndSaveZones() {
        openOfflineMaps(app)
        let save = app.buttons["offline.saveNFZ"].firstMatch
        scrollTo(save, in: app.collectionViews.firstMatch)
        XCTAssertTrue(save.exists, "save-zones button missing")
        save.tap()
        sleep(4)
    }

    private func closeSheet() {
        app.buttons["Done"].firstMatch.tap()
        sleep(2)
    }

    /// Zones saved with an offline area still warn after a relaunch, without any search.
    func test_offlineArea_zonesSurviveRelaunch() throws {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:5798/inside.geojson"))
        try XCTSkipUnless((try? Data(contentsOf: url)) != nil, "nfz_server.py is not running")
        launch(customInside + ["-MPResetAirspace", "YES"])
        connect()
        openOfflineSheetAndSaveZones()
        XCTAssertTrue(text("Saved 3 no-fly zone(s)").waitForExistence(timeout: 10), "zones not saved")
        shot("offline-saved")
        closeSheet()
        app.terminate()

        launch(customInside)
        connect()
        let banner = app.staticTexts["fly.nfzWarning"].firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 10), "saved zone does not warn after relaunch")
        XCTAssertTrue(banner.label.contains("TEST PROHIBITED"), banner.label)
        pressMapCentre()
        XCTAssertTrue(text("NFZ warning: TEST PROHIBITED (Prohibited)").exists, "no warning from the saved area")
        XCTAssertTrue(text("Airspace data incomplete").exists, "a custom source must not read as clear")
        shot("offline-relaunch")
    }

    /// Right after launch the zones of the last session are still being read: "Fly here" asks, and says why.
    func test_zonesStillLoading_flyHereAsks() throws {
        try launchCustom("inside.geojson")
        searchHere()
        XCTAssertTrue(app.staticTexts["fly.nfzWarning"].firstMatch.waitForExistence(timeout: 10), "zones not loaded")
        sleep(3) // the file is written in the background
        app.terminate()

        launch(customInside + ["-MPSlowAirspace", "YES"])
        connect()
        XCTAssertTrue(app.staticTexts["fly.nfzNotChecked"].firstMatch.exists, "no note while the zones are loading")
        XCTAssertFalse(app.staticTexts["fly.nfzWarning"].firstMatch.exists, "loaded too early for this test")
        pressMapCentre()
        app.buttons["Fly here"].firstMatch.tap()
        XCTAssertTrue(app.alerts["No-fly zones not checked yet"].waitForExistence(timeout: 5), "Fly here did not ask")
        shot("still-loading")
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["fly.nfzWarning"].firstMatch.waitForExistence(timeout: 60), "zones never loaded")
    }

    /// Zones never switched on: Fly says that nothing is checked, and stops saying it once zones are loaded.
    func test_flyMap_neverSwitchedOn_saysNotChecked() throws {
        let url = "http://127.0.0.1:5798/outside.geojson"
        try XCTSkipUnless((try? Data(contentsOf: XCTUnwrap(URL(string: url)))) != nil, "nfz_server.py is not running")
        launch(["-nfz.provider", "Custom GeoJSON / URL", "-nfz.customURL", url, "-map.showNFZ", "NO",
                "-MPResetAirspace", "YES"])
        connect()
        let note = app.staticTexts["fly.nfzNotLoaded"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10), "no note although nothing is checked")
        shot("fly-never-on")
        app.buttons["map.nfz"].firstMatch.tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 10), "note still there with the layer on")
        shot("fly-on")
        app.buttons["map.nfz"].firstMatch.tap() // the setting outlives the test
    }

    func test_offlineArea_failingSource_showsError() throws {
        launch(["-nfz.provider", "Custom GeoJSON / URL", "-nfz.customURL", "http://127.0.0.1:5798/broken.geojson",
                "-map.showNFZ", "YES", "-MPResetAirspace", "YES"])
        connect()
        openOfflineSheetAndSaveZones()
        XCTAssertTrue(text("No-fly zones not saved").waitForExistence(timeout: 20), "failure not shown")
        shot("offline-failed")
        closeSheet()
        XCTAssertEqual(app.buttons["map.nfz"].firstMatch.label, "NFZ: ?")
        pressMapCentre()
        XCTAssertTrue(text("Airspace not checked").exists, "a failed save must not read as clear")
    }

    /// BUG-040: live telemetry rebuilt an open menu about once a second and a tap at that moment was lost.
    func test_menus_everyTapCountsWhileTelemetryIsLive() {
        launch([])
        connect()
        var lost = 0
        for n in 0..<10 {
            let name = n % 2 == 0 ? "Apple Map" : "Apple Satellite (no labels)"
            mapMenu(app).tap()
            let item = app.buttons[name].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "menu did not open")
            usleep(useconds_t(500_000 + n * 170_000))  // tap at different moments of the telemetry second
            item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            // The badge at the top left names the layer in use.
            if !app.staticTexts[name].firstMatch.waitForExistence(timeout: 3) {
                lost += 1
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()  // closes the menu
                sleep(1)
            }
        }
        XCTAssertEqual(lost, 0, "menu taps lost out of 10")
    }

    /// The fake drone's heading keeps changing, which recentres the map; that used to cancel the zoom.
    func test_flyMap_zoomButtonsWorkWhileFollowing() throws {
        launch(["-map.showNFZ", "NO", "-map.showHazards", "NO"])
        connect()
        XCTAssertTrue(app.buttons["map.follow"].firstMatch.label.contains("ON"), "Follow is not on")
        XCTAssertTrue(text("Z18").waitForExistence(timeout: 5), "unexpected first zoom")
        for _ in 0..<2 { app.buttons["map.zoomOut"].firstMatch.tap(); sleep(2) }
        XCTAssertTrue(text("Z16").waitForExistence(timeout: 5), "zoom out did nothing")
        app.buttons["map.zoomIn"].firstMatch.tap()
        XCTAssertTrue(text("Z17").waitForExistence(timeout: 5), "zoom in did nothing")
    }

    // MARK: Ground hazards (nfz_server.py /hazards: a power line 10 m north of home)

    private func launchHazards(_ path: String, _ extra: [String] = []) {
        launch(["-hazards.server", "http://127.0.0.1:5798/\(path)", "-map.showNFZ", "NO"] + extra)
        connect()
    }

    func test_hazards_flyMap_switchTapAndCredit() throws {
        launchHazards("hazards", ["-MPResetAirspace", "YES", "-map.showHazards", "NO"])
        let toggle = app.buttons["map.hazards"].firstMatch
        XCTAssertEqual(toggle.label, "Hazards")
        toggle.tap()
        XCTAssertTrue(text("OpenStreetMap contributors").waitForExistence(timeout: 10), "credit missing")
        XCTAssertEqual(toggle.label, "Hazards: ON")
        shot("hazards-fly")
        // The line runs east-west a little above the middle (the map centres the drone beside the HUD, above the pills).
        let details = text("Power line 150 kV")
        var onLine = CGVector(dx: 0.52, dy: 0.45)
        for dy in [0.44, 0.42, 0.40, 0.38] where !details.exists {
            onLine.dy = dy
            app.maps.firstMatch.coordinate(withNormalizedOffset: onLine).tap()
            _ = details.waitForExistence(timeout: 4)
        }
        XCTAssertTrue(details.exists, "tap shows no details")
        shot("hazards-tap")
        app.buttons["Close hazard details"].firstMatch.tap()
        XCTAssertTrue(details.waitForNonExistence(timeout: 5), "details still open")
        app.maps.firstMatch.coordinate(withNormalizedOffset: onLine).press(forDuration: 1.2)
        XCTAssertTrue(text("Map point").waitForExistence(timeout: 5), "map-point card not shown")
        XCTAssertTrue(text("Ground hazard here: Power line 150 kV").exists, "no hazard on the map-point card")
        app.buttons["Cancel"].firstMatch.tap()
        toggle.tap()
        XCTAssertTrue(text("OpenStreetMap contributors").waitForNonExistence(timeout: 5), "still shown when off")
    }

    func test_hazards_failedSearch_isNotCalledChecked() throws {
        launchHazards("broken", ["-MPResetAirspace", "YES", "-map.showHazards", "NO"])
        app.buttons["map.hazards"].firstMatch.tap()
        XCTAssertTrue(text("Ground hazards not loaded").waitForExistence(timeout: 10), "failure not shown")
        XCTAssertEqual(app.buttons["map.hazards"].firstMatch.label, "Hazards: ?")
        shot("hazards-failed")
    }

    /// No server is built in: the switch has to say so and must not look checked.
    func test_hazards_noServer_saysSo() throws {
        launch(["-hazards.server", "", "-map.showNFZ", "NO", "-MPResetAirspace", "YES", "-map.showHazards", "NO"])
        connect()
        app.buttons["map.hazards"].firstMatch.tap()
        XCTAssertTrue(text("no map data server is set").waitForExistence(timeout: 6), "missing server not explained")
        XCTAssertEqual(app.buttons["map.hazards"].firstMatch.label, "Hazards: ?")
        shot("hazards-no-server")
    }

    /// Saved with an offline area, still there after a relaunch without a server; Plan warns about the crossing.
    func test_hazards_offlineArea_survivesRelaunch_andPlanWarns() throws {
        launchHazards("hazards", ["-MPResetAirspace", "YES", "-map.showHazards", "NO"])
        openOfflineMaps(app)
        let save = app.buttons["offline.saveHazards"].firstMatch
        scrollTo(save, in: app.collectionViews.firstMatch)
        save.tap()
        // The line appears right below the button: at the edge of the sheet the list creates it only after a scroll.
        let saved = text("Saved 2 ground hazard(s)")
        if !saved.waitForExistence(timeout: 10) { app.collectionViews.firstMatch.swipeUp(velocity: .slow) }
        XCTAssertTrue(saved.waitForExistence(timeout: 5), "hazards not saved")
        shot("hazards-saved")
        closeSheet()
        app.terminate()

        launchHazards("broken", ["-map.showHazards", "YES"])
        XCTAssertEqual(app.buttons["map.hazards"].firstMatch.label, "Hazards: ON", "saved hazards lost")
        app.buttons["screen.plan"].firstMatch.tap()
        XCTAssertTrue(app.buttons["plan.hazards"].waitForExistence(timeout: 5), "Plan button missing")
        sleep(3)
        // The home leg starts 10 m from the line, so any waypoint passes it.
        app.maps.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.6)).tap()
        let banner = app.staticTexts["plan.hazardWarning"].firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "no Plan caution")
        XCTAssertTrue(banner.label.contains("Power line 150 kV"), banner.label)
        shot("hazards-plan")
    }

    private func openConditions() {
        app.buttons["screen.setup"].firstMatch.tap(); sleep(1)
        let row = app.buttons["Conditions & NFZ"].firstMatch.exists
            ? app.buttons["Conditions & NFZ"].firstMatch : app.staticTexts["Conditions & NFZ"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Conditions row missing")
        row.tap(); sleep(2)
    }
}
