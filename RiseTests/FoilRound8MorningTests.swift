import XCTest
@testable import Rise

/// Review round 7, items 2, 3, 7 and 10, and the test-snapshot leak: a ring opens its own due
/// morning; a lapsed check hands over once to its own successor; the finale says what actually
/// happened when arming fails; Siri's Nap is the sheet's Nap; a sighting of the check is its own
/// mark on the pressure map; a finished test leaves nothing behind.
@MainActor
final class FoilRound8MorningTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }()
    /// December 2026: the 7th is a Monday, the 8th a Tuesday.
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

    // MARK: #2 The morning that actually rang

    /// Monday left unfinished and the app kept closed; Tuesday's 06:43 rings under the same alarm ID.
    private func mondayLeftOpen() -> (PersistedState, AlarmConfig, MorningKey) {
        let c = firstTrain(check: 0)
        var st = PersistedState()
        st.configs = [c]
        st.sessions[c.id] = WakePlanner.freshSession(for: c, after: at(1, 0, day: 7), calendar: cal)
        st.settle(now: at(6, 44, day: 7))
        let monday = st.sessions[c.id]!.key(c.id)
        XCTAssertEqual(monday.occurrence, at(6, 43, day: 7))
        return (st, c, monday)
    }

    func testTuesdaysRingOpensTuesdayAndKeepsMondaysUnfinishedMorningApart() throws {
        var (st, c, monday) = mondayLeftOpen()
        let key = try XCTUnwrap(st.resolveRing(alarm: c.id, configID: c.id, at: at(6, 43, 20, day: 8)))
        XCTAssertEqual(key.occurrence, at(6, 43, day: 8), "the due occurrence, not Monday's attempt")
        XCTAssertEqual(key.attempt, 0)
        let entry = try XCTUnwrap(st.entry(morning: key, at: at(6, 43, 30, day: 8)))
        XCTAssertEqual(entry.morning, key)
        XCTAssertEqual(entry.startAt, 0)
        // Monday is still open, on its own.
        XCTAssertNotNil(st.morning(monday, at: at(6, 44, day: 8)))
        XCTAssertNotEqual(monday, key)
        // A second press of Tuesday's Mission button opens the same Tuesday.
        XCTAssertEqual(st.resolveRing(alarm: c.id, configID: c.id, at: at(6, 45, day: 8)), key)
    }

    func testARingWhileTheAppKeptTuesdayPlannedUsesThatPlannedMorning() throws {
        var (st, c, monday) = mondayLeftOpen()
        // The app was opened on Monday evening: Monday moved aside, Tuesday planned.
        st.settle(now: at(20, 0, day: 7))
        st.reconcile(now: at(20, 0, day: 7))
        let planned = try XCTUnwrap(st.sessions[c.id])
        XCTAssertEqual(planned.occurrence, at(6, 43, day: 8))
        let key = try XCTUnwrap(st.resolveRing(alarm: c.id, configID: c.id, at: at(6, 43, 10, day: 8)))
        XCTAssertEqual(key, planned.key(c.id))
        XCTAssertNotNil(st.morning(monday, at: at(6, 44, day: 8)))
        XCTAssertEqual((st.unfinished[c.id] ?? []).filter { $0.occurrence == at(6, 43, day: 8) }.count, 0, "no duplicate Tuesday")
    }

    func testAFinishedOccurrenceIsNotReopenedByItsRing() throws {
        var (st, c, monday) = mondayLeftOpen()
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, morning: monday, now: at(6, 50, day: 7), escaped: false))
        XCTAssertNil(st.resolveRing(alarm: c.id, configID: c.id, at: at(6, 52, day: 7)))
    }

    func testALapsedCheckOpensMissionOneOfItsOwnRestartedAttemptOnce() throws {
        var (st, c, _) = finishedAt0651()
        let check = try XCTUnwrap(st.sessions[c.id]).key(c.id)
        XCTAssertEqual(AlarmScheduler.lapsedCheckRoute(check: check, state: st, now: at(7, 0)), .stay)
        st.settle(now: at(7, 2))
        let restarted = try XCTUnwrap(st.sessions[c.id]).key(c.id)
        XCTAssertEqual(restarted.attempt, check.attempt + 1)
        XCTAssertEqual(AlarmScheduler.lapsedCheckRoute(check: check, state: st, now: at(7, 2)), .open(restarted))
        // That morning finished meanwhile: the cover goes, nothing else opens.
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, morning: restarted, now: at(7, 4), escaped: false))
        XCTAssertEqual(AlarmScheduler.lapsedCheckRoute(check: check, state: st, now: at(7, 5)), .dismiss)
    }

    func testACheckWhoseSessionDisappearedNeverOpensAnotherMorningOfTheAlarm() throws {
        var (st, c, _) = finishedAt0651()
        let check = try XCTUnwrap(st.sessions[c.id]).key(c.id)
        // Its session gone (replaced), while an older morning of the same alarm is still open.
        st.sessions[c.id] = nil
        var monday = WakePlanner.freshSession(for: c, after: at(1, 0, day: 1), calendar: cal)!
        monday.held = c
        monday.origin = monday.occurrence
        st.unfinished[c.id] = [monday]
        XCTAssertNotNil(st.entry(configID: c.id, at: at(7, 5)), "looking it up by alarm ID would open the other morning")
        XCTAssertEqual(AlarmScheduler.lapsedCheckRoute(check: check, state: st, now: at(7, 5)), .dismiss)
    }

    // MARK: #3 An honest outcome when arming fails

    func testDeniedAlarmsSayPermissionAndOfferSettings() throws {
        var (st, c, _) = finishedAt0651()
        AlarmScheduler.noteArmingProblem(&st, .denied)
        XCTAssertEqual(st.finish?.checkLine, "Check at 06:59 not armed · alarms are off\nTouch here to open Settings")
        XCTAssertEqual(st.finish?.checkAction, .openSettings)
        // Allowed later: a sync's answer replaces the problem, at the original times.
        st.scheduledBackups[c.id] = WakePlanner.checkAppointments(st.sessions[c.id]!, configID: c.id, now: at(6, 53))
        AlarmScheduler.noteArming(&st, refused: [])
        XCTAssertEqual(st.finish?.checkLine, "Check at 06:59")
        XCTAssertNil(st.finish?.checkAction)
    }

    func testAnUnreadableStateIsReportedAsUnverified() {
        var (st, _, _) = finishedAt0651()
        AlarmScheduler.noteArmingProblem(&st, .unverified)
        XCTAssertEqual(st.finish?.checkLine, "Check at 06:59 · not confirmed by the phone\nTouch here to check again")
        XCTAssertEqual(st.finish?.checkAction, .armAgain)
        // Survives a relaunch.
        let decoded = try? JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(st))
        XCTAssertEqual(decoded?.finish?.armingProblem, .unverified)
    }

    func testAHeldCheckIsNeverDowngradedByALaterProblem() {
        var (st, c, _) = finishedAt0651()
        st.scheduledBackups[c.id] = WakePlanner.checkAppointments(st.sessions[c.id]!, configID: c.id, now: at(6, 52))
        AlarmScheduler.noteArming(&st, refused: [])
        AlarmScheduler.noteArmingProblem(&st, .unverified)
        XCTAssertEqual(st.finish?.checkLine, "Check at 06:59")
    }

    func testBothRefusedNamesBothTimesAndARetryAsksForTheSameTimes() {
        var (st, c, _) = finishedAt0651()
        let checkID = WakePlanner.checkID(configID: c.id), deadlineID = WakePlanner.deadlineID(configID: c.id)
        st.scheduledBackups[c.id] = [:]
        AlarmScheduler.noteArming(&st, refused: [checkID, deadlineID])
        XCTAssertEqual(st.finish?.checkLine, "Check 06:59 and missed-check 07:01 not armed\nTouch here to arm them again")
        XCTAssertEqual(st.finish?.checkAction, .armAgain)
        let retry = WakePlanner.checkAppointments(st.sessions[c.id]!, configID: c.id, now: at(6, 54))
        XCTAssertEqual(retry[checkID], at(6, 59))
        XCTAssertEqual(retry[deadlineID], at(7, 1))
        XCTAssertEqual(st.finish?.checkAt, at(6, 59))
        XCTAssertEqual(st.finish?.deadlineAt, at(7, 1))
    }

    func testEveryFailedCheckLineFitsTwoLines() {
        var (st, c, _) = finishedAt0651()
        let checkID = WakePlanner.checkID(configID: c.id), deadlineID = WakePlanner.deadlineID(configID: c.id)
        var lines: [String] = []
        for problem in [FinishReceipt.ArmingProblem.denied, .unverified] {
            var s = st; AlarmScheduler.noteArmingProblem(&s, problem); lines.append(s.finish!.checkLine!)
        }
        for refused in [[checkID], [deadlineID], [checkID, deadlineID]] {
            var s = st
            s.scheduledBackups[c.id] = [:]
            AlarmScheduler.noteArming(&s, refused: Set(refused))
            lines.append(s.finish!.checkLine!)
        }
        for line in lines {
            let parts = line.split(separator: "\n")
            XCTAssertEqual(parts.count, 2, line)
            XCTAssertTrue(parts.allSatisfy { $0.count <= 46 }, line)
            XCTAssertFalse(line.contains("Rise"), line)
        }
        st.finish = nil
    }

    // MARK: #7 Siri's Nap is the sheet's Nap

    func testANapAt062347RingsAt064300NamedNapWithNapDefaults() {
        var template = firstTrain()
        template.missions = [MissionStep(kind: .scan), MissionStep(kind: .walk)]
        let nap = FoilDefaults.nap(minutes: 20, now: at(6, 23, 47), calendar: cal)
        XCTAssertEqual(nap.oneShotDate, at(6, 43, 0))
        XCTAssertEqual(nap.label, "Nap")
        XCTAssertEqual(nap.missions.map(\.kind), [.none], "the Nap's own Hold, never another alarm's missions")
        XCTAssertEqual(nap.backupCount, 1)
        XCTAssertEqual(nap.backupIntervalMinutes, 3)
        XCTAssertEqual(nap.wakeCheckMinutes, 0)
        // Siri offers only the sheet's range.
        XCTAssertTrue(QuickLength.allCases.allSatisfy { FoilDefaults.napRange.contains($0.rawValue) })
    }

    func testTheAppIsNamedMeetMeHereWhereverItIsNamed() {
        XCTAssertFalse(QuickAlarmIntent.notAllowed.contains("Rise"))
        XCTAssertTrue(QuickAlarmIntent.notAllowed.contains("Meet Me Here"))
        XCTAssertTrue(QuickAlarmIntent.notAllowed.contains("Settings"), "an action the person can take, inside the app or not")
        // The coverage engraving is read inside the app: it names what touching it does there.
        let c = firstTrain(check: 0)
        var st = PersistedState()
        st.configs = [c]
        st.sessions[c.id] = WakePlanner.freshSession(for: c, after: at(1, 0), calendar: cal)
        let line = FoilText.coverage(st.sessions[c.id], now: at(1, 0)) ?? ""
        XCTAssertFalse(line.contains("Rise"), line)
        XCTAssertTrue(FoilText.asksToArm(line), line)
        XCTAssertFalse(FoilSheet.sealLine(c, mainArmed: false, session: st.sessions[c.id], now: at(1, 0)).contains("Rise"))
    }

    // MARK: #10 A seen check is its own mark on the pressure map

    func testASightingThenAnEmergencyShowsTheOpenAppointmentTheSightingAndTheCut() throws {
        var (st, c, _) = finishedAt0651()
        let checkID = WakePlanner.checkID(configID: c.id)
        st.scheduledBackups[c.id, default: [:]][checkID] = at(6, 59)
        AlarmScheduler.noteRing(&st, alarmID: checkID, at: at(6, 59, 50), evidence: .alerting)
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(7, 0, 30), escaped: true))
        let r = try XCTUnwrap(st.history.last)
        let map = FoilHistoryMap(r)
        func off(_ d: Date) -> TimeInterval { d.timeIntervalSince(r.ringAt) }
        XCTAssertEqual(map.stoppedCheck, off(at(6, 59)), "the 06:59 appointment, open")
        let seen = try XCTUnwrap(map.checkSightings.first, "the emergency does not hide the sighting")
        XCTAssertEqual(seen.at, off(at(6, 59, 50)), accuracy: 0.5)
        XCTAssertEqual(seen.appointment, off(at(6, 59)), accuracy: 0.5)
        XCTAssertEqual(map.emergency ?? -1, off(at(7, 0, 30)), accuracy: 0.5)
        XCTAssertTrue(map.picks(r.id).contains(.checkObservation(r.id, attempt: 0)), "selectable")
        XCTAssertEqual(FoilHistoryView.detail(r, .checkObservation(r.id, attempt: 0)), "Seen ringing 06:59:50 · check for 06:59")
        XCTAssertFalse(FoilHistoryView.detail(r, .emergency(r.id)).contains("06:59:50"), "the stop says only the stop")
    }

    func testAnAnsweredCheckKeepsItsSightingOutOfTheOutcomeText() throws {
        var (st, c, _) = finishedAt0651()
        let checkID = WakePlanner.checkID(configID: c.id)
        st.scheduledBackups[c.id, default: [:]][checkID] = at(6, 59)
        AlarmScheduler.noteRing(&st, alarmID: checkID, at: at(6, 59, 50), evidence: .alerting)
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(7, 0, 20), escaped: false))
        let r = try XCTUnwrap(st.history.last)
        XCTAssertFalse(FoilHistoryView.detail(r, .check(r.id, attempt: 0)).contains("06:59:50"))
        XCTAssertEqual(FoilHistoryMap(r).checkSightings.count, 1)
    }

    func testWithNoSightingOnlyTheAppointmentAndItsOutcomeAreDrawn() throws {
        var (st, c, _) = finishedAt0651()
        XCTAssertTrue(AlarmScheduler.complete(&st, configID: c.id, now: at(7, 0, 30), escaped: true))
        let r = try XCTUnwrap(st.history.last)
        let map = FoilHistoryMap(r)
        XCTAssertTrue(map.checkSightings.isEmpty)
        XCTAssertFalse(map.picks(r.id).contains(.checkObservation(r.id, attempt: 0)))
        XCTAssertNotNil(map.stoppedCheck)
        XCTAssertNotNil(map.emergency)
    }

    // MARK: The test snapshot leak

    private func suite() -> UserDefaults { UserDefaults(suiteName: "FoilRound8-\(UUID().uuidString)")! }

    private func snapshotWithPhoto(_ d: UserDefaults) -> (UUID, String) {
        var c = firstTrain()
        c.missions = [MissionStep(kind: .photo)]
        c.missions[0].photoID = "orig"
        let id = UUID()
        FoilTestChain.saveSnapshot(c, id: id, defaults: d, copy: { "copy-of-\($0)" })
        XCTAssertNotNil(FoilTestChain.snapshot(id: id, defaults: d))
        return (id, "copy-of-orig")
    }

    func testAFinishedTestKeepsItsSnapshotUntilItsFinaleClosesThenDeletesItAndItsPhotoCopies() {
        let d = suite()
        let (id, copy) = snapshotWithPhoto(d)
        var deleted: [String] = []
        FoilTestChain.finished(id, onScreen: id, defaults: d, delete: { deleted.append($0) })
        XCTAssertNotNil(FoilTestChain.snapshot(id: id, defaults: d), "the finale still reads it")
        XCTAssertTrue(deleted.isEmpty)
        FoilTestChain.closed(id, defaults: d, delete: { deleted.append($0) })
        XCTAssertNil(FoilTestChain.snapshot(id: id, defaults: d))
        XCTAssertEqual(deleted, [copy])
        XCTAssertFalse(FoilTestChain.isFinished(id, defaults: d))
    }

    func testAFinishedTestWithNothingOnScreenIsDeletedImmediately() {
        let d = suite()
        let (id, copy) = snapshotWithPhoto(d)
        var deleted: [String] = []
        FoilTestChain.finished(id, onScreen: nil, defaults: d, delete: { deleted.append($0) })
        XCTAssertNil(FoilTestChain.snapshot(id: id, defaults: d))
        XCTAssertEqual(deleted, [copy])
    }

    func testATestClosedBeforeItIsFinishedKeepsItsSnapshotForItsAlarm() {
        let d = suite()
        let (id, _) = snapshotWithPhoto(d)
        var deleted: [String] = []
        FoilTestChain.closed(id, defaults: d, delete: { deleted.append($0) })
        XCTAssertNotNil(FoilTestChain.snapshot(id: id, defaults: d), "its alarm can reopen the same chain")
        XCTAssertTrue(deleted.isEmpty)
    }

    func testAFinaleKilledBeforeItClosedIsCleanedUpAtTheNextLaunch() {
        let d = suite()
        let (id, copy) = snapshotWithPhoto(d)
        let (kept, _) = snapshotWithPhoto(d)
        var deleted: [String] = []
        FoilTestChain.finished(id, onScreen: id, defaults: d, delete: { deleted.append($0) })
        FoilTestChain.releaseFinished(defaults: d, delete: { deleted.append($0) })
        XCTAssertNil(FoilTestChain.snapshot(id: id, defaults: d))
        XCTAssertEqual(deleted, [copy])
        XCTAssertNotNil(FoilTestChain.snapshot(id: kept, defaults: d), "an unfinished test is not touched")
    }

    func testClosingAFinishedTestsScreenThroughTheStoreDeletesItsSnapshot() {
        let d = UserDefaults.standard
        let (id, _) = snapshotWithPhoto(d)
        let store = AlarmStore(defaults: suite())
        store.pendingMission = PendingMission(configID: nil, steps: [MissionStep(kind: .math)], testID: id)
        FoilTestChain.finished(id, onScreen: store.pendingMission?.testID, defaults: d, delete: { _ in })
        XCTAssertNotNil(FoilTestChain.snapshot(id: id, defaults: d))
        store.pendingMission = nil
        XCTAssertNil(FoilTestChain.snapshot(id: id, defaults: d), "the finale closed")
    }
}
