import XCTest
@testable import MAVLinkKit

final class LinkFailoverTests: XCTestCase {
    /// Runs seconds `from..<to` in quarter steps; a heartbeat arrives once a second on every link in `links`.
    private func run(_ f: inout LinkFailover, _ from: Int, _ to: Int, links: [LinkFailover.Link], busy: Bool = false)
        -> [(TimeInterval, LinkFailover.Reason)] {
        var out: [(TimeInterval, LinkFailover.Reason)] = []
        for q in (from * 4)..<(to * 4) {
            let t = Double(q) / 4
            if q % 4 == 0 { for l in links { f.noteHeartbeat(l, now: t) } }
            if let r = f.evaluate(now: t, busy: busy) { out.append((t, r)) }
        }
        return out
    }

    func testStaysOnMainWhileItWorks() {
        var f = LinkFailover(now: 0)
        XCTAssertEqual(run(&f, 0, 120, links: [.main, .backup]).count, 0)
        XCTAssertEqual(run(&f, 120, 240, links: [.main]).count, 0) // backup gone: nothing to do
        XCTAssertEqual(f.active, .main)
    }

    func testSilentMainSwitchesWithinFiveSecondsAndComesBackWhenSteady() {
        var f = LinkFailover(now: 0)
        _ = run(&f, 0, 20, links: [.main, .backup])
        let lost = run(&f, 20, 60, links: [.backup])
        XCTAssertEqual(lost.map { $0.1 }, [.mainSilent])
        XCTAssertLessThan(lost.first?.0 ?? 99, 24.1) // last heartbeat at 19 s
        let back = run(&f, 60, 90, links: [.main, .backup])
        XCTAssertEqual(back.map { $0.1 }, [.mainBack])
        XCTAssertEqual(back.first?.0 ?? 0, 70, accuracy: 0.3)
    }

    func testShortVisitsOfTheMainLinkDoNotSwitchBack() {
        var f = LinkFailover(now: 0)
        _ = run(&f, 0, 5, links: [.main, .backup])
        _ = run(&f, 5, 15, links: [.backup])
        XCTAssertEqual(f.active, .backup)
        for i in 0..<5 { // 8 s there, 7 s gone
            XCTAssertEqual(run(&f, 15 + i * 15, 23 + i * 15, links: [.main, .backup]).count, 0)
            XCTAssertEqual(run(&f, 23 + i * 15, 30 + i * 15, links: [.backup]).count, 0)
        }
        XCTAssertEqual(f.active, .backup)
    }

    func testNoSwitchToASilentBackup() {
        var f = LinkFailover(now: 0)
        _ = run(&f, 0, 5, links: [.main])
        XCTAssertEqual(run(&f, 5, 60, links: []).count, 0)
        XCTAssertNil(f.commandUnanswered(now: 60))
        XCTAssertEqual(f.active, .main)
        XCTAssertEqual(run(&f, 60, 63, links: [.backup]).map { $0.1 }, [.mainSilent]) // it appears later
    }

    func testBackupLostWhileMainWorksGoesBackAtOnce() {
        var f = LinkFailover(now: 0)
        _ = run(&f, 0, 5, links: [.main, .backup])
        _ = run(&f, 5, 15, links: [.backup])
        let r = run(&f, 15, 25, links: [.main])
        XCTAssertEqual(r.map { $0.1 }, [.backupSilent])
        XCTAssertLessThan(r.first?.0 ?? 99, 19) // not after the 10 steady seconds
    }

    func testUnansweredCommandsHoldTheBackupLongerEveryTime() {
        var f = LinkFailover(now: 0)
        _ = run(&f, 0, 20, links: [.main, .backup])
        XCTAssertEqual(f.commandUnanswered(now: 20), .commandsUnanswered)
        XCTAssertNil(f.commandUnanswered(now: 20.1))
        XCTAssertEqual(run(&f, 20, 60, links: [.main, .backup]).first?.0 ?? 0, 50, accuracy: 0.3)
        XCTAssertEqual(f.commandUnanswered(now: 60), .commandsUnanswered)
        XCTAssertEqual(run(&f, 60, 140, links: [.main, .backup]).first?.0 ?? 0, 120, accuracy: 0.3)
    }

    func testBusyDelaysOnlyTheWayBack() {
        var f = LinkFailover(now: 0)
        _ = run(&f, 0, 5, links: [.main, .backup])
        XCTAssertEqual(run(&f, 5, 15, links: [.backup], busy: true).map { $0.1 }, [.mainSilent])
        XCTAssertEqual(run(&f, 15, 60, links: [.main, .backup], busy: true).count, 0)
        XCTAssertEqual(run(&f, 60, 62, links: [.main, .backup]).map { $0.1 }, [.mainBack])
    }

    func testAfterTheBackgroundTheLinkInUseStays() {
        var f = LinkFailover(now: 0)
        _ = run(&f, 0, 5, links: [.main, .backup])
        f.resume(now: 300)
        f.noteHeartbeat(.backup, now: 300) // processed before the one of 4G
        XCTAssertNil(f.evaluate(now: 300, busy: false))
        XCTAssertEqual(run(&f, 301, 330, links: [.main, .backup]).count, 0)
        _ = run(&f, 330, 340, links: [.backup])
        XCTAssertEqual(f.active, .backup)
        f.resume(now: 600)
        f.noteHeartbeat(.main, now: 600)
        XCTAssertNil(f.evaluate(now: 600, busy: false))
        XCTAssertEqual(f.active, .backup)
    }

    func testMainNeverHeardUsesTheBackupAfterTheGrace() {
        var f = LinkFailover(now: 100)
        XCTAssertEqual(run(&f, 100, 130, links: [.backup]).first?.0 ?? 0, 110.25, accuracy: 0.3)
    }
}
