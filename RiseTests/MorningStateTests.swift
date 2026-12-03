import XCTest
@testable import Rise

/// Review item 4: the morning the person actually set, held across relaunch, check misses and double taps.
final class MorningStateTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000) // the 06:43 occurrence

    private func config(backups: Int = 3, interval: Int = 3, check: Int = 0) -> AlarmConfig {
        var c = AlarmConfig()
        c.backupCount = backups
        c.backupIntervalMinutes = interval
        c.backupsUntilDone = false
        c.wakeCheckMinutes = check
        c.missions = [MissionStep(kind: .math), MissionStep(kind: .photo), MissionStep(kind: .walk)]
        return c
    }

    private func ringing(_ c: AlarmConfig) -> WakeSession {
        WakeSession(occurrence: t0, backupsStart: t0.addingTimeInterval(180), count: 3, interval: 180)
    }

    func testProgressPersistsPerOccurrenceWithTargetAndPartial() throws {
        let c = config()
        var state = PersistedState()
        state.configs = [c]
        state.sessions[c.id] = ringing(c)
        let now = t0.addingTimeInterval(30)
        XCTAssertTrue(state.advance(c.id, from: 0, at: now))
        state.updateMorning(c.id, at: now) { $0.progress?.target = "38+44"; $0.progress?.partial = 1 }
        let relaunched = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(relaunched.morning(for: c.id, at: now)?.progress, MissionProgress(solved: 1, target: "38+44", partial: 1))
        // The next occurrence starts clean.
        XCTAssertNil(WakePlanner.freshSession(for: c, after: t0.addingTimeInterval(3600))?.progress)
    }

    func testDoubleReleaseAdvancesOnce() {
        let c = config()
        var state = PersistedState()
        state.configs = [c]
        state.sessions[c.id] = ringing(c)
        let now = t0.addingTimeInterval(10)
        XCTAssertTrue(state.advance(c.id, from: 0, at: now))
        XCTAssertFalse(state.advance(c.id, from: 0, at: now), "a second tap on the same layer's equals is ignored")
        XCTAssertEqual(state.morning(for: c.id, at: now)?.progress?.solved, 1)
        XCTAssertTrue(state.advance(c.id, from: 1, at: now))
        XCTAssertEqual(state.morning(for: c.id, at: now)?.progress?.solved, 2)
    }

    func testUnfinishedChainStaysOpenSilentlyAfterLastBackup() throws {
        let c = config()
        var state = PersistedState()
        state.configs = [c]
        var s = ringing(c)
        s.progress = MissionProgress(solved: 1) // Photo is current
        state.sessions[c.id] = s
        // 06:52 was the last backup; a minute after it the session stops being active.
        let later = t0.addingTimeInterval(9 * 60 + 61 + 600)
        XCTAssertFalse(s.isActive(at: later))
        state.settle(now: later)
        XCTAssertEqual(state.unfinished[c.id]?.first?.progress?.solved, 1)
        XCTAssertTrue(state.sessions[c.id]?.completed == true, "the ringing slot is free for the next morning")
        XCTAssertTrue(state.history.isEmpty, "not logged as unfinished while it can still be finished")
        let relaunched = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(relaunched.morning(for: c.id, at: later)?.progress?.solved, 1)
        // No more ringing.
        let silent = relaunched.unfinished[c.id]!.first!
        XCTAssertTrue(WakePlanner.desiredBackups(configID: c.id, session: silent, now: later).isEmpty)
        // No clock expiry: still there the next evening, with its chain and target.
        state.settle(now: t0.addingTimeInterval(20 * 3600))
        XCTAssertEqual(state.unfinished[c.id]?.first?.progress?.solved, 1)
        // Review round 3, item 2: the alarm's next ring does not evict it. Both mornings are open,
        // the ringing one first; yesterday's keeps its own occurrence, attempt and progress.
        state.sessions[c.id] = WakeSession(occurrence: t0.addingTimeInterval(86400), backupsStart: t0.addingTimeInterval(86400 + 180), count: 3, interval: 180)
        state.settle(now: t0.addingTimeInterval(86400 + 10))
        XCTAssertEqual(state.unfinished[c.id]?.first?.progress?.solved, 1)
        let open = state.mornings(for: c.id, at: t0.addingTimeInterval(86400 + 10))
        XCTAssertEqual(open.map(\.occurrence), [t0.addingTimeInterval(86400), t0])
        XCTAssertTrue(state.history.isEmpty, "still finishable: nothing logged as unfinished")
    }

    func testMissedCheckRecordsOnceAndRestartsMissionOne() {
        let c = config(check: 8)
        var state = PersistedState()
        state.configs = [c]
        state.record(WakeRecord(configID: c.id, label: "", missions: c.missions, ringAt: t0, doneAt: t0.addingTimeInterval(480),
                                backupsRung: 1, outcome: .done, checkMinutes: 8))
        let done = t0.addingTimeInterval(480)
        let check = WakePlanner.checkSession(for: c, completedAt: done)!
        state.sessions[c.id] = check
        let deadline = check.confirmBy
        state.settle(now: deadline.addingTimeInterval(5))
        state.settle(now: deadline.addingTimeInterval(50)) // a second pass doesn't record again
        let marks = state.history.last!.marks!
        XCTAssertEqual(marks.filter { $0.kind == .checkMissed }.count, 1)
        XCTAssertEqual(marks.first { $0.kind == .checkMissed }?.at, deadline)
        XCTAssertEqual(state.history.count, 1, "the earlier attempt is kept as the same morning")
        let restarted = state.sessions[c.id]!
        XCTAssertEqual(restarted.phase, .mission)
        XCTAssertEqual(restarted.attempt, 1)
        XCTAssertNil(restarted.progress, "mission one again")
        XCTAssertFalse(restarted.acceptsConfirmation(at: deadline.addingTimeInterval(5)), "confirmation is closed")
        XCTAssertEqual(restarted.occurrence, deadline)
        XCTAssertEqual(restarted.backupsStart, deadline.addingTimeInterval(180), "a genuinely fresh plan")
        XCTAssertEqual(restarted.count, 3)
        XCTAssertTrue(restarted.isActive(at: deadline.addingTimeInterval(5)))
    }

    func testOlderStateWithoutNewFieldsLoads() throws {
        let json = #"{"configs":[],"sessions":[],"history":[]}"#
        let state = try JSONDecoder().decode(PersistedState.self, from: Data(json.utf8))
        XCTAssertTrue(state.unfinished.isEmpty)
        let session = #"{"occurrence":0,"backupsStart":60,"interval":60}"#
        let s = try JSONDecoder().decode(WakeSession.self, from: Data(session.utf8))
        XCTAssertEqual(s.attempt, 0)
        XCTAssertNil(s.progress)
    }
}
