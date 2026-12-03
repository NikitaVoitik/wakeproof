import XCTest
@testable import Rise

/// Review round 8, items 2 and 6: an expired check stays attached to its own morning (by the
/// identity written when it lapsed, on the system action and on foreground return), and the
/// "touch to arm again" inscription does what it says; Siri's Nap reply follows the main alarm's
/// actual arming.
@MainActor
final class FoilRound9MorningTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }()
    /// December 2026: the 7th is a Monday, the 8th a Tuesday.
    private func at(_ h: Int, _ m: Int, _ s: Int = 0, day: Int = 7) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m, second: s))!
    }

    private func firstTrain(check: Int = 8) -> AlarmConfig {
        var c = AlarmConfig()
        c.label = "First train"
        c.hour = 6; c.minute = 43
        c.weekdays = Set(Weekday.allCases)
        c.backupCount = 3
        c.backupIntervalMinutes = 3
        c.backupsUntilDone = false
        c.wakeCheckMinutes = check
        c.missions = [MissionStep(kind: .math), MissionStep(kind: .walk)]
        return c
    }

    /// A morning rung at 06:43 on `day`, finished at 06:51: its check rings 06:59, deadline 07:01.
    /// Returns the check's key.
    private func finishMorning(_ st: inout PersistedState, _ c: AlarmConfig, day: Int) -> MorningKey {
        st.sessions[c.id] = WakePlanner.freshSession(for: c, after: at(1, 0, day: day), calendar: cal)
        st.settle(now: at(6, 44, day: day))
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(6, 51, day: day), escaped: false))
        let check = st.sessions[c.id]!.key(c.id)
        XCTAssertEqual(st.sessions[c.id]?.phase, .check)
        st.scheduledBackups[c.id] = WakePlanner.checkAppointments(st.sessions[c.id]!, configID: c.id, now: at(6, 52, day: day))
        return check
    }

    /// Monday's check lapsed into Monday's attempt 1, which was then stopped; Tuesday's check lapsed
    /// into Tuesday's attempt 1, still open.
    private func mondayEndedTuesdayRestarted() -> (PersistedState, AlarmConfig, MorningKey, MorningKey) {
        let c = firstTrain()
        var st = PersistedState()
        st.configs = [c]
        let mondayCheck = finishMorning(&st, c, day: 7)
        st.settle(now: at(7, 2, day: 7))
        let mondayRestart = st.sessions[c.id]!.key(c.id)
        XCTAssertEqual(mondayRestart.attempt, 1)
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, morning: mondayRestart, now: at(7, 4, day: 7), escaped: true))
        _ = finishMorning(&st, c, day: 8)
        st.settle(now: at(7, 2, day: 8))
        let tuesdayRestart = st.sessions[c.id]!.key(c.id)
        XCTAssertEqual(tuesdayRestart.attempt, 1)
        XCTAssertEqual(tuesdayRestart.occurrence, at(7, 1, day: 8))
        return (st, c, mondayCheck, tuesdayRestart)
    }

    // MARK: #2 An expired check stays with its own morning

    func testMondaysExpiredCheckNeverSelectsTuesdaysRestartedAttempt() {
        let (st, _, mondayCheck, tuesdayRestart) = mondayEndedTuesdayRestarted()
        XCTAssertNotNil(st.morning(tuesdayRestart, at: at(7, 3, day: 8)), "Tuesday's attempt 1 is open")
        XCTAssertNil(st.successor(ofCheck: mondayCheck, at: at(7, 3, day: 8)),
                     "same attempt number, later occurrence, but another morning")
        XCTAssertEqual(AlarmScheduler.lapsedCheckRoute(check: mondayCheck, state: st, now: at(7, 3, day: 8)), .dismiss)
    }

    func testTheLapseRecordsTheOriginalMorningAndItsExactSuccessorAndSurvivesRelaunch() throws {
        let c = firstTrain()
        var st = PersistedState()
        st.configs = [c]
        let check = finishMorning(&st, c, day: 7)
        st.settle(now: at(7, 2))
        let restarted = st.sessions[c.id]!.key(c.id)
        let h = try XCTUnwrap(st.handovers.last)
        XCTAssertEqual(h.check, check)
        XCTAssertEqual(h.successor, restarted)
        XCTAssertEqual(h.morningAt, at(6, 43))
        let decoded = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(st))
        XCTAssertEqual(decoded.successor(ofCheck: check, at: at(7, 3)), restarted)
    }

    func testTheDeadlinesSystemActionOpensTheCheckOwnRestartedAttempt() throws {
        let c = firstTrain()
        var st = PersistedState()
        st.configs = [c]
        let check = finishMorning(&st, c, day: 7)
        // The deadline rings at 07:01 (the restarted attempt's first ring); its Mission button settles first.
        let key = try XCTUnwrap(st.resolveRing(alarm: WakePlanner.deadlineID(configID: c.id), configID: c.id, armedFor: check, at: at(7, 1, 10)))
        XCTAssertEqual(key.attempt, 1)
        XCTAssertEqual(key.occurrence, at(7, 1))
        let entry = try XCTUnwrap(st.entry(morning: key, at: at(7, 1, 20)))
        XCTAssertEqual(entry.startAt, 0, "mission one")
        XCTAssertFalse(entry.isCheck)
    }

    func testAnEndedMorningsSystemActionResolvesToNothingNotAnotherMorning() {
        var (st, c, _, tuesdayRestart) = mondayEndedTuesdayRestarted()
        // Tuesday's restarted attempt stopped too; an older morning of the alarm is still open.
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, morning: tuesdayRestart, now: at(7, 4, day: 8), escaped: true))
        var older = WakePlanner.freshSession(for: c, after: at(1, 0, day: 5), calendar: cal)!
        older.held = c
        older.origin = older.occurrence
        st.unfinished[c.id] = [older]
        XCTAssertNotNil(st.entry(configID: c.id, at: at(7, 5, day: 8)), "the alarm still has an open morning")
        XCTAssertNil(st.resolveRing(alarm: WakePlanner.deadlineID(configID: c.id), configID: c.id, at: at(7, 5, day: 8)))
    }

    func testForegroundReturnTakesAnExpiredChecksCoverDownWhenItsMorningEnded() {
        let (st, c, mondayCheck, tuesdayRestart) = mondayEndedTuesdayRestarted()
        let cover = PendingMission(configID: c.id, steps: [], isCheck: true, morning: mondayCheck)
        let entry = st.entry(at: at(7, 3, day: 8))
        XCTAssertEqual(entry?.morning, tuesdayRestart, "another morning is open")
        XCTAssertEqual(AlarmScheduler.foregroundAction(current: cover, entry: entry, state: st, now: at(7, 3, day: 8)), .dismiss)
        XCTAssertNil(AlarmScheduler.foregroundRoute(current: cover, entry: entry, state: st, now: at(7, 3, day: 8)))
    }

    func testForegroundReturnOpensTheChecksOwnSuccessorEvenWhenAnotherMorningIsSelected() throws {
        let c = firstTrain()
        var st = PersistedState()
        st.configs = [c]
        let check = finishMorning(&st, c, day: 8)
        var older = WakePlanner.freshSession(for: c, after: at(1, 0, day: 5), calendar: cal)!
        older.held = c
        older.origin = older.occurrence
        st.unfinished[c.id] = [older]
        st.selected = older.key(c.id)
        st.settle(now: at(7, 2, day: 8))
        let restarted = st.sessions[c.id]!.key(c.id)
        let cover = PendingMission(configID: c.id, steps: [], isCheck: true, morning: check)
        let routed = try XCTUnwrap(AlarmScheduler.foregroundRoute(current: cover, entry: st.entry(at: at(7, 2, day: 8)),
                                                                  state: st, now: at(7, 2, day: 8)))
        XCTAssertEqual(routed.morning, restarted)
        XCTAssertEqual(routed.startAt, 0)
        // Once there, a second foreground keeps it.
        XCTAssertEqual(AlarmScheduler.foregroundAction(current: routed, entry: st.entry(at: at(7, 2, day: 8)), state: st, now: at(7, 2, day: 8)), .keep)
    }

    // MARK: #6 The inscription does what it says

    func testArmingAgainAsksForTheOutstandingAppointmentsAtTheirOriginalTimes() {
        let c = firstTrain(check: 0)
        var st = PersistedState()
        st.configs = [c]
        st.sessions[c.id] = WakePlanner.freshSession(for: c, after: at(1, 0), calendar: cal)
        st.settle(now: at(6, 44))
        let key = st.sessions[c.id]!.key(c.id)
        let first = WakePlanner.backupID(configID: c.id, index: 0)
        st.scheduledBackups[c.id] = [first: at(6, 46)]
        st.sessions[c.id]?.armed[0] = at(6, 46)
        let ask = AlarmScheduler.outstandingAppointments(st, morning: key, now: at(6, 45, 30))
        XCTAssertEqual(ask, [WakePlanner.backupID(configID: c.id, index: 1): at(6, 49),
                             WakePlanner.backupID(configID: c.id, index: 2): at(6, 52)])
        XCTAssertTrue(AlarmScheduler.outstandingAppointments(st, morning: MorningKey(configID: c.id, occurrence: at(6, 43, day: 6), attempt: 0),
                                                             now: at(6, 45)).isEmpty, "only this morning's")
    }

    func testTouchingTheLineRefreshesTheEngravingAndKeepsTheLayerInHand() async throws {
        let suite = "foil.r9.armagain.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AlarmStore(defaults: defaults)
        let c = firstTrain(check: 0)
        let now = Date()
        var s = WakeSession(occurrence: now.addingTimeInterval(-120), backupsStart: now.addingTimeInterval(60), count: 3, interval: 180)
        s.origin = s.occurrence
        s.held = c
        s.armed[0] = s.backupDate(0)
        s.progress = MissionProgress(solved: 1, target: "18+7", entry: "2")
        // The first backup is held by the phone (armed and scheduled); the other two were refused.
        store.mutate {
            $0.configs = [c]
            $0.sessions[c.id] = s
            $0.scheduledBackups[c.id] = [WakePlanner.backupID(configID: c.id, index: 0): s.backupDate(0)]
        }
        let key = s.key(c.id)
        let before = try XCTUnwrap(FoilText.armedLimit(s, now: now))
        XCTAssertTrue(FoilText.asksToArm(before), before)
        var asked: [UUID: Date] = [:]
        let after = await AlarmScheduler.armAgain(key, store: store) { st in
            // The phone now accepts what was outstanding, at the times asked.
            asked = AlarmScheduler.outstandingAppointments(st.state, morning: key, now: Date())
            st.mutate { state in
                for (id, date) in asked { state.scheduledBackups[c.id, default: [:]][id] = date }
                for i in 1..<3 { state.sessions[c.id]?.armed[i] = s.backupDate(i) }
            }
        }
        XCTAssertEqual(Set(asked.values), [s.backupDate(1), s.backupDate(2)], "the original appointments")
        XCTAssertNil(after, "the engraving is read back: everything is held now")
        XCTAssertEqual(store.state.sessions[c.id]?.progress, MissionProgress(solved: 1, target: "18+7", entry: "2"))
    }

    func testSirisNapReplyFollowsTheMainAlarmsArming() {
        let nap = FoilDefaults.nap(minutes: 20, now: at(6, 23, 47), calendar: cal)
        var st = PersistedState()
        st.configs = [nap]
        st.mainArming[nap.id] = .refused
        let refused = AlarmScheduler.napDialog(nap, state: st)
        XCTAssertFalse(refused.contains("Nap set"), refused)
        XCTAssertTrue(refused.contains("isn't armed"), refused)
        XCTAssertFalse(refused.contains("Rise"))
        st.scheduledMain[nap.id] = nap.mainSignature
        XCTAssertEqual(AlarmScheduler.napDialog(nap, state: st), "Nap set for \(nap.timeText). Hold the sheet for three seconds to stop it.")
    }
}
