import XCTest
@testable import Rise

/// Review round 5, items 1, 2 and 8: the finish persisted at the instant the last target is met,
/// the chosen morning kept through Week, foregrounding and the emergency strip, and history placed
/// only where its evidence supports.
@MainActor
final class FoilRound6MorningTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }()
    private func at(_ h: Int, _ m: Int, _ s: Int = 0, day: Int = 2) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m, second: s))!
    }

    private let evening = TouchPrint(samples: [.init(x: 0.3, y: 0.6, radius: 22, t: 0), .init(x: 0.34, y: 0.62, radius: 24, t: 0.2)])

    private func firstTrain(check: Int = 8) -> AlarmConfig {
        var c = AlarmConfig()
        c.label = "First train"
        c.hour = 6; c.minute = 43
        c.weekdays = Set(Weekday.allCases)
        c.backupCount = 3
        c.backupIntervalMinutes = 3
        c.backupsUntilDone = false
        c.wakeCheckMinutes = check
        c.photoID = "kitchen"
        c.missions = [MissionStep(kind: .math), MissionStep(kind: .photo)]
        c.touchPrint = evening
        return c
    }

    private func swimming() -> AlarmConfig {
        var c = AlarmConfig()
        c.label = "Swimming"
        c.hour = 6; c.minute = 0
        c.weekdays = Set(Weekday.allCases)
        c.backupCount = 2
        c.backupIntervalMinutes = 3
        c.backupsUntilDone = false
        c.missions = [MissionStep(kind: .shake), MissionStep(kind: .order)]
        return c
    }

    private func morning(_ c: AlarmConfig) -> PersistedState {
        var st = PersistedState()
        st.configs = [c]
        st.sessions[c.id] = WakePlanner.freshSession(for: c, after: at(1, 0), calendar: cal)
        return st
    }

    private func armAll(_ st: inout PersistedState, _ id: UUID) {
        guard let s = st.sessions[id], let count = s.count else { return }
        var scheduled: [UUID: Date] = [:]
        for i in 0..<count {
            st.sessions[id]?.armed[i] = s.backupDate(i)
            scheduled[WakePlanner.backupID(configID: id, index: i)] = s.backupDate(i)
        }
        st.scheduledBackups[id] = scheduled
    }

    /// What a kill and a relaunch keep: the state as saved.
    private func relaunched(_ st: PersistedState) throws -> PersistedState {
        try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(st))
    }

    // MARK: #1 The finish, at the instant the last target is met

    func testFinishedAt0651KilledDuringTheReleaseAndReopenedAt0710KeepsTheCheckAt0659() throws {
        let c = firstTrain()
        var st = morning(c)
        st.settle(now: at(6, 44))
        armAll(&st, c.id)
        let key = st.sessions[c.id]!.key(c.id)
        XCTAssertTrue(st.advance(key, from: 0, at: at(6, 47)))
        // 06:51: Photo registers. The last target is met: the finish is persisted now, with the
        // measured waking contact and the check it arms, before the 400 ms release plays.
        let contact = FinishContact(radius: 19, dx: -9, dy: 4)
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, morning: key, now: at(6, 51), escaped: false, contact: contact))
        // The backups are withdrawn at that instant (nothing of this morning stays scheduled).
        XCTAssertNil(st.scheduledBackups[c.id])
        XCTAssertEqual(st.sessions[c.id]?.phase, .check)
        XCTAssertEqual(st.sessions[c.id]?.occurrence, at(6, 59))
        let f = try XCTUnwrap(st.finish)
        XCTAssertEqual(f.at, at(6, 51))
        XCTAssertEqual(f.checkAt, at(6, 59))
        XCTAssertEqual(f.contact, contact)
        XCTAssertEqual(f.morning, key)
        XCTAssertEqual(st.history.last?.doneAt, at(6, 51))

        // Killed during the release. Reopened at 06:55: the same finale, the same check.
        var early = try relaunched(st)
        early.settle(now: at(6, 55))
        let finale = try XCTUnwrap(early.entry(at: at(6, 55)))
        XCTAssertEqual(finale.finish?.at, at(6, 51))
        XCTAssertEqual(finale.finish?.checkAt, at(6, 59))
        XCTAssertEqual(finale.finish?.contact, contact)
        XCTAssertTrue(finale.allSolved, "nothing left to solve: it only plays the finale")

        // Reopened at 07:10 instead: the check at 06:59 is the actual deadline, not 07:18. It was
        // missed (no answer by 07:01): mission one is back as attempt 2 and the finale is not replayed.
        var late = try relaunched(st)
        late.settle(now: at(7, 10))
        let entry = try XCTUnwrap(late.entry(at: at(7, 10)))
        XCTAssertNil(entry.finish)
        XCTAssertEqual(entry.morning?.attempt, 1)
        XCTAssertEqual(entry.morning?.occurrence, at(7, 1))
        XCTAssertEqual(entry.startAt, 0)
        let r = try XCTUnwrap(late.history.last)
        XCTAssertEqual(r.check, .missed)
        let missed = try XCTUnwrap(r.marks?.first { $0.kind == .checkMissed })
        XCTAssertEqual(missed.at, at(7, 1))
        XCTAssertEqual(missed.appointment, at(6, 59))
        XCTAssertFalse(r.marks!.contains { $0.at == at(7, 18) || $0.appointment == at(7, 18) })
    }

    func testAFinishSeenIsNotReopened() throws {
        let c = firstTrain()
        var st = morning(c)
        st.settle(now: at(6, 44))
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(6, 51), escaped: false))
        XCTAssertNotNil(st.entry(at: at(6, 52))?.finish)
        st.finish?.seen = true
        XCTAssertNil(st.entry(at: at(6, 52)))
    }

    func testPhotoCommitsOnRegistrationBeforeItsAlignmentPlays() {
        XCTAssertEqual(FoilPhoto.afterRegistration(held: false), [.commit, .align, .announce, .release])
        XCTAssertEqual(FoilPhoto.afterRegistration(held: true), [.align, .announce], "a held capture commits nothing")
    }

    func testTheFinaleNeverPromisesACheckTheSchedulerSuppressed() throws {
        let c = firstTrain()
        var st = morning(c)
        // Yesterday's morning is still open, silent and unfinished.
        var yesterday = WakePlanner.freshSession(for: c, after: at(1, 0, day: 1), calendar: cal)!
        yesterday.held = c
        yesterday.origin = yesterday.occurrence
        st.unfinished[c.id] = [yesterday]
        st.settle(now: at(6, 45))
        XCTAssertTrue(st.sessions[c.id]!.isActive(at: at(6, 45)), "today's morning is ringing")
        // Finishing yesterday's while today's rings: the scheduler arms no check for it, so the
        // finale says none.
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, morning: yesterday.key(c.id), now: at(6, 46), escaped: false))
        XCTAssertNil(st.finish?.checkAt)
        XCTAssertEqual(st.sessions[c.id]?.phase, .mission, "today's chain is untouched")
        // Today's own finish arms its check, and that is the one the finale names.
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, morning: st.sessions[c.id]!.key(c.id), now: at(6, 50), escaped: false))
        XCTAssertEqual(st.finish?.checkAt, at(6, 58))
        XCTAssertEqual(st.sessions[c.id]?.occurrence, at(6, 58))
        // An emergency stop arms none.
        var stop = morning(firstTrain())
        let sc = stop.configs[0]
        stop.settle(now: at(6, 44))
        XCTAssertTrue(AlarmScheduler.complete(&stop, configID: sc.id, now: at(6, 50), escaped: true))
        XCTAssertNil(stop.finish?.checkAt)
        XCTAssertEqual(stop.finish?.escaped, true)
    }

    // MARK: #2 The chosen morning, kept

    private func twoMornings() -> (PersistedState, AlarmConfig, AlarmConfig, MorningKey) {
        let train = firstTrain(check: 0), swim = swimming()
        var st = PersistedState()
        st.configs = [train, swim]
        st.sessions[train.id] = WakePlanner.freshSession(for: train, after: at(1, 0), calendar: cal)
        // Swimming rang at 06:00, its chain ran out: open, silent, unfinished; Shake already done.
        var s = WakePlanner.freshSession(for: swim, after: at(1, 0), calendar: cal)!
        s.progress = MissionProgress(solved: 1)
        st.sessions[swim.id] = s
        st.settle(now: at(6, 45))
        let key = st.morning(for: swim.id, at: at(6, 45))!.key(swim.id)
        return (st, train, swim, key)
    }

    func testTheSelectedMorningSurvivesWeekAndBackgroundingAndRelaunch() throws {
        let (st, train, _, swimKey) = twoMornings()
        // Without a selection the ringing First train comes first.
        XCTAssertEqual(st.entry(at: at(6, 46))?.configID, train.id)
        let defaults = UserDefaults(suiteName: "FoilRound6MorningTests-\(UUID().uuidString)")!
        let store = AlarmStore(defaults: defaults)
        store.mutate { $0 = st }
        // Swimming opened (Resume), then Week: the mission screen closes, the selection stays.
        store.pendingMission = PendingMission(configID: swimKey.configID, steps: swimming().missionSteps, startAt: 1, morning: swimKey)
        store.pendingMission = nil
        XCTAssertEqual(store.selectedMorning, swimKey)
        // Backgrounded and killed: the relaunched store still holds it, and foreground entry
        // returns to Swimming at Tap in order, not to the first outstanding morning.
        let reopened = AlarmStore(defaults: defaults)
        XCTAssertEqual(reopened.selectedMorning, swimKey)
        reopened.mutate { $0.settle(now: at(6, 47)) }
        let entry = try XCTUnwrap(reopened.state.entry(at: at(6, 47)))
        XCTAssertEqual(entry.morning, swimKey)
        XCTAssertEqual(entry.startAt, 1)
        XCTAssertEqual(entry.steps[entry.startAt].kind, .order)
        // Once Swimming is finished, the selection no longer holds anything back.
        var done = reopened.state
        XCTAssertTrue(AlarmScheduler.complete(&done, configID: swimKey.configID, morning: swimKey, now: at(6, 48), escaped: false))
        XCTAssertEqual(done.entry(at: at(6, 48))?.configID, train.id)
    }

    func testTheSelectionFollowsItsMorningIntoTheRestartedAttempt() {
        let c = firstTrain()
        var st = morning(c)
        st.settle(now: at(6, 44))
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(6, 51), escaped: false))
        st.selected = st.sessions[c.id]!.key(c.id)      // the check, opened
        st.settle(now: at(7, 2))
        XCTAssertEqual(st.selected, st.sessions[c.id]!.key(c.id))
        XCTAssertEqual(st.selected?.attempt, 1)
    }

    func testTheStopHoldResetsWhenAnotherMorningTakesTheStrip() {
        let (_, _, _, swimKey) = twoMornings()
        let trainKey = MorningKey(configID: UUID(), occurrence: at(6, 43), attempt: 0)
        var hold = FoilStopHold()
        hold.retarget(trainKey)
        hold.press(at: at(6, 50))
        XCTAssertEqual(hold.elapsed(at: at(6, 50, 12)), 12)
        // Swimming replaces First train mid-hold: nothing of the hold carries over.
        hold.retarget(swimKey)
        XCTAssertNil(hold.start)
        XCTAssertEqual(hold.elapsed(at: at(6, 50, 20)), 0)
        // A new hold binds to Swimming and, held through, stops Swimming.
        hold.press(at: at(6, 51))
        XCTAssertEqual(hold.heldFor, swimKey)
        XCTAssertEqual(hold.fire(), .some(swimKey))
        XCTAssertTrue(hold.stopped)
        // Spent on one morning, the strip is live again for the next one (never inert).
        hold.retarget(trainKey)
        XCTAssertFalse(hold.stopped)
        hold.press(at: at(6, 52))
        XCTAssertNotNil(hold.start)
        XCTAssertEqual(hold.heldFor, trainKey)
        // The same target again is not a change: an early lift resets only by lifting.
        hold.retarget(trainKey)
        XCTAssertNotNil(hold.start)
        hold.lift()
        XCTAssertNil(hold.start)
    }

    func testWithTwoMorningsOpenTheCreaseNamesTheOneItReturnsTo() {
        XCTAssertEqual(FoilCrease.title(label: "Swimming", kind: .order, check: false, several: true), "Swimming · Resume Tap in order")
        XCTAssertEqual(FoilCrease.title(label: "Swimming", kind: .order, check: false, several: false), "Missions unfinished · Resume Tap in order")
        XCTAssertEqual(FoilCrease.title(label: "First train", kind: .math, check: true, several: true), "First train · Answer the wake-up check")
    }

    // MARK: #8 History without the 60-second assumption

    private func record(_ marks: [WakeMark], outcome: WakeRecord.Outcome = .done) -> WakeRecord {
        var r = WakeRecord(configID: UUID(), label: "First train", missions: [MissionStep(kind: .math)], ringAt: at(6, 43),
                           startedAt: at(6, 44), doneAt: at(6, 55), backupsRung: 1, outcome: outcome)
        r.marks = marks
        return r
    }

    func testABackupFirstSeenAlertingAt064650RangByThenItsAppointmentStaysOpen() {
        let r = record([
            WakeMark(kind: .backup, at: at(6, 46), attempt: 0, ordinal: 1, observedAt: at(6, 46, 50), evidence: .alerting),
            WakeMark(kind: .finished, at: at(6, 55), attempt: 0),
        ])
        let map = FoilHistoryMap(r)
        let h = map.holes[0]
        XCTAssertTrue(h.known)
        XCTAssertFalse(h.delivered, "seen 50 s after the appointment: it rang by then, its onset is not known")
        XCTAssertEqual(h.at, 180, accuracy: 0.5, "the open appointment stays at 06:46")
        XCTAssertEqual(h.ordinal, 1)
        XCTAssertEqual(h.actionAt ?? -1, 230, accuracy: 0.5, "the observation at its own time")
        XCTAssertEqual(map.rang(attempt: 0), 1)
        // The observation is selectable on its own.
        XCTAssertTrue(map.picks(r.id).contains(.observation(r.id, attempt: 0, ordinal: 1)))
        XCTAssertTrue(map.picks(r.id).contains(.backup(r.id, attempt: 0, ordinal: 1)))
        XCTAssertEqual(FoilHistoryView.detail(r, .backup(r.id, attempt: 0, ordinal: 1)),
                       "Backup 1 for 06:46 · rang by 06:46:50 · when it began is unknown · 1 backup rang")
        XCTAssertEqual(FoilHistoryView.detail(r, .observation(r.id, attempt: 0, ordinal: 1)),
                       "Seen ringing 06:46:50 · backup 1 for 06:46 · 1 backup rang")
        // Even seen within a second it is still not a timed delivery.
        let prompt = FoilHistoryMap(record([WakeMark(kind: .backup, at: at(6, 46), attempt: 0, ordinal: 1, observedAt: at(6, 46, 1), evidence: .alerting)]))
        XCTAssertFalse(prompt.holes[0].delivered)
    }

    func testOnlyATimestampedDeliveryPunchesASolidPreciselyPlacedHole() {
        let r = record([
            WakeMark(kind: .backup, at: at(6, 46), attempt: 0, ordinal: 1, observedAt: at(6, 46, 50), evidence: .alerting,
                     deliveredAt: at(6, 46, 2)),
            WakeMark(kind: .backup, at: at(6, 49), attempt: 0, ordinal: 2, observedAt: at(6, 50), evidence: .stopped),
        ])
        let map = FoilHistoryMap(r)
        XCTAssertTrue(map.holes[0].delivered)
        XCTAssertEqual(map.holes[0].deliveredAt ?? -1, 182, accuracy: 0.5)
        XCTAssertFalse(map.holes[1].delivered)
        XCTAssertEqual(FoilHistoryView.detail(r, .backup(r.id, attempt: 0, ordinal: 1)), "Backup 1 for 06:46 rang 06:46:02 · 2 backups rang")
        XCTAssertEqual(FoilHistoryView.detail(r, .observation(r.id, attempt: 0, ordinal: 2)),
                       "Stopped from the alarm 06:50:00 · backup 2 for 06:49 · 2 backups rang")
    }

    func testAnInAppConfirmationEstablishesTheAnswerAndItsTimeNotTheChecksOnset() throws {
        let c = firstTrain()
        var st = morning(c)
        st.settle(now: at(6, 44))
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(6, 51), escaped: false))
        // The check at 06:59 is answered in Rise at 07:00:20.
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(7, 0, 20), escaped: false))
        let r = try XCTUnwrap(st.history.last)
        let rang = try XCTUnwrap(r.marks?.first { $0.kind == .checkRang })
        XCTAssertEqual(rang.at, at(6, 59), "the appointment")
        XCTAssertEqual(rang.observedAt, at(7, 0, 20), "rang by the answer")
        XCTAssertEqual(rang.evidence, .confirmed)
        XCTAssertNil(rang.deliveredAt)
        let map = FoilHistoryMap(r)
        let check = try XCTUnwrap(map.checks.first)
        XCTAssertNil(check.rang, "no onset is claimed")
        XCTAssertEqual(check.appointment ?? -1, 16 * 60, accuracy: 0.5)
        XCTAssertEqual(check.at, 17 * 60 + 20, accuracy: 0.5)
        XCTAssertEqual(FoilHistoryView.detail(r, .check(r.id, attempt: 0)), "I’m up 07:00:20 · check for 06:59 · both impressions kept")
    }

    func testAnEmergencyDuringTheCheckWindowEstablishesTheStopAndItsTime() throws {
        let c = firstTrain()
        var st = morning(c)
        st.settle(now: at(6, 44))
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(6, 51), escaped: false))
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(7, 0), escaped: true))
        let r = try XCTUnwrap(st.history.last)
        let rang = try XCTUnwrap(r.marks?.first { $0.kind == .checkRang })
        XCTAssertEqual(rang.observedAt, at(7, 0))
        XCTAssertEqual(rang.evidence, .emergency)
        XCTAssertNil(rang.deliveredAt)
        let map = FoilHistoryMap(r)
        XCTAssertEqual(map.emergency ?? -1, 17 * 60, accuracy: 0.5)
        XCTAssertEqual(map.stoppedCheck ?? -1, 16 * 60, accuracy: 0.5, "the check's appointment stays open")
        XCTAssertTrue(map.picks(r.id).contains(.emergency(r.id)))
        XCTAssertEqual(FoilHistoryView.detail(r, .emergency(r.id)), "Stopped after 17 min · 07:00 · check for 06:59 cancelled")
    }
}
