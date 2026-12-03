import XCTest
@testable import Rise

/// Review round 4, items 1, 2 and 11: the missed-check deadline kept through the answer window,
/// mornings bound to the one the person opened, layers committed before their release plays, and
/// history marks placed only where their evidence supports.
@MainActor
final class FoilReview4MorningTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }()
    private func at(_ h: Int, _ m: Int, _ s: Int = 0, day: Int = 2) -> Date {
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

    private func swimming() -> AlarmConfig {
        var c = AlarmConfig()
        c.label = "Swimming"
        c.hour = 5; c.minute = 30
        c.weekdays = Set(Weekday.allCases)
        c.backupCount = 2
        c.backupIntervalMinutes = 2
        c.backupsUntilDone = false
        c.missions = [MissionStep(kind: .shake), MissionStep(kind: .order)]
        return c
    }

    /// The check that follows finishing at 06:51: it rings 06:59, its deadline is 07:01.
    private func checkAfterFinishing(_ c: AlarmConfig) -> WakeSession {
        var s = WakePlanner.checkSession(for: c, completedAt: at(6, 51))!
        s.origin = at(6, 43)
        s.held = c
        return s
    }

    // MARK: #1 The missed-check deadline

    func testTheDeadlineStaysArmedThroughTheWholeAnswerWindow() {
        let c = firstTrain()
        let s = checkAfterFinishing(c)
        XCTAssertEqual(s.occurrence, at(6, 59))
        XCTAssertEqual(s.deadline, at(7, 1))
        let checkID = WakePlanner.checkID(configID: c.id), deadlineID = WakePlanner.deadlineID(configID: c.id)
        // Before it rings: both.
        XCTAssertEqual(WakePlanner.checkAppointments(s, configID: c.id, now: at(6, 55)), [checkID: at(6, 59), deadlineID: at(7, 1)])
        // Ringing, unanswered (the person opened Rise and left): the deadline is still held.
        XCTAssertEqual(WakePlanner.checkAppointments(s, configID: c.id, now: at(7, 0)), [deadlineID: at(7, 1)])
        XCTAssertEqual(WakePlanner.checkAppointments(s, configID: c.id, now: at(7, 0, 59)), [deadlineID: at(7, 1)])
        // Confirmed, stopped or expired: nothing.
        var done = s; done.completed = true
        XCTAssertTrue(WakePlanner.checkAppointments(done, configID: c.id, now: at(7, 0)).isEmpty)
        XCTAssertTrue(WakePlanner.checkAppointments(s, configID: c.id, now: at(7, 1)).isEmpty)
    }

    func testAForegroundReconcileDuringTheAnswerWindowKeepsTheCheckMorning() {
        let c = firstTrain()
        var st = PersistedState()
        st.configs = [c]
        st.sessions[c.id] = checkAfterFinishing(c)
        st.reconcile(now: at(7, 0), calendar: cal)
        let kept = st.sessions[c.id]
        XCTAssertEqual(kept?.phase, .check)
        XCTAssertEqual(kept?.deadline, at(7, 1))
        XCTAssertFalse(kept?.completed ?? true)
        XCTAssertTrue(kept?.holdsCheckAppointments(at: at(7, 0)) ?? false)
    }

    func testTheRestartAdoptsTheAppointmentsAlreadyPlacedEvenAfterAnEdit() {
        let c = firstTrain()
        var check = checkAfterFinishing(c)
        // Placed with the check before Rise left: the fresh attempt's three backups.
        for i in 0..<3 { check.armed[i] = check.backupDate(i) }
        var st = PersistedState()
        st.sessions[c.id] = check
        // Edited meanwhile: one backup every 10 minutes.
        var edited = c
        edited.backupCount = 1
        edited.backupIntervalMinutes = 10
        st.configs = [edited]
        st.settle(now: at(7, 1, 5))
        let restart = st.sessions[c.id]!
        XCTAssertEqual(restart.attempt, 1)
        XCTAssertEqual(restart.phase, .mission)
        XCTAssertEqual(restart.occurrence, at(7, 1))
        XCTAssertEqual(restart.backupsStart, check.backupsStart)
        XCTAssertEqual(restart.interval, check.interval)
        XCTAssertEqual(restart.count, 3)
        XCTAssertEqual(restart.armed, check.armed, "the appointments AlarmKit already holds are this attempt's")
        XCTAssertEqual(restart.nextArmed(after: at(7, 1, 5)), check.backupDate(0))
    }

    func testReceiptsAlarmKitNoLongerHoldsAreDroppedButPastOnesStayAsEvidence() {
        let c = firstTrain()
        var s = WakeSession(occurrence: at(6, 43), backupsStart: at(6, 46), count: 3, interval: 180)
        for i in 0..<3 { s.armed[i] = s.backupDate(i) }
        var st = PersistedState()
        st.configs = [c]
        st.sessions[c.id] = s
        let ids = (0..<3).map { WakePlanner.backupID(configID: c.id, index: $0) }
        st.scheduledBackups[c.id] = Dictionary(uniqueKeysWithValues: (0..<3).map { (ids[$0], s.backupDate($0)) })
        // 06:47: backup 1 rang (gone from AlarmKit, as fired alarms are); backup 2 was removed by the
        // system; backup 3 is still held.
        st.dropStaleReceipts(live: [ids[2]], now: at(6, 47))
        XCTAssertEqual(st.sessions[c.id]?.armed[0], s.backupDate(0), "a passed appointment is kept as evidence")
        XCTAssertNil(st.sessions[c.id]?.armed[1], "AlarmKit no longer holds it: it cannot ring")
        XCTAssertEqual(st.sessions[c.id]?.armed[2], s.backupDate(2))
        XCTAssertNil(st.scheduledBackups[c.id]?[ids[1]])
        XCTAssertEqual(st.scheduledBackups[c.id]?[ids[2]], s.backupDate(2))
        // The morning screen now promises only what is held.
        XCTAssertEqual(FoilText.armedLimit(st.sessions[c.id]!, now: at(6, 47)), "1 of 2 backups still armed · open Rise to arm the rest")
    }

    func testPartialCoverageGetsItsOwnWholeLineOffTheHeader() {
        var s = WakeSession(occurrence: at(6, 43), backupsStart: at(6, 46), count: 3, interval: 180)
        s.armed = [0: s.backupDate(0), 1: s.backupDate(1)]
        s.observed = [0: at(6, 46, 10)]
        let header = FoilText.morning(label: "First train", session: s, now: at(6, 47), withLimit: false)
        XCTAssertEqual(header, "First train · Backup 1 of 3 rang · next 06:49")
        XCTAssertEqual(FoilText.armedLimit(s, now: at(6, 47)), "1 of 2 backups still armed · open Rise to arm the rest")
    }

    // MARK: #2 The morning the person opened

    /// First train ringing now; Swimming's earlier chain spent and unfinished (one of two done).
    private func twoMornings() -> (PersistedState, AlarmConfig, AlarmConfig, MorningKey, MorningKey) {
        let a = firstTrain(), b = swimming()
        var st = PersistedState()
        st.configs = [a, b]
        var ringing = WakeSession(occurrence: at(6, 43), backupsStart: at(6, 46), count: 3, interval: 180)
        ringing.held = a
        st.sessions[a.id] = ringing
        var spent = WakeSession(occurrence: at(5, 30), backupsStart: at(5, 32), count: 2, interval: 120)
        spent.held = b
        spent.progress = MissionProgress(solved: 1)
        st.unfinished[b.id] = [spent]
        return (st, a, b, ringing.key(a.id), spent.key(b.id))
    }

    func testWithTwoUnfinishedMorningsWeekKeepsTheOneOpened() {
        let (st, a, b, keyA, keyB) = twoMornings()
        let store = AlarmStore(defaults: UserDefaults(suiteName: "FoilReview4MorningTests-\(UUID().uuidString)")!)
        store.mutate { $0 = st }
        let now = at(6, 47)
        // Unselected, the ringing morning comes first.
        XCTAssertEqual(store.outstandingMornings(now: now).first?.1.key(a.id), keyA)
        // Opened from the crease (Swimming), then turned back to Week.
        store.pendingMission = store.state.entry(morning: keyB, at: now)
        XCTAssertEqual(store.pendingMission?.morning, keyB)
        store.pendingMission = nil
        XCTAssertEqual(store.selectedMorning, keyB)
        // The reserved strip and the crease stay with Swimming.
        XCTAssertEqual(store.outstandingMornings(now: now).first?.0.id, b.id)
        XCTAssertEqual(store.outstandingMornings(now: now).first?.1.key(b.id), keyB)
        XCTAssertEqual(store.activeSessions(now: now).first?.1.key(b.id), keyB)
        // Resume reopens Swimming at its own layer.
        let resume = store.state.entry(morning: keyB, at: now)
        XCTAssertEqual(resume?.configID, b.id)
        XCTAssertEqual(resume?.startAt, 1)
        // Its stop cuts Swimming's morning only.
        var after = store.state
        XCTAssertTrue(AlarmScheduler.complete(&after, configID: b.id, morning: keyB, now: now, escaped: true))
        XCTAssertNil(after.unfinished[b.id])
        XCTAssertEqual(after.sessions[a.id]?.completed, false, "the ringing First train is untouched")
        XCTAssertEqual(after.history.last?.configID, b.id)
        XCTAssertEqual(after.history.last?.outcome, .escaped)
    }

    func testTheSystemActionBindsToTheMorningOfTheAlarmThatRang() {
        var (st, a, _, keyA, _) = twoMornings()
        st.sessions[a.id]?.armed = [0: at(6, 46), 1: at(6, 49)]
        let backup = WakePlanner.backupID(configID: a.id, index: 1)
        st.scheduledBackups[a.id] = [backup: at(6, 49)]
        XCTAssertEqual(st.morningKey(alarm: backup, configID: a.id, at: at(6, 49, 5)), keyA)
        XCTAssertEqual(st.morningKey(alarm: a.id, configID: a.id, at: at(6, 44)), keyA)
        XCTAssertNil(st.morningKey(alarm: UUID(), configID: a.id, at: at(6, 44)))
    }

    func testAStopBeforeThePromisedCheckRingsCancelsItAndCutsTheHistory() {
        let c = firstTrain()
        var st = PersistedState()
        st.configs = [c]
        // Finished at 06:51; the record exists, the check is promised for 06:59.
        var record = WakeRecord(configID: c.id, label: c.displayLabel, missions: c.missionSteps, ringAt: at(6, 43),
                                startedAt: at(6, 44), doneAt: at(6, 51), backupsRung: 0, outcome: .done, checkMinutes: 8)
        record.marks = [WakeMark(kind: .finished, at: at(6, 51), attempt: 0)]
        st.record(record)
        let check = checkAfterFinishing(c)
        st.sessions[c.id] = check
        st.scheduledBackups[c.id] = [WakePlanner.checkID(configID: c.id): at(6, 59), WakePlanner.deadlineID(configID: c.id): at(7, 1)]
        let key = check.key(c.id)
        // The strip offers this morning's stop while the check is pending: completion must persist it.
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, morning: key, now: at(6, 55), escaped: true))
        XCTAssertEqual(st.sessions[c.id]?.completed, true)
        XCTAssertNil(st.scheduledBackups[c.id], "the check and its deadline are released")
        let r = st.history.last!
        XCTAssertEqual(r.outcome, .escaped)
        XCTAssertNil(r.check)
        XCTAssertEqual(r.doneAt, at(6, 55))
        XCTAssertFalse(r.marks!.contains { $0.kind == .checkRang }, "it never rang")
        XCTAssertTrue(r.marks!.contains { $0.kind == .emergency && $0.at == at(6, 55) })
        // Nothing is left to ring for this alarm until its next morning.
        XCTAssertTrue(WakePlanner.checkAppointments(st.sessions[c.id]!, configID: c.id, now: at(6, 55)).isEmpty)
    }

    func testAWalkKilledInItsFinalReleaseResumesFinishedNotOnAnEmptyLayer() {
        let c = firstTrain()
        var st = PersistedState()
        st.configs = [c]
        var s = WakeSession(occurrence: at(6, 43), backupsStart: at(6, 46), count: 3, interval: 180)
        s.held = c
        st.sessions[c.id] = s
        let key = s.key(c.id)
        // Math released; Walk's last step reached: the layer commits at once, before its 400 ms release.
        XCTAssertTrue(st.advance(key, from: 0, at: at(6, 45)))
        XCTAssertTrue(st.advance(key, from: 1, at: at(6, 47)))
        // Killed during the release, reopened: nothing to redo, the morning finishes.
        let entry = st.entry(morning: key, at: at(6, 48))
        XCTAssertEqual(entry?.startAt, 2)
        XCTAssertTrue(entry?.allSolved ?? false)
        // The release that does arrive is idempotent.
        XCTAssertFalse(st.advance(key, from: 1, at: at(6, 47, 1)))
        // Only one layer committed: resume on Walk, not finished.
        var one = PersistedState()
        one.configs = [c]
        one.sessions[c.id] = s
        one.advance(key, from: 0, at: at(6, 45))
        XCTAssertEqual(one.entry(morning: key, at: at(6, 48))?.startAt, 1)
        XCTAssertFalse(one.entry(morning: key, at: at(6, 48))?.allSolved ?? true)
    }

    // MARK: #11 History at the times its evidence supports

    private func record(marks: [WakeMark], outcome: WakeRecord.Outcome = .done) -> WakeRecord {
        var r = WakeRecord(configID: UUID(), label: "First train", missions: [MissionStep(kind: .math)], ringAt: at(6, 43),
                           startedAt: at(6, 44), doneAt: at(6, 55), backupsRung: 1, outcome: outcome)
        r.marks = marks
        return r
    }

    func testABackupFirstSeenAtItsStopIsAnAppointmentOutlinePlusTheObservedAction() {
        let r = record(marks: [
            WakeMark(kind: .backup, at: at(6, 46), attempt: 0, ordinal: 1, observedAt: at(6, 48), evidence: .stopped),
            WakeMark(kind: .finished, at: at(6, 55), attempt: 0),
        ])
        let map = FoilHistoryMap(r)
        let h = map.holes.first!
        XCTAssertTrue(h.known, "it rang: the Stop proves it")
        XCTAssertFalse(h.delivered, "when it began ringing is not known")
        XCTAssertEqual(h.at, 180, accuracy: 0.5)
        XCTAssertEqual(h.actionAt ?? -1, 300, accuracy: 0.5)
        XCTAssertEqual(FoilHistoryView.detail(r, .backup(r.id, attempt: 0, ordinal: 1)),
                       "Backup 1 for 06:46 · rang by 06:48:00 · when it began is unknown · 1 backup rang")
        XCTAssertEqual(FoilHistoryView.detail(r, .observation(r.id, attempt: 0, ordinal: 1)),
                       "Stopped from the alarm 06:48:00 · backup 1 for 06:46 · 1 backup rang")
    }

    func testNoSightingPunchesAPreciselyTimedHoleOnlyATimestampedDeliveryDoes() {
        // Review round 5, #8: a sighting 20 s after the appointment proves only that it rang by
        // then (the 60-second window is gone).
        let r = record(marks: [
            WakeMark(kind: .backup, at: at(6, 46), attempt: 0, ordinal: 1, observedAt: at(6, 46, 20), evidence: .alerting),
            WakeMark(kind: .backup, at: at(6, 49), attempt: 0, ordinal: 2, observedAt: at(6, 52), evidence: .alerting),
            WakeMark(kind: .armed, at: at(6, 52), attempt: 0, ordinal: 3),
        ])
        let map = FoilHistoryMap(r)
        XCTAssertFalse(map.holes[0].delivered)
        XCTAssertEqual(map.holes[0].actionAt ?? -1, 200, accuracy: 0.5)
        XCTAssertFalse(map.holes[1].delivered, "seen three minutes late: rang, but not when")
        XCTAssertEqual(map.holes[1].actionAt ?? -1, 540, accuracy: 0.5)
        XCTAssertFalse(map.holes[2].known)
        XCTAssertFalse(map.holes[2].delivered)
    }

    func testAnElapsedCheckRecordsTheMissButNotADelivery() {
        let c = firstTrain()
        var st = PersistedState()
        st.configs = [c]
        st.record(WakeRecord(configID: c.id, label: "First train", missions: c.missionSteps, ringAt: at(6, 43),
                             startedAt: at(6, 44), doneAt: at(6, 51), backupsRung: 0, outcome: .done, checkMinutes: 8))
        st.recordCheck(configID: c.id, morningAt: at(6, 43), attempt: 0, .missed, checkAt: at(6, 59), at: at(7, 1))
        let marks = st.history.last!.marks!
        XCTAssertFalse(marks.contains { $0.kind == .checkRang })
        XCTAssertTrue(marks.contains { $0.kind == .checkMissed && $0.at == at(7, 1) })
        let map = FoilHistoryMap(st.history.last!)
        XCTAssertNil(map.checks.first?.rang)
        XCTAssertEqual(map.checks.first?.passed, false)
        // A passed check establishes the answer; a ring is recorded only from an observation (round 6 #9).
        st.recordCheck(configID: c.id, morningAt: at(6, 43), attempt: 1, .passed, checkAt: at(7, 20), at: at(7, 21))
        XCTAssertFalse(st.history.last!.marks!.contains { $0.kind == .checkRang })
    }

    func testANamedMorningNeverFallsBackToAnotherDatesRecord() {
        let c = firstTrain()
        var st = PersistedState()
        st.record(WakeRecord(configID: c.id, label: "First train", missions: c.missionSteps, ringAt: at(6, 43, day: 1),
                             startedAt: nil, doneAt: at(6, 50, day: 1), backupsRung: 0, outcome: .done))
        XCTAssertNil(st.recordIndex(configID: c.id, morningAt: at(6, 43, day: 2)))
        st.recordCheck(configID: c.id, morningAt: at(6, 43, day: 2), .missed, checkAt: at(6, 59), at: at(7, 1))
        XCTAssertNil(st.history.last!.check, "yesterday's record is not written into")
        st.mark(configID: c.id, morningAt: at(6, 43, day: 2), WakeMark(kind: .emergency, at: at(7, 0)))
        XCTAssertNil(st.history.last!.marks)
        // Older state that names no morning still finds the latest.
        XCTAssertEqual(st.recordIndex(configID: c.id, morningAt: nil), 0)
    }

    func testTheEmergencyCutReadsStoppedAfterItsDuration() {
        let r = record(marks: [WakeMark(kind: .emergency, at: at(6, 55), attempt: 0)], outcome: .escaped)
        XCTAssertEqual(FoilHistoryView.detail(r, .emergency(r.id)), "Stopped after 12 min · 06:55")
    }
}
