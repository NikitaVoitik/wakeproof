import XCTest
@testable import Rise

/// Review round 10, item 1: both system buttons are bound to their own morning before they silence
/// or record anything. Monday's late press, delivered while Tuesday's check rings under the same
/// alarm ID, leaves Tuesday's alarm, history and screen alone. Driven through the intents' own path
/// (`StartMissionIntent` / `StopAlarmIntent` → `AlarmScheduler.systemAction`) and the foreground
/// entry the press brings about.
@MainActor
final class FoilRound11SystemActionTests: XCTestCase {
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
        st.scheduledBackups[c.id] = WakePlanner.checkAppointments(st.sessions[c.id]!, configID: c.id, now: at(6, 52, day: day))
        return st.sessions[c.id]!.key(c.id)
    }

    /// Monday's check lapsed into Monday's attempt 1, which was then stopped (Monday has ended);
    /// Tuesday finished at 06:51 and its check is ringing at 07:00 under the same alarm ID.
    private func tuesdayCheckRinging(_ c: AlarmConfig) -> (PersistedState, monday: MorningKey, mondayDeadline: Date, tuesday: MorningKey) {
        var st = PersistedState()
        st.configs = [c]
        let monday = finishMorning(&st, c, day: 7)
        let mondayDeadline = st.scheduledBackups[c.id]![WakePlanner.deadlineID(configID: c.id)]!
        st.settle(now: at(7, 2, day: 7))
        let restart = st.sessions[c.id]!.key(c.id)
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, morning: restart, now: at(7, 4, day: 7), escaped: true))
        let tuesday = finishMorning(&st, c, day: 8)
        XCTAssertTrue(st.sessions[c.id]!.acceptsConfirmation(at: at(7, 0, day: 8)), "Tuesday's check is ringing")
        return (st, monday, mondayDeadline, tuesday)
    }

    /// The buttons exactly as `submit` arms Monday's check (its morning and fixed appointment).
    private func mondaysCheckButtons(_ c: AlarmConfig, _ monday: MorningKey) -> (StopAlarmIntent, StartMissionIntent) {
        let id = WakePlanner.checkID(configID: c.id).uuidString
        let appt = AlarmScheduler.appointment(.fixed(monday.occurrence))
        return (StopAlarmIntent(alarmID: id, configID: c.id.uuidString, morning: monday.token, appointment: appt),
                StartMissionIntent(alarmID: id, configID: c.id.uuidString, morning: monday.token, appointment: appt))
    }

    private func tuesdayCheck(_ st: PersistedState, _ key: MorningKey) -> WakeSession { st.session(key)! }

    // MARK: Tuesday actively ringing

    func testMondaysLateIAmUpLeavesTuesdaysRingingCheckAndItsHistoryAlone() {
        let c = firstTrain()
        var (st, monday, _, tuesday) = tuesdayCheckRinging(c)
        let history = st.history
        let (_, mission) = mondaysCheckButtons(c, monday)
        let fx = AlarmScheduler.systemAction(mission.systemAction, state: &st, now: at(7, 0, day: 8))
        XCTAssertNil(fx.stop, "Monday's press must not silence Tuesday's check")
        XCTAssertNil(tuesdayCheck(st, tuesday).checkObservedAt, "no ring recorded against Tuesday's check")
        XCTAssertNil(tuesdayCheck(st, tuesday).checkEvidence, "no .opened against Tuesday's check")
        XCTAssertEqual(st.history, history, "Tuesday's history is untouched")
        XCTAssertNotEqual(fx.route, .open(configID: c.id, morning: tuesday), "Tuesday's check is not presented")
        XCTAssertTrue(fx.holdScreen, "the press opens nothing, so its foreground entry holds the screen")

        // Tuesday's own press, armed for Tuesday, still silences and records Tuesday.
        let tid = WakePlanner.checkID(configID: c.id).uuidString
        let own = StartMissionIntent(alarmID: tid, configID: c.id.uuidString, morning: tuesday.token,
                                     appointment: AlarmScheduler.appointment(.fixed(tuesday.occurrence)))
        let ownFx = AlarmScheduler.systemAction(own.systemAction, state: &st, now: at(7, 0, 5, day: 8))
        XCTAssertEqual(ownFx.stop, WakePlanner.checkID(configID: c.id))
        XCTAssertEqual(tuesdayCheck(st, tuesday).checkEvidence, .opened)
        XCTAssertEqual(ownFx.route, .open(configID: c.id, morning: tuesday))
    }

    func testMondaysLateStopLeavesTuesdaysRingingCheckAlone() {
        let c = firstTrain()
        var (st, monday, _, tuesday) = tuesdayCheckRinging(c)
        let (stop, _) = mondaysCheckButtons(c, monday)
        let fx = AlarmScheduler.systemAction(stop.systemAction, state: &st, now: at(7, 0, day: 8))
        XCTAssertNil(fx.stop, "Monday's Stop must not silence Tuesday's check")
        XCTAssertNil(tuesdayCheck(st, tuesday).checkObservedAt, "no .stopped against Tuesday's check")
        XCTAssertEqual(fx.route, .none)
    }

    func testMondaysLateDeadlinePressLeavesTuesdaysDeadlineAlone() {
        let c = firstTrain()
        var (st, monday, mondayDeadline, tuesday) = tuesdayCheckRinging(c)
        let id = WakePlanner.deadlineID(configID: c.id)
        let press = StartMissionIntent(alarmID: id.uuidString, configID: c.id.uuidString, morning: monday.token,
                                       appointment: AlarmScheduler.appointment(.fixed(mondayDeadline)))
        let fx = AlarmScheduler.systemAction(press.systemAction, state: &st, now: at(7, 0, 30, day: 8))
        XCTAssertNil(fx.stop, "Tuesday's deadline (same ID) keeps its appointment")
        XCTAssertNil(tuesdayCheck(st, tuesday).checkObservedAt)
        if case .open = fx.route { XCTFail("Monday has ended: nothing opens") }
        XCTAssertTrue(fx.holdScreen)
    }

    // MARK: Rise coming forward from the week

    func testRiseComingForwardOnMondaysLatePressDoesNotPresentTuesday() {
        let c = firstTrain()
        var (st, monday, _, _) = tuesdayCheckRinging(c)
        let (_, mission) = mondaysCheckButtons(c, monday)
        let now = at(7, 0, day: 8)
        let fx = AlarmScheduler.systemAction(mission.systemAction, state: &st, now: now)
        // The press brings Rise forward from the week (nothing on screen).
        let entry = st.entry(at: now)
        XCTAssertNotNil(entry, "ordinary entry would resume Tuesday's ringing check")
        let action = AlarmScheduler.foregroundAction(current: nil, entry: entry, state: st, now: now)
        let hold = fx.holdScreen ? now.addingTimeInterval(AlarmScheduler.lateActionWindow) : nil
        XCTAssertEqual(AlarmScheduler.foregroundEntry(action, hold: hold, now: now.addingTimeInterval(0.4)), .keep,
                       "the foreground entry the late press caused presents nothing")
        // Ordinary app entry afterwards still resumes the open morning.
        XCTAssertEqual(AlarmScheduler.foregroundEntry(action, hold: hold, now: now.addingTimeInterval(10)), action)
    }

    func testAPressLandingAfterItsForegroundEntryShowedTuesdayPutsTheWeekBack() {
        let c = firstTrain()
        var (st, monday, _, _) = tuesdayCheckRinging(c)
        let now = at(7, 0, day: 8)
        // Rise came forward first and foreground entry put Tuesday's check up over the week...
        let shown = st.entry(at: now)
        let last = AlarmScheduler.ForegroundEntry(at: now, before: nil, shown: shown)
        // ...then Monday's late press is performed.
        let (_, mission) = mondaysCheckButtons(c, monday)
        let fx = AlarmScheduler.systemAction(mission.systemAction, state: &st, now: now.addingTimeInterval(0.3))
        let screen = AlarmScheduler.lateActionScreen(fx, current: shown, last: last, now: now.addingTimeInterval(0.3))
        XCTAssertEqual(screen, .some(nil), "the week goes back on screen")
    }
}
