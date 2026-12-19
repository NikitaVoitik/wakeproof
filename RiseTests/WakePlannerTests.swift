import XCTest
@testable import Rise

final class WakePlannerTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int, _ s: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
    }

    private func config(weekdays: Set<Weekday> = Set(Weekday.allCases), backups: Int = 10, interval: Int = 1) -> AlarmConfig {
        var c = AlarmConfig()
        c.hour = 7
        c.minute = 0
        c.weekdays = weekdays
        c.backupCount = backups
        c.backupsUntilDone = false
        c.backupIntervalMinutes = interval
        return c
    }

    // 2026-12-02 is a Wednesday.

    func testNextOccurrenceSameDayAndNextDay() {
        let c = config()
        XCTAssertEqual(WakePlanner.nextOccurrence(of: c, after: date(2026, 12, 2, 6, 0), calendar: calendar), date(2026, 12, 2, 7, 0))
        XCTAssertEqual(WakePlanner.nextOccurrence(of: c, after: date(2026, 12, 2, 7, 0), calendar: calendar), date(2026, 12, 3, 7, 0))
    }

    func testNextOccurrenceSkipsWeekend() {
        let c = config(weekdays: [.monday, .tuesday, .wednesday, .thursday, .friday])
        // Friday 08:00 -> Monday 07:00
        XCTAssertEqual(WakePlanner.nextOccurrence(of: c, after: date(2026, 12, 4, 8, 0), calendar: calendar), date(2026, 12, 7, 7, 0))
    }

    func testOneShot() {
        var c = config(weekdays: [])
        c.oneShotDate = date(2026, 12, 3, 7, 0)
        XCTAssertEqual(WakePlanner.nextOccurrence(of: c, after: date(2026, 12, 2, 23, 0), calendar: calendar), date(2026, 12, 3, 7, 0))
        XCTAssertNil(WakePlanner.nextOccurrence(of: c, after: date(2026, 12, 3, 7, 1), calendar: calendar))
    }

    func testFreshSessionBackups() throws {
        let s = try XCTUnwrap(WakePlanner.freshSession(for: config(backups: 3, interval: 2), after: date(2026, 12, 2, 1, 0), calendar: calendar))
        XCTAssertEqual(s.occurrence, date(2026, 12, 2, 7, 0))
        XCTAssertEqual(s.backupDates, [date(2026, 12, 2, 7, 2), date(2026, 12, 2, 7, 4), date(2026, 12, 2, 7, 6)])
        XCTAssertEqual(s.end, date(2026, 12, 2, 7, 6))
    }

    func testActiveSessionIsKeptWhileRinging() throws {
        let c = config(backups: 10)
        let s = try XCTUnwrap(WakePlanner.freshSession(for: c, after: date(2026, 12, 2, 1, 0), calendar: calendar))
        // 07:03, main rang, mission not done: keep today's session.
        XCTAssertEqual(WakePlanner.plan(config: c, existing: s, now: date(2026, 12, 2, 7, 3), calendar: calendar), s)
        // After the chain is exhausted, move to tomorrow.
        let later = WakePlanner.plan(config: c, existing: s, now: date(2026, 12, 2, 8, 0), calendar: calendar)
        XCTAssertEqual(later?.occurrence, date(2026, 12, 3, 7, 0))
    }

    func testCompletedSessionMovesToTomorrow() throws {
        let c = config()
        var s = try XCTUnwrap(WakePlanner.freshSession(for: c, after: date(2026, 12, 2, 1, 0), calendar: calendar))
        s.completed = true
        let next = WakePlanner.plan(config: c, existing: s, now: date(2026, 12, 2, 7, 4), calendar: calendar)
        XCTAssertEqual(next?.occurrence, date(2026, 12, 3, 7, 0))
        XCTAssertEqual(next?.completed, false)
    }

    func testEditingUpcomingAlarmReplansImmediately() throws {
        var c = config()
        let s = try XCTUnwrap(WakePlanner.freshSession(for: c, after: date(2026, 12, 2, 1, 0), calendar: calendar))
        c.hour = 6
        c.minute = 30
        let next = WakePlanner.plan(config: c, existing: s, now: date(2026, 12, 2, 2, 0), calendar: calendar)
        XCTAssertEqual(next?.occurrence, date(2026, 12, 2, 6, 30))
    }

    func testDisabledHasNoSession() {
        var c = config()
        c.enabled = false
        XCTAssertNil(WakePlanner.plan(config: c, existing: nil, now: date(2026, 12, 2, 1, 0), calendar: calendar))
    }

    func testDeferForMissionPushesBackupsAndKeepsMinimum() throws {
        let c = config(backups: 10)
        let s = try XCTUnwrap(WakePlanner.freshSession(for: c, after: date(2026, 12, 2, 1, 0), calendar: calendar))
        let now = date(2026, 12, 2, 7, 3, 30) // backups at 07:01..07:03 already rang
        let d = WakePlanner.deferForMission(s, now: now)
        XCTAssertEqual(d.backupsStart, now.addingTimeInterval(WakePlanner.missionGrace))
        XCTAssertEqual(d.count, 7)
        XCTAssertTrue(d.isActive(at: now))

        let nearlyDone = date(2026, 12, 2, 7, 9, 30) // only 07:10 left
        XCTAssertEqual(WakePlanner.deferForMission(s, now: nearlyDone).count, WakePlanner.minimumBackupsDuringMission)
    }

    func testBackupIDsAreStableAndDistinct() {
        let id = UUID()
        XCTAssertEqual(WakePlanner.backupID(configID: id, index: 3), WakePlanner.backupID(configID: id, index: 3))
        let ids = Set((0..<20).map { WakePlanner.backupID(configID: id, index: $0) } + [id])
        XCTAssertEqual(ids.count, 21)
    }

    func testDesiredBackupsOnlyFuture() throws {
        let c = config(backups: 5)
        let s = try XCTUnwrap(WakePlanner.freshSession(for: c, after: date(2026, 12, 2, 1, 0), calendar: calendar))
        let desired = WakePlanner.desiredBackups(configID: c.id, session: s, now: date(2026, 12, 2, 7, 2, 30))
        XCTAssertEqual(Set(desired.values), [date(2026, 12, 2, 7, 3), date(2026, 12, 2, 7, 4), date(2026, 12, 2, 7, 5)])
    }

    // MARK: Until done

    func testUntilDoneHasNoLastBackup() throws {
        var c = config()
        c.backupsUntilDone = true
        let s = try XCTUnwrap(WakePlanner.freshSession(for: c, after: date(2026, 12, 2, 1, 0), calendar: calendar))
        XCTAssertNil(s.count)
        XCTAssertNil(s.remainingBackups(at: date(2026, 12, 2, 7, 30)))
        // Still ringing an hour in.
        XCTAssertTrue(s.isActive(at: date(2026, 12, 2, 8, 0)))
        XCTAssertEqual(s.nextBackup(after: date(2026, 12, 2, 8, 0, 10)), date(2026, 12, 2, 8, 1))
        // But a forgotten phone gives up eventually.
        XCTAssertFalse(s.isActive(at: date(2026, 12, 2, 7, 0).addingTimeInterval(WakeSession.openEndedLimit + 120)))
    }

    func testRollingWindowIsLimitedAndMovesOn() throws {
        var c = config(interval: 2)
        c.backupsUntilDone = true
        let s = try XCTUnwrap(WakePlanner.freshSession(for: c, after: date(2026, 12, 2, 1, 0), calendar: calendar))
        let early = WakePlanner.desiredBackups(configID: c.id, session: s, now: date(2026, 12, 2, 6, 0), limit: 3)
        XCTAssertEqual(Set(early.values), [date(2026, 12, 2, 7, 2), date(2026, 12, 2, 7, 4), date(2026, 12, 2, 7, 6)])
        let later = WakePlanner.desiredBackups(configID: c.id, session: s, now: date(2026, 12, 2, 7, 5), limit: 3)
        XCTAssertEqual(Set(later.values), [date(2026, 12, 2, 7, 6), date(2026, 12, 2, 7, 8), date(2026, 12, 2, 7, 10)])
        // IDs stay tied to the position in the chain, so a refill only adds the new tail.
        XCTAssertEqual(Set(early.keys).intersection(later.keys).count, 1)
    }

    func testDeferKeepsUntilDoneOpen() throws {
        var c = config()
        c.backupsUntilDone = true
        let s = try XCTUnwrap(WakePlanner.freshSession(for: c, after: date(2026, 12, 2, 1, 0), calendar: calendar))
        let now = date(2026, 12, 2, 7, 3, 30)
        let d = WakePlanner.deferForMission(s, now: now)
        XCTAssertNil(d.count)
        XCTAssertEqual(d.nextBackup(after: now), now.addingTimeInterval(WakePlanner.missionGrace))
    }

    func testBudgetGivesEveryoneAFloorThenFillsTheSoonest() {
        let a = UUID(), b = UUID(), c = UUID()
        let base = date(2026, 12, 2, 7, 0)
        let result = WakePlanner.allocate(budget: 30, wants: [
            (b, base.addingTimeInterval(3600), 20),
            (a, base, 20),
            (c, base.addingTimeInterval(7200), 3),
        ])
        XCTAssertEqual(result[c], 3)
        XCTAssertEqual(result[a], 20)
        XCTAssertEqual(result[b], 7)
        XCTAssertEqual(result.values.reduce(0, +), 30)
    }

    // MARK: Wake-up check

    func testWakeUpCheck() throws {
        var c = config()
        c.wakeCheckMinutes = 10
        let done = date(2026, 12, 2, 7, 4)
        let check = try XCTUnwrap(WakePlanner.checkSession(for: c, completedAt: done))
        XCTAssertEqual(check.phase, .check)
        XCTAssertEqual(check.occurrence, date(2026, 12, 2, 7, 14))
        XCTAssertEqual(check.backupsStart, date(2026, 12, 2, 7, 16))

        // Before it rings it is kept (not replaced by tomorrow's alarm), but not active.
        let before = date(2026, 12, 2, 7, 10)
        XCTAssertTrue(check.isCheckPending(at: before))
        XCTAssertFalse(check.isActive(at: before))
        XCTAssertEqual(WakePlanner.plan(config: c, existing: check, now: before, calendar: calendar), check)

        // Two minutes to just confirm; after that it's a normal backup chain.
        XCTAssertTrue(check.acceptsConfirmation(at: date(2026, 12, 2, 7, 15)))
        XCTAssertFalse(check.acceptsConfirmation(at: date(2026, 12, 2, 7, 16, 1)))
        XCTAssertTrue(check.isActive(at: date(2026, 12, 2, 7, 20)))

        // Once confirmed, the next morning is planned.
        var confirmed = check
        confirmed.completed = true
        XCTAssertEqual(WakePlanner.plan(config: c, existing: confirmed, now: date(2026, 12, 2, 7, 15), calendar: calendar)?.occurrence,
                       date(2026, 12, 3, 7, 0))
    }

    func testNoCheckWhenOff() {
        var c = config()
        c.wakeCheckMinutes = 0
        XCTAssertNil(WakePlanner.checkSession(for: c, completedAt: date(2026, 12, 2, 7, 4)))
    }

    // MARK: Stored data from older versions

    func testLegacyConfigAndSessionDecode() throws {
        let id = UUID()
        let legacyConfig = """
        {"id":"\(id.uuidString)","hour":6,"minute":30,"weekdays":[2,3],"label":"","enabled":true,
         "mission":"shake","backupCount":4,"backupIntervalMinutes":2}
        """
        let c = try JSONDecoder().decode(AlarmConfig.self, from: Data(legacyConfig.utf8))
        XCTAssertEqual(c.missions, [MissionStep(kind: .shake)])
        XCTAssertEqual(c.backupCount, 4)
        XCTAssertTrue(c.backupsUntilDone, "existing alarms move to the new default")
        XCTAssertEqual(c.wakeCheckMinutes, 0)

        let legacySession = #"{"occurrence":0,"backupsStart":60,"count":5,"interval":60,"completed":false}"#
        let s = try JSONDecoder().decode(WakeSession.self, from: Data(legacySession.utf8))
        XCTAssertEqual(s.phase, .mission)
        XCTAssertEqual(s.count, 5)

        let roundTrip = try JSONDecoder().decode(AlarmConfig.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(roundTrip, c)
    }

    // MARK: History bookkeeping

    func testDeferralKeepsCountOfBackupsThatRang() throws {
        var c = config()
        c.backupsUntilDone = true
        let s = try XCTUnwrap(WakePlanner.freshSession(for: c, after: date(2026, 12, 2, 1, 0), calendar: calendar))
        let opened = date(2026, 12, 2, 7, 3, 30)          // 07:01, 07:02, 07:03 rang
        let d = WakePlanner.deferForMission(s, now: opened)
        XCTAssertEqual(d.rungBefore, 3)
        XCTAssertEqual(d.startedAt, opened)
        // Wander off; two more ring after the grace, then a second deferral keeps the first start.
        let back = opened.addingTimeInterval(WakePlanner.missionGrace + 90)
        XCTAssertEqual(d.totalRung(at: back), 5)
        let d2 = WakePlanner.deferForMission(d, now: back)
        XCTAssertEqual(d2.rungBefore, 5)
        XCTAssertEqual(d2.startedAt, opened)
    }

    func testOldSavedStateStillLoads() throws {
        let old = #"{"configs":[],"sessions":[],"scheduledMain":[],"scheduledBackups":[]}"#
        let state = try JSONDecoder().decode(PersistedState.self, from: Data(old.utf8))
        XCTAssertTrue(state.history.isEmpty)
        let step = try JSONDecoder().decode(MissionStep.self, from: Data(#"{"kind":"walk"}"#.utf8))
        XCTAssertEqual(step.difficulty, .normal)
    }

    func testHistoryIsBounded() {
        var state = PersistedState()
        for i in 0..<(WakeRecord.limit + 5) {
            state.record(WakeRecord(configID: UUID(), label: "\(i)", missions: [], ringAt: Date(), backupsRung: 0, outcome: .done))
        }
        XCTAssertEqual(state.history.count, WakeRecord.limit)
        XCTAssertEqual(state.history.first?.label, "5")
    }

    func testDurations() {
        XCTAssertEqual(WakeRecord.duration(42), "42 s")
        XCTAssertEqual(WakeRecord.duration(150), "2 min 30 s")
        XCTAssertEqual(WakeRecord.duration(14 * 60), "14 min")
        XCTAssertEqual(WakeRecord.duration(3900), "1 h 5 min")
    }

    // MARK: Morning lock

    @MainActor
    private func lockStore(_ c: AlarmConfig) -> AlarmStore {
        let defaults = UserDefaults(suiteName: "rise.tests.lock.\(UUID().uuidString)")!
        let store = AlarmStore(defaults: defaults, vault: MemoryVault())
        store.mutate { $0.configs = [c] }
        return store
    }

    @MainActor
    func testLockStartsAnHourBeforeTheAlarm() {
        let c = config()
        let store = lockStore(c)
        let ring = Calendar.current.nextDate(after: Date(), matching: DateComponents(hour: 7, minute: 0, second: 0), matchingPolicy: .nextTime)!
        XCTAssertNil(store.lockedUntil(c, now: ring.addingTimeInterval(-2 * 3600)))
        XCTAssertEqual(store.lockedUntil(c, now: ring.addingTimeInterval(-30 * 60)), ring)
        var off = c
        off.enabled = false
        XCTAssertNil(store.lockedUntil(off, now: ring.addingTimeInterval(-30 * 60)))
    }

    @MainActor
    func testLockHoldsWhileTheMorningIsOpen() {
        let c = config()
        let store = lockStore(c)
        let rang = Date().addingTimeInterval(-5 * 60)
        store.mutate { $0.sessions[c.id] = WakeSession(occurrence: rang, backupsStart: rang.addingTimeInterval(60), count: nil, interval: 60) }
        XCTAssertNotNil(store.lockedUntil(c))
        XCTAssertFalse(store.delete(id: c.id))
        var later = c
        // Far from now whatever time the test runs, so the edited alarm isn't itself within its lock hour.
        later.hour = (Calendar.current.component(.hour, from: Date()) + 12) % 24
        XCTAssertFalse(store.upsert(later))
        XCTAssertEqual(store.config(id: c.id)?.hour, 7)
        XCTAssertEqual(store.configs.count, 1)

        // Done: the lock lifts.
        store.mutate { $0.sessions[c.id]?.completed = true }
        let ring = WakePlanner.nextOccurrence(of: c, after: Date())!
        if ring.timeIntervalSinceNow > AlarmStore.lockLead {
            XCTAssertTrue(store.upsert(later))
            XCTAssertTrue(store.delete(id: c.id))
        }
    }

    func testNewAlarmsHaveAWakeUpCheck() {
        XCTAssertEqual(AlarmConfig().wakeCheckMinutes, 10)
    }
}
