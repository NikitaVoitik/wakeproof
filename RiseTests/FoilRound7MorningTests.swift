import XCTest
@testable import Rise

/// Review round 6, items 1, 5 and 9: the finale promises a check only once the phone accepted it,
/// a screen left behind by a restarted morning gives way (and its queued input lands nowhere),
/// and check history keeps only what each action or observation establishes.
@MainActor
final class FoilRound7MorningTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }()
    private func at(_ h: Int, _ m: Int, _ s: Int = 0, day: Int = 2) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m, second: s))!
    }

    private func firstTrain() -> AlarmConfig {
        var c = AlarmConfig()
        c.label = "First train"
        c.hour = 6; c.minute = 43
        c.weekdays = Set(Weekday.allCases)
        c.backupCount = 3
        c.backupIntervalMinutes = 3
        c.backupsUntilDone = false
        c.wakeCheckMinutes = 8
        c.missions = [MissionStep(kind: .math), MissionStep(kind: .walk)]
        return c
    }

    /// Ringing from 06:43, finished at 06:51: the check is intended for 06:59, its deadline 07:01.
    private func finishedAt0651() -> (PersistedState, AlarmConfig, MorningKey) {
        let c = firstTrain()
        var st = PersistedState()
        st.configs = [c]
        st.sessions[c.id] = WakePlanner.freshSession(for: c, after: at(1, 0), calendar: cal)
        st.settle(now: at(6, 44))
        let mission = st.sessions[c.id]!.key(c.id)
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(6, 51), escaped: false))
        return (st, c, mission)
    }

    // MARK: #1 `Check at 06:59` only once the phone accepted it

    func testTheFinishSavesTheIntendedCheckButPromisesNothingUntilAlarmKitAnswers() throws {
        let (st, _, _) = finishedAt0651()
        let f = try XCTUnwrap(st.finish)
        XCTAssertEqual(f.checkAt, at(6, 59), "the intended time, saved at the finish")
        XCTAssertEqual(f.deadlineAt, at(7, 1), "its missed-check deadline, saved with it")
        XCTAssertNil(f.checkArmed)
        XCTAssertNil(f.deadlineArmed)
        XCTAssertFalse(f.checkHeld)
        XCTAssertEqual(f.checkLine, "Check at 06:59 · arming")
    }

    func testARefusedCheckSaysSoAndARetryArmsTheSame0659() throws {
        var (st, c, _) = finishedAt0651()
        let checkID = WakePlanner.checkID(configID: c.id), deadlineID = WakePlanner.deadlineID(configID: c.id)
        // The first sync: AlarmKit refuses the check, accepts its deadline.
        st.scheduledBackups[c.id] = [deadlineID: at(7, 1)]
        AlarmScheduler.noteArming(&st, refused: [checkID])
        XCTAssertEqual(st.finish?.checkArmed, false)
        XCTAssertEqual(st.finish?.deadlineArmed, true)
        XCTAssertEqual(st.finish?.checkLine, "Check at 06:59 not armed\nTouch here to arm it again")
        // The retry asks for the same appointment: the check session still holds 06:59.
        let retry = WakePlanner.checkAppointments(st.sessions[c.id]!, configID: c.id, now: at(6, 53))
        XCTAssertEqual(retry[checkID], at(6, 59))
        XCTAssertEqual(retry[deadlineID], at(7, 1))
        st.scheduledBackups[c.id] = retry
        AlarmScheduler.noteArming(&st, refused: [])
        XCTAssertEqual(st.finish?.checkAt, at(6, 59))
        XCTAssertTrue(st.finish?.checkHeld == true)
        XCTAssertEqual(st.finish?.checkLine, "Check at 06:59")
    }

    func testARefusedMissedCheckDeadlineIsNamed() {
        var (st, c, _) = finishedAt0651()
        let checkID = WakePlanner.checkID(configID: c.id), deadlineID = WakePlanner.deadlineID(configID: c.id)
        st.scheduledBackups[c.id] = [checkID: at(6, 59)]
        AlarmScheduler.noteArming(&st, refused: [deadlineID])
        XCTAssertEqual(st.finish?.checkArmed, true)
        XCTAssertEqual(st.finish?.checkLine, "Check at 06:59 · missed-check 07:01 not armed\nTouch here to arm it again")
        // An answer about another time is not acceptance of this one.
        st.scheduledBackups[c.id] = [checkID: at(7, 30), deadlineID: at(7, 32)]
        var f = st.finish!
        f.checkArmed = nil; f.deadlineArmed = nil
        f.noteArming(scheduled: st.scheduledBackups[c.id]!, failed: [])
        XCTAssertFalse(f.checkHeld)
    }

    func testTheFinaleReadsArmingFromTheStoredReceiptOfThatSameFinish() throws {
        var (st, c, _) = finishedAt0651()
        let shown = try XCTUnwrap(st.finish)
        XCTAssertEqual(FoilMissionView.finaleCheckLine(receipt: shown, stored: st.finish, debugArmed: nil), "Check at 06:59 · arming")
        st.scheduledBackups[c.id] = WakePlanner.checkAppointments(st.sessions[c.id]!, configID: c.id, now: at(6, 52))
        AlarmScheduler.noteArming(&st, refused: [])
        XCTAssertEqual(FoilMissionView.finaleCheckLine(receipt: shown, stored: st.finish, debugArmed: nil), "Check at 06:59")
        // Another finish's answer never speaks for this one.
        var other = st.finish!
        other.at = at(6, 52)
        other.checkArmed = false
        XCTAssertEqual(FoilMissionView.finaleCheckLine(receipt: shown, stored: other, debugArmed: nil), "Check at 06:59 · arming")
        XCTAssertNil(FoilMissionView.finaleCheckLine(receipt: nil, stored: st.finish, debugArmed: nil))
    }

    // MARK: #5 The screen left open when the morning restarts

    func testForegroundAfterTheCheckDeadlineReplacesTheCheckWithMissionOneOfTheRestartedAttempt() throws {
        var (st, c, _) = finishedAt0651()
        let check = try XCTUnwrap(st.entry(at: at(6, 59, 30)))
        XCTAssertTrue(check.isCheck)
        // While the check is open, the screen stays.
        XCTAssertNil(AlarmScheduler.foregroundRoute(current: check, entry: st.entry(at: at(7, 0)), state: st, now: at(7, 0)))
        // Locked with the check on screen; back at 07:02, after its deadline.
        st.settle(now: at(7, 2))
        let entry = try XCTUnwrap(st.entry(at: at(7, 2)))
        let routed = try XCTUnwrap(AlarmScheduler.foregroundRoute(current: check, entry: entry, state: st, now: at(7, 2)),
                                   "a cover already open no longer skips routing")
        XCTAssertFalse(routed.isCheck)
        XCTAssertEqual(routed.startAt, 0, "mission one")
        XCTAssertEqual(routed.morning?.attempt, 1, "of the restarted attempt")
        XCTAssertEqual(routed.configID, c.id)
        // The lapsed check follows its own identity (review r8 #2), not whatever entry is offered:
        // with no general entry it still opens its own restarted attempt, never nothing or another.
        XCTAssertEqual(AlarmScheduler.foregroundRoute(current: check, entry: nil, state: st, now: at(7, 2))?.morning, routed.morning)
        // A preview stays.
        let preview = PendingMission(configID: c.id, steps: c.missionSteps, preview: true)
        XCTAssertNil(AlarmScheduler.foregroundRoute(current: preview, entry: entry, state: st, now: at(7, 2)))
        // The screen of the open morning itself stays.
        XCTAssertNil(AlarmScheduler.foregroundRoute(current: entry, entry: entry, state: st, now: at(7, 3)))
    }

    func testTheCheckOnScreenReadsItsOwnDeadlineNotTheAlarmsCurrentSession() throws {
        var (st, c, _) = finishedAt0651()
        let key = try XCTUnwrap(st.entry(at: at(6, 59, 30))?.morning)
        XCTAssertEqual(FoilCheckLayer.deadline(morning: key, configID: c.id, state: st, now: at(6, 59, 30)), at(7, 1))
        st.settle(now: at(7, 2))
        // The alarm's current session is now the restarted attempt, whose confirm-by is still ahead:
        // read from it, the lapsed check would reopen.
        XCTAssertGreaterThan(st.sessions[c.id]!.confirmBy, at(7, 2))
        XCTAssertLessThanOrEqual(FoilCheckLayer.deadline(morning: key, configID: c.id, state: st, now: at(7, 2)), at(7, 2),
                                 "its own check is closed")
    }

    func testAQueuedPartialInputLandsOnlyInTheMorningAndAttemptThatProducedIt() throws {
        let c = firstTrain()
        var st = PersistedState()
        st.configs = [c]
        st.sessions[c.id] = WakePlanner.freshSession(for: c, after: at(1, 0), calendar: cal)
        st.settle(now: at(6, 44))
        let first = st.sessions[c.id]!.key(c.id)
        XCTAssertTrue(st.advance(first, from: 0, at: at(6, 46)))   // on Walk, layer 1
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(6, 51), escaped: false))
        st.settle(now: at(7, 2))                                    // the check lapsed: attempt 1
        let restarted = try XCTUnwrap(st.entry(at: at(7, 2))?.morning)
        XCTAssertNotEqual(restarted, first)

        let store = AlarmStore(defaults: UserDefaults(suiteName: "FoilRound7MorningTests-\(UUID().uuidString)")!)
        store.mutate { $0 = st }
        // The restarted attempt is on screen; a step count queued by the old Walk layer arrives.
        store.pendingMission = PendingMission(configID: c.id, steps: c.missionSteps, startAt: 0, morning: restarted)
        store.saveProgress(for: c.id, layer: 0, target: "120", partial: 0.4, morning: first, now: at(7, 2, 5))
        XCTAssertNil(store.state.session(restarted)?.progress?.target, "not written into another morning of the same alarm")
        XCTAssertNil(store.progress(for: c.id, morning: first, now: at(7, 2, 5)))
        // Its own layer's write lands.
        store.saveProgress(for: c.id, layer: 0, target: "37 + 48", partial: nil, entry: "8", morning: restarted, now: at(7, 2, 6))
        XCTAssertEqual(store.progress(for: c.id, morning: restarted, now: at(7, 2, 6))?.entry, "8")
        // A write for another layer of the right morning lands nowhere either.
        store.saveProgress(for: c.id, layer: 1, target: "x", partial: 0.9, morning: restarted, now: at(7, 2, 7))
        XCTAssertEqual(store.progress(for: c.id, morning: restarted, now: at(7, 2, 7))?.target, "37 + 48")
    }

    // MARK: #9 Check history at the evidence standard of backups

    func testTheObserverKeepsTheChecksOwnAlertAtTheTimeItWasSeen() throws {
        var (st, c, _) = finishedAt0651()
        let checkID = WakePlanner.checkID(configID: c.id)
        st.scheduledBackups[c.id, default: [:]][checkID] = at(6, 59)
        // Seen before its appointment: not this check's alert.
        AlarmScheduler.noteRing(&st, alarmID: checkID, at: at(6, 55))
        XCTAssertNil(st.sessions[c.id]?.checkObservedAt)
        AlarmScheduler.noteRing(&st, alarmID: checkID, at: at(6, 59, 5), evidence: .alerting)
        XCTAssertEqual(st.sessions[c.id]?.checkObservedAt, at(6, 59, 5))
        // Kept across a relaunch.
        st = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(st))
        XCTAssertEqual(st.sessions[c.id]?.checkEvidence, .alerting)
        // A second sighting does not move it.
        AlarmScheduler.noteRing(&st, alarmID: checkID, at: at(7, 0), evidence: .opened)
        XCTAssertEqual(st.sessions[c.id]?.checkObservedAt, at(6, 59, 5))

        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(7, 0, 20), escaped: false))
        let r = try XCTUnwrap(st.history.last)
        let rang = try XCTUnwrap(r.marks?.first { $0.kind == .checkRang })
        XCTAssertEqual(rang.at, at(6, 59), "the appointment")
        XCTAssertEqual(rang.observedAt, at(6, 59, 5), "seen at its own time, not the answer's")
        XCTAssertEqual(rang.evidence, .alerting)
        XCTAssertNil(rang.deliveredAt)
        XCTAssertEqual(r.marks!.filter { $0.kind == .checkRang }.count, 1)
        let map = FoilHistoryMap(r)
        let check = try XCTUnwrap(map.checks.first)
        XCTAssertNil(check.rang, "the delivery time stays unknown: the appointment stays open")
        XCTAssertEqual(check.seenAt ?? -1, 16 * 60 + 5, accuracy: 0.5)
        XCTAssertEqual(FoilHistoryView.detail(r, .check(r.id, attempt: 0)),
                       "I’m up 07:00:20 · check for 06:59 · both impressions kept")
    }

    func testAnEmergencyDuringTheCheckLeavesTheStopAndOnlyAnAlertActuallySeen() throws {
        // Unseen: the stop alone.
        var (st, c, _) = finishedAt0651()
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(7, 0), escaped: true))
        var marks = st.history.last!.marks!
        XCTAssertFalse(marks.contains { $0.kind == .checkRang })
        XCTAssertEqual(marks.filter { $0.kind == .emergency }.count, 1)
        XCTAssertFalse(marks.contains { $0.kind == .checkPassed || $0.kind == .checkMissed })
        // Stopped from the check alarm's own Stop at 06:59:40, then the emergency at 07:00.
        var (seen, c2, _) = finishedAt0651()
        let checkID = WakePlanner.checkID(configID: c2.id)
        seen.scheduledBackups[c2.id, default: [:]][checkID] = at(6, 59)
        AlarmScheduler.noteRing(&seen, alarmID: checkID, at: at(6, 59, 40), evidence: .stopped)
        XCTAssertTrue(AlarmScheduler.complete(&seen, configID: c2.id, now: at(7, 0), escaped: true))
        marks = seen.history.last!.marks!
        let rang = try XCTUnwrap(marks.first { $0.kind == .checkRang })
        XCTAssertEqual(rang.observedAt, at(6, 59, 40))
        XCTAssertEqual(rang.evidence, .stopped)
        XCTAssertNotEqual(rang.evidence, .emergency)
    }

    func testAnElapsedDeadlineLeavesTheMissAndOnlyAnAlertActuallySeen() throws {
        var (st, c, _) = finishedAt0651()
        st.settle(now: at(7, 2))
        var marks = st.history.last!.marks!
        XCTAssertFalse(marks.contains { $0.kind == .checkRang }, "the miss proves no delivery")
        XCTAssertTrue(marks.contains { $0.kind == .checkMissed && $0.at == at(7, 1) && $0.appointment == at(6, 59) })

        var (seen, c2, _) = finishedAt0651()
        let checkID = WakePlanner.checkID(configID: c2.id)
        seen.scheduledBackups[c2.id, default: [:]][checkID] = at(6, 59)
        AlarmScheduler.noteRing(&seen, alarmID: checkID, at: at(7, 0, 10), evidence: .alerting)
        seen.settle(now: at(7, 2))
        marks = seen.history.last!.marks!
        let rang = try XCTUnwrap(marks.first { $0.kind == .checkRang })
        XCTAssertEqual(rang.observedAt, at(7, 0, 10))
        XCTAssertTrue(marks.contains { $0.kind == .checkMissed && $0.at == at(7, 1) })
        let r = seen.history.last!
        XCTAssertEqual(FoilHistoryView.detail(r, .check(r.id, attempt: 0)),
                       "Check for 06:59 missed · no answer by 07:01 · mission one came back")
        _ = c
    }
}
