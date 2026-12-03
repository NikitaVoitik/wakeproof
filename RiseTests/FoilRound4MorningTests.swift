import XCTest
@testable import Rise

/// Review round 3, items 2, 4, 9 and the Test half of 14: the actual morning on every entry, ringing
/// promises that match what Rise knows, history attached to the event and attempt that made it,
/// and isolated test requests.
@MainActor
final class FoilRound4MorningTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }()
    private func at(_ h: Int, _ m: Int, _ s: Int = 0, day: Int = 2) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m, second: s))!
    }

    private let evening = TouchPrint(samples: [.init(x: 0.3, y: 0.6, radius: 22, t: 0), .init(x: 0.34, y: 0.62, radius: 24, t: 0.2)])
    private let waking = TouchPrint(samples: [.init(x: 0.5, y: 0.5, radius: 18, t: 0), .init(x: 0.52, y: 0.49, radius: 19, t: 0.1)])

    private func firstTrain(check: Int = 0, untilDone: Bool = false) -> AlarmConfig {
        var c = AlarmConfig()
        c.label = "First train"
        c.hour = 6; c.minute = 43
        c.weekdays = Set(Weekday.allCases)
        c.backupCount = 3
        c.backupIntervalMinutes = 3
        c.backupsUntilDone = untilDone
        c.wakeCheckMinutes = check
        c.photoID = "kitchen"
        c.missions = [MissionStep(kind: .math), MissionStep(kind: .photo)]
        c.touchPrint = evening
        return c
    }

    private func morning(_ c: AlarmConfig) -> PersistedState {
        var st = PersistedState()
        st.configs = [c]
        st.sessions[c.id] = WakePlanner.freshSession(for: c, after: at(1, 0), calendar: cal)
        return st
    }

    /// Arms every planned backup of the alarm's current session, as AlarmKit would accept them.
    private func armAll(_ st: inout PersistedState, _ id: UUID) {
        guard let s = st.sessions[id], let count = s.count else { return }
        var scheduled: [UUID: Date] = [:]
        for i in 0..<count {
            st.sessions[id]?.armed[i] = s.backupDate(i)
            scheduled[WakePlanner.backupID(configID: id, index: i)] = s.backupDate(i)
        }
        st.scheduledBackups[id] = scheduled
    }

    private func store(_ st: PersistedState) -> AlarmStore {
        let s = AlarmStore(defaults: UserDefaults(suiteName: "FoilRound4MorningTests-\(UUID().uuidString)")!)
        s.mutate { $0 = st }
        return s
    }

    // MARK: Item 2: the actual morning on every entry

    func testColdOpenAt0654AfterTheFinalBackupReturnsStraightToThePartlyDonePhoto() throws {
        let c = firstTrain()
        var st = morning(c)
        XCTAssertTrue(st.advance(c.id, from: 0, at: at(6, 45)))
        st.updateMorning(c.id, at: at(6, 47)) { $0.progress = MissionProgress(solved: 1, target: "ref", partial: 0.4, entry: "17") }
        // The 06:52 final backup has passed; the chain went quiet at 06:53. Even before anything
        // settled, the spent morning is still the morning (no gap at the transition).
        XCTAssertEqual(st.morning(for: c.id, at: at(6, 54))?.occurrence, at(6, 43))
        // Launch: settled synchronously first, then routed.
        st.settle(now: at(6, 54))
        let entry = try XCTUnwrap(st.entry(at: at(6, 54)))
        XCTAssertEqual(entry.configID, c.id)
        XCTAssertFalse(entry.isCheck)
        XCTAssertEqual(entry.steps.map(\.kind), [.math, .photo])
        XCTAssertEqual(entry.startAt, 1, "the Photo layer")
        XCTAssertEqual(entry.morning, MorningKey(configID: c.id, occurrence: at(6, 43), attempt: 0))
        XCTAssertEqual(st.morning(entry.morning!, at: at(6, 54))?.progress, MissionProgress(solved: 1, target: "ref", partial: 0.4, entry: "17"))
        // Relaunched from disk: the same.
        let reopened = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(st))
        XCTAssertEqual(reopened.entry(at: at(6, 54))?.startAt, 1)
        XCTAssertEqual(reopened.entry(at: at(6, 54))?.morning, entry.morning)
    }

    func testARingingCheckIsAnEntryTheAnswerCreaseAndOnTheStopStrip() throws {
        let c = firstTrain(check: 8)
        var st = morning(c)
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(6, 50), escaped: false))
        // Before it rings: no morning to resume (only the finish's own finale, until it is seen),
        // but the stop strip keeps the same morning.
        XCTAssertNotNil(st.entry(at: at(6, 55))?.finish)
        st.finish?.seen = true
        XCTAssertNil(st.entry(at: at(6, 55)))
        let s = store(st)
        XCTAssertEqual(s.outstandingMornings(now: at(6, 55)).first?.1.phase, .check)
        XCTAssertEqual(s.outstandingMornings(now: at(6, 55)).first?.1.morningAt, at(6, 43))
        // Ringing: launch opens the confirmation; the week's crease (activeSessions) offers Answer.
        let entry = try XCTUnwrap(st.entry(at: at(6, 59)))
        XCTAssertTrue(entry.isCheck)
        XCTAssertEqual(entry.morning?.occurrence, at(6, 58))
        XCTAssertEqual(s.activeSessions(now: at(6, 59)).first?.1.phase, .check)
        XCTAssertTrue(s.activeSessions(now: at(6, 59)).first!.1.acceptsConfirmation(at: at(6, 59)))
    }

    func testALaterRepeatNeverEvictsYesterdaysUnfinishedAttempt() throws {
        let c = firstTrain()
        var st = morning(c)
        st.updateMorning(c.id, at: at(6, 44)) { $0.progress = MissionProgress(solved: 1, target: "ref", partial: 0.5) }
        st.settle(now: at(7, 30))
        // Tomorrow's 06:43 rings and runs out too.
        st.sessions[c.id] = WakePlanner.freshSession(for: c, after: at(7, 31), calendar: cal)
        XCTAssertEqual(st.sessions[c.id]?.occurrence, at(6, 43, day: 3))
        st.settle(now: at(6, 44, day: 3))
        let both = st.mornings(for: c.id, at: at(6, 44, day: 3))
        XCTAssertEqual(both.map(\.occurrence), [at(6, 43, day: 3), at(6, 43)], "ringing first, yesterday kept")
        st.settle(now: at(8, 0, day: 3))
        XCTAssertEqual(st.unfinished[c.id]?.map(\.occurrence), [at(6, 43), at(6, 43, day: 3)])
        // Finishing yesterday's (bound to it) leaves today's open, and logs yesterday's morning.
        let yesterday = MorningKey(configID: c.id, occurrence: at(6, 43), attempt: 0)
        XCTAssertEqual(st.morning(yesterday, at: at(8, 0, day: 3))?.progress?.partial, 0.5)
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, morning: yesterday, now: at(8, 1, day: 3), escaped: false))
        XCTAssertEqual(st.unfinished[c.id]?.map(\.occurrence), [at(6, 43, day: 3)])
        XCTAssertEqual(st.history.last?.ringAt, at(6, 43))
        XCTAssertEqual(st.history.last?.outcome, .done)
    }

    func testEveryActionIsBoundToItsOccurrenceAndAttempt() {
        let c = firstTrain(check: 8)
        var st = morning(c)
        let first = MorningKey(configID: c.id, occurrence: at(6, 43), attempt: 0)
        XCTAssertTrue(st.advance(first, from: 0, at: at(6, 45)))
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, morning: first, now: at(6, 50), escaped: false))
        st.settle(now: at(7, 1))   // check missed: attempt 1 rings from 07:00
        let restarted = MorningKey(configID: c.id, occurrence: at(7, 0), attempt: 1)
        XCTAssertEqual(st.morning(for: c.id, at: at(7, 1))?.key(c.id), restarted)
        // A stale screen of attempt 0 can neither advance nor finish attempt 1.
        XCTAssertFalse(st.advance(first, from: 0, at: at(7, 2)))
        XCTAssertFalse(AlarmScheduler.complete(&st, configID: c.id, morning: first, now: at(7, 2), escaped: true))
        XCTAssertNil(st.morning(for: c.id, at: at(7, 2))?.progress)
        XCTAssertEqual(st.history.last?.outcome, .done)
        // The emergency stop bound to attempt 1 stops attempt 1.
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, morning: restarted, now: at(7, 4), escaped: true))
        XCTAssertEqual(st.history.last?.outcome, .escaped)
        XCTAssertEqual(st.history.last?.marks?.last { $0.kind == .emergency }?.attempt, 1)
    }

    func testTheMorningHoldsItsChainTargetsAndPhotosUntilItIsFinished() throws {
        let c = firstTrain()
        var st = morning(c)
        st.settle(now: at(6, 44))
        st.updateMorning(c.id, at: at(6, 44)) { $0.progress = MissionProgress(solved: 1, target: "ref", partial: 0.2) }
        // The alarm is edited while its morning is open: a new chain and a new photo.
        var edited = c
        edited.missions = [MissionStep(kind: .shake)]
        edited.photoID = "garden"
        edited.touchPrint = nil
        st.configs = [edited]
        let entry = try XCTUnwrap(st.entry(at: at(6, 50)))
        XCTAssertEqual(entry.steps.map(\.kind), [.math, .photo], "the chain it rang with")
        XCTAssertEqual(st.morning(for: c.id, at: at(6, 50))?.held?.photoID, "kitchen")
        XCTAssertTrue(st.photosInUse.isSuperset(of: ["kitchen", "garden"]), "the replaced photo is held")
        // Erasing the alarm keeps the open morning too.
        st.removeAlarm(c.id, now: at(6, 51))
        XCTAssertNotNil(st.entry(at: at(6, 52)))
        XCTAssertTrue(st.photosInUse.contains("kitchen"))
        // Finished: the held photo is released and the record keeps last night's contact as it was.
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(6, 53), escaped: false))
        XCTAssertFalse(st.photosInUse.contains("kitchen"))
        XCTAssertEqual(st.history.last?.eveningPrint, evening)
        XCTAssertEqual(st.history.last?.label, "First train")
    }

    func testASyncsResultsMergeIntoNewerProgressAndNeverOverwriteIt() {
        let c = firstTrain()
        var st = morning(c)
        st.settle(now: at(6, 44))
        let base = st
        // The sync plans and arms against `base`…
        var planned = base
        planned.reconcile(now: at(6, 44), calendar: cal)
        armAll(&planned, c.id)
        // …meanwhile the person solves Math.
        var current = base
        XCTAssertTrue(current.advance(c.id, from: 0, at: at(6, 44, 30)))
        let stale = PersistedState.mergeSync(&current, base: base, planned: planned)
        XCTAssertTrue(stale.isEmpty)
        XCTAssertEqual(current.sessions[c.id]?.progress?.solved, 1, "newer progress kept")
        XCTAssertEqual(current.sessions[c.id]?.armed.count, 3, "what AlarmKit accepted is added")
        XCTAssertEqual(current.scheduledBackups[c.id]?.count, 3)
        // If the morning was finished while the sync was out, what it got armed is withdrawn.
        var finished = base
        AlarmScheduler.complete(&finished, configID: c.id, now: at(6, 44, 40), escaped: false)
        let withdrawn = PersistedState.mergeSync(&finished, base: base, planned: planned)
        XCTAssertEqual(Set(withdrawn), Set(planned.scheduledBackups[c.id]!.keys))
        XCTAssertEqual(finished.sessions[c.id]?.completed, true)
        XCTAssertEqual(finished.history.count, 1)
    }

    func testASilentOneOffAndANapStillArmTheirPromisedCheck() {
        // A one-off.
        var once = firstTrain(check: 8)
        once.weekdays = []
        once.oneShotDate = at(6, 43)
        var st = morning(once)
        st.reconcile(now: at(6, 55), calendar: cal)              // spent and silent: it switches itself off
        XCTAssertFalse(st.config(once.id)!.enabled)
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: once.id, now: at(7, 0), escaped: false))
        st.reconcile(now: at(7, 1), calendar: cal)
        XCTAssertEqual(st.sessions[once.id]?.phase, .check)
        XCTAssertTrue(st.sessions[once.id]!.isCheckPending(at: at(7, 1)))
        XCTAssertEqual(st.sessions[once.id]?.occurrence, at(7, 8))
        // A Nap.
        var nap = FoilDefaults.nap(minutes: 20, now: at(6, 23), calendar: cal)
        nap.wakeCheckMinutes = 8
        nap.backupsUntilDone = false
        nap.backupCount = 3
        nap.backupIntervalMinutes = 3
        var ns = PersistedState()
        ns.configs = [nap]
        ns.sessions[nap.id] = WakePlanner.freshSession(for: nap, after: at(6, 23), calendar: cal)
        ns.reconcile(now: at(7, 30), calendar: cal)
        XCTAssertNotNil(ns.config(nap.id), "an unfinished Nap keeps its chain")
        XCTAssertTrue(AlarmScheduler.complete(&ns, configID: nap.id, now: at(7, 31), escaped: false))
        ns.reconcile(now: at(7, 32), calendar: cal)
        XCTAssertNotNil(ns.config(nap.id), "the Nap stays while its check is promised")
        XCTAssertTrue(ns.sessions[nap.id]!.isCheckPending(at: at(7, 32)))
    }

    func testRiseFollowsTheClockWhileOpen() {
        let c = firstTrain(check: 8)
        var st = morning(c)
        // Ringing: the chain goes quiet a minute after 06:52.
        XCTAssertEqual(st.nextDeadline(after: at(6, 50)), at(6, 53, 1))
        AlarmScheduler.complete(&st, configID: c.id, now: at(6, 50), escaped: false)
        // A promised check: when it rings, then when its window closes.
        XCTAssertEqual(st.nextDeadline(after: at(6, 51)), at(6, 58))
        XCTAssertEqual(st.nextDeadline(after: at(6, 58, 30)), at(7, 0))
    }

    // MARK: Item 4: promises match what Rise knows

    func testTheHeaderSaysOnlyWhatRiseKnows() {
        let c = firstTrain()
        var st = morning(c)
        let s0 = st.sessions[c.id]!
        XCTAssertEqual((0..<3).map { s0.backupDate($0) }, [at(6, 46), at(6, 49), at(6, 52)], "placed times preserved")
        // Nothing accepted by the system: no "next", no "rang", and the warning is not suppressed.
        XCTAssertEqual(FoilText.morning(label: "First train", session: st.sessions[c.id], now: at(6, 50)),
                       "First train · no backups armed · open Rise to arm them")
        // Only 06:46 and 06:49 accepted: "next" never offers the unarmed 06:52.
        st.sessions[c.id]?.armed = [0: at(6, 46), 1: at(6, 49)]
        XCTAssertEqual(FoilText.morning(label: "First train", session: st.sessions[c.id], now: at(6, 47)),
                       "First train · next 06:49 · 1 of 2 backups still armed · open Rise to arm the rest")
        XCTAssertEqual(FoilText.morning(label: "First train", session: st.sessions[c.id], now: at(6, 50)),
                       "First train · no backups armed · open Rise to arm them")
        // The observed backup names its own ordinal (06:49 is backup 2), not a count of elapsed time.
        st.sessions[c.id]?.armed[2] = at(6, 52)
        st.scheduledBackups[c.id] = [WakePlanner.backupID(configID: c.id, index: 1): at(6, 49)]
        AlarmScheduler.noteRing(&st, alarmID: WakePlanner.backupID(configID: c.id, index: 1), at: at(6, 51, 40), evidence: .alerting)
        XCTAssertEqual(st.sessions[c.id]?.observed[1], at(6, 51, 40), "when Rise saw it, never the appointment")
        XCTAssertEqual(st.sessions[c.id]?.evidence[1], .alerting)
        XCTAssertEqual(FoilText.morning(label: "First train", session: st.sessions[c.id], now: at(6, 51, 50)),
                       "First train · Backup 2 of 3 rang · next 06:52")
    }

    func testCoverageIsStatedAtSealAndOnRevisit() {
        let c = firstTrain()
        var st = morning(c)
        let s = st.sessions[c.id]!
        XCTAssertEqual(FoilText.coverage(s, now: at(1, 0)), "No backups armed · open Rise to arm them")
        st.sessions[c.id]?.armed = [0: at(6, 46), 1: at(6, 49)]
        XCTAssertEqual(FoilText.coverage(st.sessions[c.id], now: at(1, 0)), "2 of 3 backups armed · open Rise to arm the rest")
        st.sessions[c.id]?.armed[2] = at(6, 52)
        XCTAssertEqual(FoilText.coverage(st.sessions[c.id], now: at(1, 0)), "3 backups armed · through 06:52")
        XCTAssertEqual(ChainCoverage(st.sessions[c.id]!, now: at(1, 0)), .full(count: 3, through: at(6, 52)))
        // Until done: armed through its horizon, replenished while Rise is open.
        let u = firstTrain(untilDone: true)
        var us = morning(u)
        let us0 = us.sessions[u.id]!; for i in 0..<20 { us.sessions[u.id]?.armed[i] = us0.backupDate(i) }
        XCTAssertEqual(FoilText.coverage(us.sessions[u.id], now: at(1, 0)), "Armed through 07:43 · Rise arms more while open")
        XCTAssertNil(FoilText.coverage(nil, now: at(1, 0)))
    }

    func testUntilDoneIsReplenishedWhileOpen() {
        let u = firstTrain(untilDone: true)
        var st = morning(u)
        let st0 = st.sessions[u.id]!; for i in 0..<20 { st.sessions[u.id]?.armed[i] = st0.backupDate(i) }
        // While open, Rise wakes as each armed backup passes…
        XCTAssertEqual(st.nextDeadline(after: at(6, 47)), at(6, 49, 1))
        // …and then wants the window refilled past what is armed.
        let s = st.sessions[u.id]!
        let wanted = WakePlanner.desiredBackups(configID: u.id, session: s, now: at(6, 49, 1),
                                                limit: WakePlanner.wantedBackups(s, now: at(6, 49, 1)))
        XCTAssertEqual(wanted.count, WakePlanner.openEndedWindow)
        XCTAssertNotNil(wanted[WakePlanner.backupID(configID: u.id, index: 20)])
    }

    func testTheCheckArmsItsDeadlinePlusTheFreshAttemptsBackupsAndTheRestartAdoptsThem() {
        let c = firstTrain(check: 8)
        var st = morning(c)
        AlarmScheduler.complete(&st, configID: c.id, now: at(6, 50), escaped: false)
        let check = st.sessions[c.id]!
        XCTAssertEqual(check.occurrence, at(6, 58))
        XCTAssertEqual(check.confirmBy, at(7, 0))
        // Before Rise leaves: the deadline (07:00) plus all three configured backups of the fresh attempt.
        let wanted = WakePlanner.desiredBackups(configID: c.id, session: check, now: at(6, 51))
        XCTAssertEqual(wanted.values.sorted(), [at(7, 3), at(7, 6), at(7, 9)])
        XCTAssertEqual(WakePlanner.wantedBackups(check, now: at(6, 51)), 3)
        armAll(&st, c.id)
        // Missed: attempt 1 rings at the deadline with those very appointments, adopted.
        st.settle(now: at(7, 1))
        let restart = st.sessions[c.id]!
        XCTAssertEqual(restart.attempt, 1)
        XCTAssertEqual(restart.occurrence, at(7, 0))
        XCTAssertEqual(restart.armed, check.armed.merging([0: at(7, 3), 1: at(7, 6), 2: at(7, 9)]) { $1 })
        XCTAssertEqual(WakePlanner.desiredBackups(configID: c.id, session: restart, now: at(7, 1)), wanted, "same alarms, nothing re-armed")
        XCTAssertEqual(restart.morningAt, at(6, 43))
        XCTAssertEqual(FoilText.coverage(restart, now: at(7, 1)), "3 backups armed · through 07:09")
    }

    // MARK: Item 9: history attached to the event and attempt

    func testMissRestartWithOneObservedBackupThenPassLeavesEveryPrintSelectable() throws {
        let c = firstTrain(check: 8)
        var st = morning(c)
        // Attempt 0: finished at 06:50 with the waking touch.
        st.settle(now: at(6, 44))
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(6, 50), escaped: false, print: waking))
        // The check at 06:58 is missed; attempt 1 rings at 07:00.
        st.settle(now: at(7, 1))
        armAll(&st, c.id)
        // One backup of attempt 1 is seen (its Stop button at 07:03:10); 07:06 is armed but not seen.
        AlarmScheduler.noteRing(&st, alarmID: WakePlanner.backupID(configID: c.id, index: 0), at: at(7, 3, 10), evidence: .stopped)
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(7, 7), escaped: false))
        // Its check at 07:15 is passed at 07:16 with this morning's confirming touch.
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(7, 16), escaped: false, touch: CGPoint(x: 0.5, y: 0.5), print: waking))
        // The alarm is then edited and erased: the record is all that's needed.
        st.configs[0].touchPrint = nil
        st.removeAlarm(c.id, now: at(7, 20))
        XCTAssertEqual(st.history.count, 1)
        let r = st.history[0]
        XCTAssertEqual(r.backupsRung, 1)
        XCTAssertEqual(r.eveningPrint, evening)
        let map = FoilHistoryMap(r)
        XCTAssertEqual(map.segments, [
            .init(attempt: 0, from: 0, to: 7 * 60, finished: true),
            .init(attempt: 1, from: 17 * 60, to: 24 * 60, finished: true),
        ])
        XCTAssertEqual(map.holes, [
            // Seen only at its Stop, 10 s after the appointment: it rang, but delivery is known
            // only for an alert seen in the foreground (review round 4, #11).
            FoilHistoryMap.Hole(attempt: 1, ordinal: 1, at: 1200.0, known: true, observedAt: at(7, 3, 10), evidence: .stopped, actionAt: 1210.0),
            .init(attempt: 1, ordinal: 2, at: 1380.0, known: false, observedAt: nil),
        ], "the second segment's holes, not clipped at the first finish; the unseen one stays unknown")
        XCTAssertEqual(map.checks.map(\.attempt), [0, 1])
        XCTAssertEqual(map.checks.map(\.passed), [false, true], "an open print, then a paired one")
        XCTAssertEqual(map.checks[1].waking, waking)
        XCTAssertEqual(map.evening, evening)
        let picks = map.picks(r.id)
        XCTAssertEqual(Set(picks).count, picks.count, "every element has its own identity")
        for p in [FoilHistoryMap.Pick.check(r.id, attempt: 0), .check(r.id, attempt: 1), .backup(r.id, attempt: 1, ordinal: 1),
                  .armed(r.id, attempt: 1, ordinal: 2), .restart(r.id, attempt: 1), .endpoint(r.id, attempt: 0), .endpoint(r.id, attempt: 1)] {
            XCTAssertTrue(picks.contains(p), "\(p)")
        }
        XCTAssertEqual(FoilHistoryView.detail(r, .check(r.id, attempt: 0)), "Check for 06:58 missed · no answer by 07:00 · mission one came back")
        XCTAssertEqual(FoilHistoryView.detail(r, .check(r.id, attempt: 1)), "I’m up 07:16:00 · check for 07:15 · attempt 2 · both impressions kept")
        XCTAssertEqual(FoilHistoryView.detail(r, .backup(r.id, attempt: 1, ordinal: 1)),
                       "Backup 1 for 07:03 · rang by 07:03:10 · when it began is unknown · 1 backup rang · attempt 2")
        XCTAssertTrue(picks.contains(.observation(r.id, attempt: 1, ordinal: 1)))
        XCTAssertEqual(FoilHistoryView.detail(r, .armed(r.id, attempt: 1, ordinal: 2)), "Backup 2 armed for 07:06 · whether it rang is unknown · attempt 2")
        XCTAssertEqual(FoilHistoryView.detail(r, .restart(r.id, attempt: 1)), "Restarted chain · finished again 07:07 · 1 backup rang")
        // Both contacts are kept with the occurrence: last night's and the waking touches.
        XCTAssertEqual(r.marks?.first { $0.kind == .finished && $0.attempt == 0 }?.print, waking)
    }

    func testAnOlderRecordWithoutAttemptsStillShowsItsRestartedSegment() {
        let ring = at(6, 43)
        var r = WakeRecord(configID: UUID(), label: "First train", missions: [], ringAt: ring, doneAt: at(6, 50), backupsRung: 2, outcome: .done)
        r.marks = [WakeMark(kind: .backup, at: at(6, 46)), WakeMark(kind: .checkRang, at: at(6, 58)),
                   WakeMark(kind: .checkMissed, at: at(7, 0)), WakeMark(kind: .restartDone, at: at(7, 9))]
        let map = FoilHistoryMap(r)
        XCTAssertEqual(map.segments.map(\.attempt), [0, 1])
        XCTAssertEqual(map.segments[1].from, 17 * 60)
        XCTAssertEqual(map.segments[1].to, 26 * 60)
        XCTAssertEqual(map.segments[0].to, 7 * 60)
        XCTAssertEqual(map.checks.map(\.passed), [false])
    }

    // MARK: Item 14 (Test): isolated requests

    func testEveryLayersPhotoIsCopiedAndRemappedIntoTheSnapshot() {
        var swimming = AlarmConfig()
        swimming.label = "Swimming"
        swimming.photoID = "pool"
        var pool = MissionStep(kind: .photo), locker = MissionStep(kind: .photo)
        pool.photoID = "pool"
        locker.photoID = "locker"
        swimming.missions = [pool, MissionStep(kind: .math), locker]
        var n = 0
        let copy: (String) -> String? = { id in n += 1; return "\(id)-copy\(n)" }
        let a = FoilTestChain.isolated(swimming, copy: copy)
        XCTAssertEqual(a.photoID, "pool-copy1")
        XCTAssertEqual(a.missions.map(\.photoID), ["pool-copy1", nil, "locker-copy2"], "same original, same copy")
        let b = FoilTestChain.isolated(swimming, copy: copy)
        XCTAssertTrue(FoilTestChain.photos(of: a).isDisjoint(with: FoilTestChain.photos(of: b)), "test B owns its own copies")
        XCTAssertTrue(FoilTestChain.photos(of: b).isDisjoint(with: ["pool", "locker"]), "editing Swimming's photos can't reach B")
        // Saved and withdrawn under their own identities.
        let defaults = UserDefaults(suiteName: "FoilRound4MorningTests-\(UUID().uuidString)")!
        let idA = UUID(), idB = UUID()
        FoilTestChain.saveSnapshot(swimming, id: idA, defaults: defaults, copy: copy)
        FoilTestChain.saveSnapshot(swimming, id: idB, defaults: defaults, copy: copy)
        let savedB = FoilTestChain.snapshot(id: idB, defaults: defaults)
        FoilTestChain.discard(id: idA, defaults: defaults)
        XCTAssertNil(FoilTestChain.snapshot(id: idA, defaults: defaults))
        XCTAssertEqual(FoilTestChain.snapshot(id: idB, defaults: defaults), savedB)
        XCTAssertEqual(savedB?.missions.map(\.kind), [.photo, .math, .photo])
    }

    func testCancellingATestWhileItArmsIsEffectiveEvenIfAlarmKitAcceptsLateAndSparesTheOther() {
        var ledger = TestAlarmLedger()
        let a = UUID(), b = UUID()
        ledger.begin(a)
        ledger.begin(b)
        // A is cancelled while AlarmKit is still answering.
        XCTAssertTrue(ledger.withdraw(a))
        XCTAssertEqual(ledger.live, [b])
        // AlarmKit accepts A afterwards: it is cancelled at once. B is kept.
        XCTAssertEqual(ledger.accepted(a), .withdraw)
        XCTAssertEqual(ledger.accepted(b), .keep)
        XCTAssertEqual(ledger.live, [b])
        // A second cancel of A (or of a finished test) touches nothing.
        XCTAssertFalse(ledger.withdraw(a))
        XCTAssertEqual(ledger.live, [b])
        XCTAssertTrue(ledger.withdraw(b))
        XCTAssertTrue(ledger.live.isEmpty)
    }
}
