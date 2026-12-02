import XCTest
@testable import Rise

final class FoilModelTests: XCTestCase {
    // MARK: Touch print storage

    func testTouchPrintKeepsOnlyTheFinalWindowAndRetimes() {
        let raw = (0..<100).map { i in
            TouchPrint.Sample(x: 0.5 - Double(i) * 0.001, y: 0.4, radius: 20 + Double(i % 3), t: Double(i) * 0.01)
        }
        let print = TouchPrint(samples: raw)
        XCTAssertEqual(print.samples.first?.t, 0)
        XCTAssertLessThanOrEqual(print.duration, TouchPrint.window + 1e-9)
        XCTAssertGreaterThan(print.duration, TouchPrint.window - 0.02)
        XCTAssertLessThanOrEqual(print.samples.count, TouchPrint.maxSamples)
        // The leftward skid survives.
        XCTAssertLessThan(print.skid.dx, 0)
        XCTAssertEqual(print.samples.last?.x ?? 0, 0.401, accuracy: 1e-9)
    }

    func testTouchPrintClampsAndInterpolates() {
        let print = TouchPrint(samples: [
            .init(x: -0.2, y: 0.5, radius: 0, t: 10),
            .init(x: 0.6, y: 0.5, radius: 30, t: 10.2),
        ])
        XCTAssertEqual(print.samples[0].x, 0)
        XCTAssertEqual(print.samples[0].radius, 1)
        let mid = try! XCTUnwrap(print.sample(at: 0.1))
        XCTAssertEqual(mid.x, 0.3, accuracy: 1e-9)
        XCTAssertEqual(mid.radius, 15.5, accuracy: 1e-9)
        XCTAssertEqual(print.sample(at: 5)?.x, 0.6)
    }

    func testTouchPrintRoundTripsInConfigAndOldConfigsDecode() throws {
        var c = AlarmConfig()
        c.touchPrint = TouchPrint(samples: [.init(x: 0.4, y: 0.4, radius: 21, t: 0), .init(x: 0.38, y: 0.41, radius: 18, t: 0.3)])
        let back = try JSONDecoder().decode(AlarmConfig.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.touchPrint, c.touchPrint)
        XCTAssertEqual(back.mainSignature, c.mainSignature, "the print must not reschedule the alarm")

        let old = #"{"id":"\#(UUID().uuidString)","hour":6,"minute":43,"weekdays":[2],"missions":[{"kind":"walk"}]}"#
        let decoded = try JSONDecoder().decode(AlarmConfig.self, from: Data(old.utf8))
        XCTAssertNil(decoded.touchPrint)
        XCTAssertNil(decoded.missions[0].steps)
    }

    // MARK: Mission parameters

    func testMissionParametersRoundTripAndDefault() throws {
        var walk = MissionStep(kind: .walk, difficulty: .normal)
        XCTAssertEqual(FoilSpec.walkSteps(walk), 25)
        walk.steps = 37
        XCTAssertEqual(FoilSpec.walkSteps(walk), 37)
        walk.steps = 9999
        XCTAssertEqual(FoilSpec.walkSteps(walk), FoilSpec.walkRange.upperBound)

        var typing = MissionStep(kind: .typing, difficulty: .hard)
        XCTAssertEqual(FoilSpec.phrase(typing), FoilSpec.defaultPhrase)
        typing.phrase = "First train, 06:58!"
        var photo = MissionStep(kind: .photo)
        photo.photoID = "abc"
        let steps = [walk, typing, photo]
        let back = try JSONDecoder().decode([MissionStep].self, from: JSONEncoder().encode(steps))
        XCTAssertEqual(back, steps)
    }

    func testDifficultyValuesMatchTheDesign() {
        XCTAssertEqual(Difficulty.allCases.map(FoilSpec.shakeCycles), [3, 6, 10])
        XCTAssertEqual(Difficulty.allCases.map(FoilSpec.memoryTiles), [3, 5, 7])
        XCTAssertEqual(Difficulty.allCases.map(FoilSpec.walkPreset), [10, 25, 50])
        XCTAssertEqual(Difficulty.allCases.map(FoilSpec.orderCount), [5, 8, 12])
        XCTAssertEqual(Difficulty.allCases.map(FoilSpec.scanHold), [0.3, 0.8, 1.5])
        XCTAssertEqual(Difficulty.allCases.map(FoilSpec.holdSeconds), [3, 6, 10])
        XCTAssertEqual(Difficulty.allCases.map(FoilStop.title), ["Easy", "Medium", "Hard"])
    }

    func testMathDifficulties() {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let e = FoilEquation.random(.easy, using: &g)
            XCTAssertTrue(e.text.contains("+"))
            XCTAssertLessThanOrEqual(e.answer, 18)
            let h = FoilEquation.random(.hard, using: &g)
            XCTAssertTrue(h.text.contains("×"))
            XCTAssertGreaterThanOrEqual(h.answer, 0)
        }
    }

    func testTypingRules() {
        let target = "First train, 06:58!"
        XCTAssertTrue(FoilTyping.isComplete("first train 0658", target: target, difficulty: .easy))
        XCTAssertFalse(FoilTyping.isComplete("first train 0658", target: target, difficulty: .normal))
        XCTAssertTrue(FoilTyping.isComplete("first train, 06:58!", target: target, difficulty: .normal))
        XCTAssertFalse(FoilTyping.isComplete("first train, 06:58!", target: target, difficulty: .hard))
        XCTAssertTrue(FoilTyping.isComplete(target, target: target, difficulty: .hard))
        XCTAssertEqual(FoilTyping.matched("firs", target: target, difficulty: .hard), 0)
        XCTAssertEqual(FoilTyping.matched("Firs", target: target, difficulty: .hard), 4)
    }

    // MARK: Backup accordion

    func testAccordionFromTheDesignExample() {
        // 06:43, three-minute interval, three backups: 06:46, 06:49, 06:52.
        let interval = FoilAccordion.interval(forDistance: FoilAccordion.distance(forInterval: 3))
        XCTAssertEqual(interval, 3)
        let count = FoilAccordion.count(forTravel: FoilAccordion.travel(for: .fixed(3)))
        XCTAssertEqual(count, .fixed(3))
        XCTAssertEqual(FoilAccordion.impressions(hour: 6, minute: 43, interval: 3, count: count), [406, 409, 412])
        XCTAssertEqual(FoilAccordion.label(interval: 3, count: count), "3 backups · every 3 min")
    }

    func testAccordionLimitsAndDetent() {
        XCTAssertNil(FoilAccordion.interval(forDistance: 5), "tucked back: no backups")
        XCTAssertEqual(FoilAccordion.interval(forDistance: 10_000), 5)
        XCTAssertEqual(FoilAccordion.count(forTravel: -40), .fixed(1))
        XCTAssertEqual(FoilAccordion.count(forTravel: FoilAccordion.travel(for: .fixed(20)) + 10), .fixed(20))
        XCTAssertEqual(FoilAccordion.count(forTravel: FoilAccordion.travel(for: .untilDone)), .untilDone)
        XCTAssertEqual(FoilAccordion.impressions(hour: 23, minute: 58, interval: 2, count: .fixed(2)), [0, 2], "wraps past midnight")
        XCTAssertEqual(FoilAccordion.impressions(hour: 6, minute: 0, interval: 1, count: .untilDone, limit: 4).count, 4)
    }

    func testAccordionAppliesToConfig() {
        var c = AlarmConfig()
        FoilAccordion.apply(interval: 3, count: .fixed(3), to: &c)
        XCTAssertFalse(c.backupsUntilDone)
        XCTAssertEqual(c.backupCount, 3)
        XCTAssertEqual(c.backupIntervalMinutes, 3)
        XCTAssertEqual(FoilAccordion.state(of: c).count, .fixed(3))
        FoilAccordion.apply(interval: 2, count: .untilDone, to: &c)
        XCTAssertTrue(c.backupsUntilDone)
        XCTAssertNil(WakePlanner.backupCount(for: c))
        FoilAccordion.apply(interval: nil, count: .fixed(5), to: &c)
        XCTAssertFalse(c.hasBackups)
        XCTAssertNil(FoilAccordion.state(of: c).interval)
    }

    func testWakeCheckFold() {
        XCTAssertEqual(FoilWakeCheck.minutes(forDistance: 0), 0)
        XCTAssertEqual(FoilWakeCheck.minutes(forDistance: FoilWakeCheck.distance(forMinutes: 8)), 8)
        XCTAssertEqual(FoilWakeCheck.minutes(forDistance: 10_000), 30)
        XCTAssertEqual(FoilWakeCheck.minutes(forDistance: FoilWakeCheck.pointsPerMinute * 2.6), 3)
        XCTAssertEqual(FoilWakeCheck.label(8), "8 min after you finish · 2 min to answer")
    }

    // MARK: Defaults, nap, draft

    func testDefaultsAndNap() {
        let now = Date(timeIntervalSince1970: 1_800_000_030)
        let nap = FoilDefaults.nap(minutes: 25, now: now)
        XCTAssertEqual(nap.label, "Nap")
        XCTAssertTrue(nap.isQuick)
        XCTAssertFalse(nap.repeats)
        XCTAssertEqual(nap.missions, [MissionStep(kind: .none, difficulty: .easy)])
        XCTAssertEqual(FoilSpec.holdSeconds(nap.missions[0].difficulty), 3)
        XCTAssertEqual(nap.backupCount, 1)
        XCTAssertEqual(nap.backupIntervalMinutes, 3)
        XCTAssertEqual(nap.wakeCheckMinutes, 0)
        XCTAssertEqual(nap.oneShotDate!.timeIntervalSince(now), 25 * 60 - 30, accuracy: 0.001)
        XCTAssertEqual(FoilDefaults.napMinutes(forDistance: 0), 10)
        XCTAssertEqual(FoilDefaults.napMinutes(forDistance: 10_000), 90)
    }

    func testDraftSlideCrossesMidnightForOneOffs() {
        var d = FoilDraft(config: AlarmConfig(), isNew: true, anchor: CGPointCodable(x: 0, y: 0))
        d.config.weekdays = []
        d.minuteOfDay = 23 * 60 + 30
        d.slide(by: 60)
        XCTAssertEqual(d.minuteOfDay, 30)
        XCTAssertEqual(d.dayOffset, 1)
        d.slide(by: -120)
        XCTAssertEqual(d.minuteOfDay, 22 * 60 + 30)
        XCTAssertEqual(d.dayOffset, 0)
    }

    func testTestChainStorage() {
        let defaults = UserDefaults(suiteName: "foil.tests.\(UUID())")!
        XCTAssertEqual(FoilTestChain.load(defaults: defaults), [MissionStep(kind: .none, difficulty: .easy)])
        FoilTestChain.save([MissionStep(kind: .photo, difficulty: .hard)], defaults: defaults)
        XCTAssertEqual(FoilTestChain.load(defaults: defaults).first?.kind, .photo)
    }

    // MARK: History marks

    func testBackupTimesSurviveDeferralAndReachHistory() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var s = WakeSession(occurrence: start, backupsStart: start.addingTimeInterval(60), count: nil, interval: 60)
        let opened = start.addingTimeInterval(200)         // +60 and +120 rang, +180 rang
        s = WakePlanner.deferForMission(s, now: opened)
        XCTAssertEqual(s.rungTimes, [60, 120, 180].map { start.addingTimeInterval($0) })
        let later = opened.addingTimeInterval(WakePlanner.missionGrace + 10)
        XCTAssertEqual(s.rungBackupDates(at: later).count, 4)
        let back = try JSONDecoder().decode(WakeSession.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
    }

    func testCheckAttemptMarksAreKept() {
        var state = PersistedState()
        let id = UUID()
        let ring = Date(timeIntervalSince1970: 1_800_000_000)
        var r = WakeRecord(configID: id, label: "First train", missions: [], ringAt: ring, doneAt: ring.addingTimeInterval(480), backupsRung: 2, outcome: .done)
        r.marks = [WakeMark(kind: .backup, at: ring.addingTimeInterval(180))]
        state.record(r)
        let check = ring.addingTimeInterval(960)
        state.recordCheck(configID: id, .missed, checkAt: check, at: check.addingTimeInterval(600))
        let marks = state.history.last!.marks!
        XCTAssertEqual(marks.map(\.kind), [.backup, .checkRang, .checkMissed, .restartDone])
        XCTAssertEqual(state.history.last?.check, .missed)
        // The plain call (older callers) still only sets the result.
        state.recordCheck(configID: id, .passed)
        XCTAssertEqual(state.history.last?.marks?.count, 4)
        XCTAssertEqual(FoilText.history(state.history.last!).contains("2 backups") || FoilText.history(state.history.last!).contains("1 backup"), true)
    }

    func testHistoryInscription() {
        let ring = Date(timeIntervalSince1970: 1_800_000_000)
        var r = WakeRecord(configID: UUID(), label: "", missions: [], ringAt: ring, doneAt: ring.addingTimeInterval(480), backupsRung: 2, outcome: .done)
        r.check = .passed
        r.marks = [WakeMark(kind: .backup, at: ring.addingTimeInterval(180)), WakeMark(kind: .backup, at: ring.addingTimeInterval(360)),
                   WakeMark(kind: .checkPassed, at: ring.addingTimeInterval(1020))]
        let text = FoilText.history(r)
        XCTAssertTrue(text.hasPrefix("8 min to finish · 2 backups · check passed "))
        XCTAssertTrue(text.hasSuffix("no emergency stop"))
        r.outcome = .escaped
        XCTAssertTrue(FoilText.history(r).hasPrefix("Stopped after 8 min"))
    }
}
