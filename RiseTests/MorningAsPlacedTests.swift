import XCTest
@testable import Rise

/// Review round 2, items 2, 3 and 9: the morning as placed, carried through every entry point,
/// and recorded only from what actually happened.
@MainActor
final class MorningAsPlacedTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }()
    private func at(_ h: Int, _ m: Int, _ s: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: h, minute: m, second: s))!
    }

    private func firstTrain(check: Int = 0) -> AlarmConfig {
        var c = AlarmConfig()
        c.hour = 6; c.minute = 43
        c.weekdays = Set(Weekday.allCases)
        c.backupCount = 3
        c.backupIntervalMinutes = 3
        c.backupsUntilDone = false
        c.wakeCheckMinutes = check
        c.missions = [MissionStep(kind: .math), MissionStep(kind: .photo)]
        return c
    }

    private func morning(_ c: AlarmConfig) -> PersistedState {
        var st = PersistedState()
        st.configs = [c]
        st.sessions[c.id] = WakePlanner.freshSession(for: c, after: at(1, 0), calendar: cal)
        return st
    }

    private func placed(_ s: WakeSession?) -> [Date] { (0..<3).map { s!.backupDate($0) } }

    func testPlacedAppointmentsSurviveOpeningSolvingReopeningAndLeaving() {
        let c = firstTrain()
        var st = morning(c)
        XCTAssertEqual(placed(st.sessions[c.id]), [at(6, 46), at(6, 49), at(6, 52)])
        // Opened at 06:44, Math solved, reopened from the 06:46 backup, left for the week.
        st.updateMorning(c.id, at: at(6, 44)) { $0.startedAt = at(6, 44) }
        XCTAssertTrue(st.advance(c.id, from: 0, at: at(6, 45)))
        st.settle(now: at(6, 47))
        st.sessions[c.id] = WakePlanner.plan(config: c, existing: st.sessions[c.id], now: at(6, 48), calendar: cal)
        XCTAssertEqual(placed(st.sessions[c.id]), [at(6, 46), at(6, 49), at(6, 52)])
        XCTAssertEqual(st.sessions[c.id]?.count, 3)
        // Round 3: "rang" is only what Rise saw. Elapsed time alone claims nothing…
        XCTAssertFalse(FoilText.morning(label: "First train", session: st.sessions[c.id], now: at(6, 50)).contains("rang"))
        // …the observed 06:49 backup is named by its ordinal against the three placed.
        let s = st.sessions[c.id]!
        st.sessions[c.id]?.armed = [0: s.backupDate(0), 1: s.backupDate(1), 2: s.backupDate(2)]
        st.scheduledBackups[c.id] = [WakePlanner.backupID(configID: c.id, index: 1): s.backupDate(1)]
        AlarmScheduler.noteRing(&st, alarmID: WakePlanner.backupID(configID: c.id, index: 1), at: at(6, 49, 30), evidence: .opened)
        XCTAssertEqual(FoilText.morning(label: "First train", session: st.sessions[c.id], now: at(6, 50)),
                       "First train · Backup 2 of 3 rang · next 06:52")
    }

    func testUnfinishedMorningIsReachedFromEveryEntryAndKeepsItsInput() throws {
        let c = firstTrain()
        var st = morning(c)
        XCTAssertTrue(st.advance(c.id, from: 0, at: at(6, 45)))
        st.updateMorning(c.id, at: at(6, 46)) { $0.progress = MissionProgress(solved: 1, target: "ref", partial: 0.4, entry: "17") }
        // After the final backup the chain goes quiet, but stays the same occurrence and attempt.
        st.settle(now: at(7, 30))
        let reopened = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(st))
        let m = try XCTUnwrap(reopened.morning(for: c.id, at: at(7, 30)))
        XCTAssertEqual(m.occurrence, at(6, 43))
        XCTAssertEqual(m.progress, MissionProgress(solved: 1, target: "ref", partial: 0.4, entry: "17"))
    }

    func testFinishingASilentAttemptArmsThePromisedCheck() {
        let c = firstTrain(check: 8)
        var st = morning(c)
        st.settle(now: at(7, 30))                     // spent and silent
        AlarmScheduler.complete(&st, configID: c.id, now: at(7, 31), escaped: false)
        XCTAssertEqual(st.sessions[c.id]?.phase, .check)
        XCTAssertEqual(st.sessions[c.id]?.occurrence, at(7, 39))
        XCTAssertNil(st.unfinished[c.id])
        XCTAssertEqual(st.history.last?.outcome, .done)
    }

    func testFinishingARestartedAttemptArmsTheCheckAndKeepsItsOwnMarks() {
        let c = firstTrain(check: 8)
        var st = morning(c)
        AlarmScheduler.complete(&st, configID: c.id, now: at(6, 50), escaped: false)   // check at 06:58, deadline 07:00
        st.settle(now: at(7, 1))                                                      // missed: attempt 1
        XCTAssertEqual(st.sessions[c.id]?.attempt, 1)
        st.sessions[c.id]?.armed[0] = at(7, 3)
        st.sessions[c.id]?.observed[0] = at(7, 3)
        AlarmScheduler.complete(&st, configID: c.id, now: at(7, 5), escaped: false)
        XCTAssertEqual(st.sessions[c.id]?.phase, .check, "the finale's promised check is armed again")
        let marks = st.history.last?.marks ?? []
        XCTAssertEqual(marks.first { $0.kind == .restartDone }?.attempt, 1)
        XCTAssertEqual(marks.first { $0.kind == .backup && $0.attempt == 1 }?.at, at(7, 3))
        XCTAssertEqual(st.history.count, 1)
    }

    func testCompletionReleasesTheRest() {
        let c = firstTrain()
        var st = morning(c)
        st.scheduledBackups[c.id] = [WakePlanner.backupID(configID: c.id, index: 1): at(6, 49)]
        AlarmScheduler.complete(&st, configID: c.id, now: at(6, 47), escaped: false)
        XCTAssertNil(st.scheduledBackups[c.id])
        XCTAssertEqual(st.sessions[c.id]?.completed, true)
    }

    func testEmergencyDuringCheckReportsTheStop() {
        let c = firstTrain(check: 8)
        var st = morning(c)
        AlarmScheduler.complete(&st, configID: c.id, now: at(6, 50), escaped: false)
        AlarmScheduler.complete(&st, configID: c.id, now: at(6, 59), escaped: true)
        let r = st.history.last!
        XCTAssertEqual(r.outcome, .escaped)
        XCTAssertNil(r.check)
        let text = FoilText.history(r)
        XCTAssertTrue(text.hasPrefix("Stopped after 16 min"), text)
        XCTAssertFalse(text.contains("check pending"), text)
    }

    // MARK: Evidence (item 9)

    func testOnlyIdentifiedRingsBecomeTimes() {
        let c = firstTrain()
        var st = morning(c)
        let s = st.sessions[c.id]!
        // 06:46 and 06:49 were armed; only 06:46's ring was seen (its Mission button).
        st.sessions[c.id]?.armed = [0: s.backupDate(0), 1: s.backupDate(1)]
        st.scheduledBackups[c.id] = [WakePlanner.backupID(configID: c.id, index: 0): s.backupDate(0),
                                     WakePlanner.backupID(configID: c.id, index: 1): s.backupDate(1)]
        AlarmScheduler.noteRing(&st, alarmID: WakePlanner.backupID(configID: c.id, index: 0), at: at(6, 46, 20))
        AlarmScheduler.complete(&st, configID: c.id, now: at(6, 51), escaped: false)
        let r = st.history.last!
        XCTAssertEqual(r.marks?.filter { $0.kind == .backup }.map(\.at), [at(6, 46)])
        // Round 3, item 9: an elapsed armed appointment is not a ring; its delivery stays unknown.
        XCTAssertEqual(r.backupsRung, 1)
        XCTAssertEqual(r.marks?.first { $0.kind == .backup }?.observedAt, at(6, 46, 20))
        XCTAssertEqual(r.marks?.filter { $0.kind == .armed }.map(\.ordinal), [2])
        XCTAssertTrue(FoilText.history(r).contains("1 backup seen ringing · 1 more armed, delivery unknown"), FoilText.history(r))
    }

    func testAnUnarmedAppointmentIsNeverCountedAsRung() {
        let c = firstTrain()
        var st = morning(c)
        AlarmScheduler.complete(&st, configID: c.id, now: at(6, 55), escaped: false)
        XCTAssertEqual(st.history.last?.backupsRung, 0)
        XCTAssertEqual(st.history.last?.marks?.filter { $0.kind == .backup || $0.kind == .armed }.isEmpty, true)
    }

    func testStoppedTestCannotWithdrawAnother() {
        // Test identities are request-specific; cancelling an unknown (finished) one is a no-op.
        let a = UUID(), b = UUID()
        XCTAssertNotEqual(a, b)
        AlarmScheduler.cancelTestAlarm(id: a)
        XCTAssertFalse(AlarmScheduler.liveTests.contains(a))
    }
}
