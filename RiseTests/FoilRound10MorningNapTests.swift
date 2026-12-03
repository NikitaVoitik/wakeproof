import XCTest
@testable import Rise

/// Review round 9, items 1 and 7: a wake-up check's system actions (its alert and its deadline)
/// carry the morning that armed them, so a delayed Monday action never opens Tuesday's check or
/// restarted attempt; and Siri's Nap tells a refusal from an unconfirmed result, with the retry
/// for the Nap's main alarm on its ridge.
@MainActor
final class FoilRound10MorningNapTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }()
    /// December 2026: the 7th is a Monday, the 8th a Tuesday.
    private func at(_ h: Int, _ m: Int, _ s: Int = 0, day: Int = 7) -> Date {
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

    /// A morning rung at 06:43 on `day`, finished at 06:51: its check rings 06:59, deadline 07:01.
    private func finishMorning(_ st: inout PersistedState, _ c: AlarmConfig, day: Int) -> MorningKey {
        st.sessions[c.id] = WakePlanner.freshSession(for: c, after: at(1, 0, day: day), calendar: cal)
        st.settle(now: at(6, 44, day: day))
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(6, 51, day: day), escaped: false))
        XCTAssertEqual(st.sessions[c.id]?.phase, .check)
        st.scheduledBackups[c.id] = WakePlanner.checkAppointments(st.sessions[c.id]!, configID: c.id, now: at(6, 52, day: day))
        return st.sessions[c.id]!.key(c.id)
    }

    /// Monday's check lapsed into Monday's attempt 1, which was then stopped (Monday has ended).
    private func mondayEnded(_ c: AlarmConfig) -> (PersistedState, MorningKey) {
        var st = PersistedState()
        st.configs = [c]
        let mondayCheck = finishMorning(&st, c, day: 7)
        st.settle(now: at(7, 2, day: 7))
        let restart = st.sessions[c.id]!.key(c.id)
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, morning: restart, now: at(7, 4, day: 7), escaped: true))
        return (st, mondayCheck)
    }

    private var deadline: (AlarmConfig) -> UUID { { WakePlanner.deadlineID(configID: $0.id) } }
    private var checkAlarm: (AlarmConfig) -> UUID { { WakePlanner.checkID(configID: $0.id) } }

    // MARK: #1 A system check stays attached to its own morning

    /// Monday's deadline action, delivered on Tuesday while Tuesday's restarted attempt is open, with
    /// no identity of its own (the shared alarm ID only): it opens nothing, never Tuesday's attempt.
    func testAnUnidentifiedDelayedDeadlineActionNeverOpensTuesdaysRestartedAttempt() {
        let c = firstTrain()
        var (st, _) = mondayEnded(c)
        _ = finishMorning(&st, c, day: 8)
        st.settle(now: at(7, 2, day: 8))
        XCTAssertEqual(st.sessions[c.id]?.attempt, 1, "Tuesday restarted")
        XCTAssertNil(st.resolveRing(alarm: deadline(c), configID: c.id, at: at(7, 5, day: 8)))
    }

    /// Monday's check action delivered while Tuesday's check is ringing: without its own identity it
    /// never opens Tuesday's check.
    func testAnUnidentifiedDelayedCheckActionNeverOpensTuesdaysCheck() {
        let c = firstTrain()
        var (st, _) = mondayEnded(c)
        _ = finishMorning(&st, c, day: 8)
        XCTAssertTrue(st.sessions[c.id]!.acceptsConfirmation(at: at(7, 0, day: 8)), "Tuesday's check is ringing")
        XCTAssertNil(st.resolveRing(alarm: checkAlarm(c), configID: c.id, at: at(7, 0, day: 8)))
    }

    /// With Monday's identity, Monday's late actions dismiss (Monday ended), whatever Tuesday is doing.
    func testMondaysIdentifiedActionsDismissOnTuesday() {
        let c = firstTrain()
        var (st, mondayCheck) = mondayEnded(c)
        let tuesdayCheck = finishMorning(&st, c, day: 8)
        XCTAssertNil(st.resolveRing(alarm: checkAlarm(c), configID: c.id, armedFor: mondayCheck, at: at(7, 0, day: 8)))
        XCTAssertEqual(st.resolveRing(alarm: checkAlarm(c), configID: c.id, armedFor: tuesdayCheck, at: at(7, 0, day: 8)), tuesdayCheck,
                       "Tuesday's own check action opens Tuesday's check")
        st.settle(now: at(7, 2, day: 8))
        XCTAssertNil(st.resolveRing(alarm: deadline(c), configID: c.id, armedFor: mondayCheck, at: at(7, 5, day: 8)))
    }

    /// The deadline opens its own check's restarted attempt, at mission one, once: a second delivery
    /// (or the check's own late alert) opens nothing more.
    func testTheDeadlineOpensItsOwnSuccessorOnce() throws {
        let c = firstTrain()
        var st = PersistedState()
        st.configs = [c]
        let check = finishMorning(&st, c, day: 7)
        let key = try XCTUnwrap(st.resolveRing(alarm: deadline(c), configID: c.id, armedFor: check, at: at(7, 1, 10)))
        XCTAssertEqual(key, MorningKey(configID: c.id, occurrence: at(7, 1), attempt: 1))
        XCTAssertEqual(st.entry(morning: key, at: at(7, 1, 20))?.startAt, 0)
        XCTAssertNil(st.resolveRing(alarm: deadline(c), configID: c.id, armedFor: check, at: at(7, 1, 40)))
        XCTAssertNil(st.resolveRing(alarm: checkAlarm(c), configID: c.id, armedFor: check, at: at(7, 2)))
        let decoded = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(st))
        XCTAssertEqual(decoded.handovers.last?.actionOpened, true, "kept through relaunch")
    }

    /// The identity rides the action as text and comes back as the same instant (a check's
    /// occurrence carries the finish's fractional seconds).
    func testTheActionsMorningTokenRoundTripsExactly() throws {
        let c = firstTrain()
        let key = MorningKey(configID: c.id, occurrence: Date(timeIntervalSinceReferenceDate: 786_789_123.456_789_1), attempt: 2)
        XCTAssertEqual(MorningKey(configID: c.id, token: key.token), key)
        XCTAssertNil(MorningKey(configID: c.id, token: ""))
        XCTAssertEqual(StartMissionIntent(alarmID: "a", configID: c.id.uuidString, morning: key.token).morning, key.token)
    }

    // MARK: #7 Siri's Nap: refused or unconfirmed, and a retry on its ridge

    /// Nothing recorded as a refusal (AlarmKit couldn't be read): Siri never reports one.
    func testAnUnconfirmedNapIsNotCalledARefusal() {
        let nap = FoilDefaults.nap(minutes: 20, now: at(6, 23, 47), calendar: cal)
        var st = PersistedState()
        st.configs = [nap]
        let said = AlarmScheduler.napDialog(nap, state: st)
        XCTAssertFalse(said.contains("Nap set"), said)
        XCTAssertFalse(said.contains("isn't armed"), said)
        XCTAssertFalse(said.contains("refused"), said)
        XCTAssertFalse(said.contains("didn't accept"), said)
        XCTAssertTrue(said.contains("didn't confirm"), said)
    }

    func testARefusedNapSaysSoAndNamesTheRidgesRetry() {
        let nap = FoilDefaults.nap(minutes: 20, now: at(6, 23, 47), calendar: cal)
        var st = PersistedState()
        st.configs = [nap]
        st.mainArming[nap.id] = .refused
        let said = AlarmScheduler.napDialog(nap, state: st)
        XCTAssertTrue(said.contains("refused"), said)
        XCTAssertTrue(said.contains("ridge"), said)
        XCTAssertTrue(said.contains(FoilText.armAgain), said)
    }

    func testAnUnreadablePhoneMarksMainsUnconfirmedNeverRefused() {
        let nap = FoilDefaults.nap(minutes: 20, now: at(6, 23, 47), calendar: cal)
        let held = firstTrain()
        var st = PersistedState()
        st.configs = [nap, held]
        st.scheduledMain[held.id] = held.mainSignature
        AlarmScheduler.noteMainUnverified(&st, now: at(6, 24))
        XCTAssertEqual(st.mainArming[nap.id], .unverified)
        XCTAssertNil(st.mainArming[held.id], "a held main ring stays held")
    }

    /// The Nap's backup took, its main ring didn't: the ridge offers the main ring's retry (an
    /// actionable line), not the backups' full coverage.
    func testTheNapsRidgeOffersTheMainRetryEvenWhenItsBackupIsArmed() throws {
        let now = at(6, 24)
        let nap = FoilDefaults.nap(minutes: 20, now: at(6, 23, 47), calendar: cal)
        var st = PersistedState()
        st.configs = [nap]
        XCTAssertNil(FoilText.mainLine(nap, state: st, now: now), "never asked: nothing to say")
        st.mainArming[nap.id] = .refused
        let refused = try XCTUnwrap(FoilText.mainLine(nap, state: st, now: now))
        XCTAssertTrue(FoilText.asksToArm(refused), refused)
        XCTAssertTrue(refused.contains(nap.timeText), refused)
        st.mainArming[nap.id] = .unverified
        let unconfirmed = try XCTUnwrap(FoilText.mainLine(nap, state: st, now: now))
        XCTAssertTrue(FoilText.asksToArm(unconfirmed), unconfirmed)
        XCTAssertTrue(unconfirmed.contains(FoilText.checkAgain), unconfirmed)
        st.scheduledMain[nap.id] = nap.mainSignature
        XCTAssertNil(FoilText.mainLine(nap, state: st, now: now), "held: no retry")
        let decoded = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(st))
        XCTAssertEqual(decoded.mainArming[nap.id], .unverified)
    }
}
