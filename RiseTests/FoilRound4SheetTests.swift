import XCTest
@testable import Rise

/// Review round 3, items 3, 4 (seal), 10, 11, 12 and 14 (Nap): the pure decisions behind gestures the
/// capture tools cannot drive, checked directly.
@MainActor
final class FoilRound4SheetTests: XCTestCase {
    private let layout = FoilLayout(size: CGSize(width: 402, height: 874))

    private func config(_ h: Int, _ m: Int, label: String = "First train", backups: Int = 3) -> AlarmConfig {
        var c = AlarmConfig()
        c.hour = h; c.minute = m
        c.label = label
        c.weekdays = Set(Weekday.allCases)
        c.backupCount = backups
        c.backupsUntilDone = false
        c.backupIntervalMinutes = 3
        return c
    }

    // MARK: #11 tap direction

    func testAt0858TappingThe59MarkAboveAddsOneAndThe57MarkBelowTakesOne() {
        // Open, the minute marks stand 12 pt apart with later minutes above the held point.
        let held = CGPoint(x: 200, y: 400)
        XCTAssertEqual(FoilSheet.tappedMark(tap: CGPoint(x: 236, y: 400 - 12), anchor: held, minutesOpen: true), 1, ":59 above")
        XCTAssertEqual(FoilSheet.tappedMark(tap: CGPoint(x: 236, y: 400 + 12), anchor: held, minutesOpen: true), -1, ":57 below")
        XCTAssertEqual(FoilSheet.tappedMark(tap: CGPoint(x: 236, y: 400 - 36), anchor: held, minutesOpen: true), 3, "09:01 three marks up")
        XCTAssertNil(FoilSheet.tappedMark(tap: CGPoint(x: 236, y: 402), anchor: held, minutesOpen: true), "on the held minute itself")
        // Closed, the same way round: above is later.
        XCTAssertEqual(FoilSheet.tappedMark(tap: CGPoint(x: 200, y: 340), anchor: held, minutesOpen: false), 1)
        XCTAssertEqual(FoilSheet.tappedMark(tap: CGPoint(x: 200, y: 460), anchor: held, minutesOpen: false), -1)
    }

    // MARK: #14 Nap adjustment versus seal

    func testANapGrabThatChangedTheMinutesStaysAsShownInsteadOfSealing() {
        // Lifted out of the fold and dragged: adjusted, not sealed.
        XCTAssertTrue(FoilSheet.napAdjusted(armed: true, wasArmed: false, minutes: 14, startMinutes: 10, distance: 30))
        // Already latched, dragged to another whole minute: adjusted.
        XCTAssertTrue(FoilSheet.napAdjusted(armed: true, wasArmed: true, minutes: 17, startMinutes: 14, distance: 50))
        // Already latched, pressed where it stood: not an adjustment (this press seals).
        XCTAssertFalse(FoilSheet.napAdjusted(armed: true, wasArmed: true, minutes: 14, startMinutes: 14, distance: 30))
        // Pushed back into its seat: retracted, neither adjusted nor sealed.
        XCTAssertFalse(FoilSheet.napAdjusted(armed: false, wasArmed: true, minutes: 10, startMinutes: 14, distance: nil))
    }

    // MARK: #10 per-occurrence identity and dense pages

    func testEveryOccurrenceHasItsOwnPickIdentityDistinctFromTheDraft() {
        var seen = Set<UInt32>()
        for index in 0..<40 {
            for day in 0...7 {
                let id = FoilSheet.occurrenceIdent(index: index, day: day)
                XCTAssertTrue(seen.insert(id).inserted, "alarm \(index) day \(day) collides")
                XCTAssertNotEqual(id, FoilSheet.draftIdent)
                XCTAssertNotEqual(id, 0, "0 is the bare sheet")
                // The identity decodes back to its alarm and day.
                XCTAssertEqual(Int(id) / 8 - 1, index)
                XCTAssertEqual(Int(id) % 8, day)
            }
        }
    }

    func testADenseWeekIsPressedInPagesOfWholeDaysWithinTheBudget() {
        // Everything fits: one page of the whole week.
        XCTAssertEqual(FoilSheet.pages(dentsPerDay: Array(repeating: 20, count: 7), budget: 240), [Array(0..<7)])
        // 60 alarms every day: 120 dents a day, two days to a page, no day split.
        let pages = FoilSheet.pages(dentsPerDay: Array(repeating: 120, count: 7), budget: 240)
        XCTAssertEqual(pages, [[0, 1], [2, 3], [4, 5], [6]])
        XCTAssertEqual(pages.flatMap { $0 }, Array(0..<7), "every day pressed exactly once")
        // A single day over budget still gets its own page rather than vanishing.
        XCTAssertEqual(FoilSheet.pages(dentsPerDay: [300, 10, 10, 10, 10, 10, 10], budget: 240), [[0], [1, 2, 3, 4, 5, 6]])
    }

    func testTwoAlarmsShareARootOnlyOnTheDateTheyBothRing() {
        let defaults = UserDefaults(suiteName: "FoilRound4SheetTests-\(UUID().uuidString)")!
        let store = AlarmStore(defaults: defaults)
        var commute = config(6, 43)
        commute.weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
        commute.touchPrint = TouchPrint(samples: [.init(x: 0.3, y: 0.4, radius: 20, t: 0)])
        var bins = config(6, 43, label: "Bins out")
        bins.weekdays = [.tuesday]
        bins.touchPrint = TouchPrint(samples: [.init(x: 0.7, y: 0.4, radius: 20, t: 0)])
        store.upsert(commute)
        store.upsert(bins)
        let sheet = FoilSheet(store: store)
        sheet.stage.resize(layout.size)
        let c = store.configs.first { $0.label == "First train" }!
        let b = store.configs.first { $0.label == "Bins out" }!
        // The sheet's days count from today: find Tuesday's, and another commute day.
        let tuesday = (0..<7).first { sheet.dayMask(b) & (1 << $0) != 0 }!
        let thursday = (0..<7).first { sheet.dayMask(c) & (1 << $0) != 0 && $0 != tuesday }!
        // Tuesday: both at 06:43, one shared root between their two fingers.
        XCTAssertEqual(sheet.occurrenceX(c, day: tuesday), sheet.occurrenceX(b, day: tuesday), accuracy: 0.001)
        // Thursday: the commute alone, where its own finger was.
        XCTAssertEqual(sheet.occurrenceX(c, day: thursday), sheet.baseX(c), accuracy: 0.001)
        XCTAssertNotEqual(sheet.occurrenceX(c, day: thursday), sheet.occurrenceX(c, day: tuesday), accuracy: 1)
    }

    // MARK: #12 the erase patch

    func testTheErasePatchCarriesTheImpressionsOwnRadiusSkidAndTheSheetsRulePhase() {
        var c = config(6, 43)
        c.touchPrint = TouchPrint(samples: [.init(x: 0.46, y: 0.42, radius: 21, t: 0), .init(x: 0.43, y: 0.424, radius: 17, t: 0.42)])
        let g = FoilPatchGeometry.of(c, layout: layout)
        XCTAssertEqual(g.radius, CGFloat(min(max(c.touchPrint!.meanRadius * 0.85, 13), 30)), accuracy: 0.001)
        XCTAssertEqual(g.skid.dx, CGFloat(c.touchPrint!.skid.dx) * layout.size.width * 3, accuracy: 0.001)
        // The first rule below the contact is 06:50's, exactly where the sheet draws it.
        XCTAssertEqual(g.phase, CGFloat(layout.y(minute: 410) - layout.y(minute: 403)), accuracy: 0.01)
        XCTAssertEqual(g.spacing, CGFloat(layout.y(minute: 410) - layout.y(minute: 400)), accuracy: 0.01)
        // The cut follows the impression stretched along its skid, and holds the inscription beside it.
        XCTAssertGreaterThan(g.along, g.across)
        XCTAssertTrue(g.outline.contains(g.contact))
        XCTAssertTrue(g.outline.contains(CGPoint(x: g.size.width - 10, y: g.contact.y)))
    }

    // MARK: #4 coverage at seal

    func testSealingSaysWhatAlarmKitAcceptedNoneSomeOrThroughATime() {
        let c = config(6, 43)
        let now = Date()
        var s = WakePlanner.freshSession(for: c, after: now)!
        XCTAssertEqual(FoilSheet.sealLine(c, mainArmed: false, session: s, now: now), "06:43 sealed · not armed · open Rise to arm it")
        XCTAssertEqual(FoilSheet.sealLine(c, mainArmed: true, session: s, now: now), "06:43 armed · No backups armed · open Rise to arm them")
        s.armed = [0: s.backupDate(0), 1: s.backupDate(1)]
        XCTAssertEqual(FoilSheet.sealLine(c, mainArmed: true, session: s, now: now), "06:43 armed · 2 of 3 backups armed · open Rise to arm the rest")
        s.armed[2] = s.backupDate(2)
        XCTAssertEqual(FoilSheet.sealLine(c, mainArmed: true, session: s, now: now),
                       "06:43 armed · 3 backups armed · through \(FoilText.time(s.backupDate(2)))")
        var off = c
        off.enabled = false
        XCTAssertEqual(FoilSheet.sealLine(off, mainArmed: false, session: nil, now: now), "06:43 sealed Off · nothing armed")
    }

    func testAnErasedAlarmsOpenMorningKeepsItsChainUntilItEnds() {
        let c = config(6, 43)
        let rang = Date().addingTimeInterval(-120)
        var s = WakeSession(occurrence: rang, backupsStart: rang.addingTimeInterval(180), count: 3, interval: 180)
        s.held = c
        var st = PersistedState()
        st.sessions[c.id] = s
        // Erased while ringing: still a chain to keep armed, under its own id.
        XCTAssertEqual(st.openOrphans(now: Date()).map(\.id), [c.id])
        // Finished: nothing left to keep.
        st.sessions[c.id]?.completed = true
        XCTAssertTrue(st.openOrphans(now: Date()).isEmpty)
        // Not erased: an ordinary alarm, planned the usual way.
        st.sessions[c.id]?.completed = false
        st.configs = [c]
        XCTAssertTrue(st.openOrphans(now: Date()).isEmpty)
    }

    // MARK: #3 the next impression after the beat

    func testTheFinishFramesTheActualNextImpressionAtItsOwnPlace() {
        let next = FoilHeldImpression(x: 0.62, minute: 109, radius: 22, skid: CGVector(dx: 0.04, dy: 0.005))
        var pose = FoilPose()
        pose.turn = -0.42; pose.pitch = -0.3; pose.scale = 1.12
        FoilMissionView.framed(&pose, next: next, layout: layout)
        XCTAssertEqual(pose.turn, 0); XCTAssertEqual(pose.pitch, 0); XCTAssertEqual(pose.scale, 1)
        let at = next.pos(layout)
        let screen = pose.project(SIMD3(Double(at.x), Double(at.y), 0), layout: layout)
        XCTAssertEqual(screen.x, layout.size.width / 2, accuracy: 0.5)
        XCTAssertEqual(screen.y, layout.size.height * FoilPrintState.framedAt, accuracy: 0.5)
        // Its own skid, not a generic dent.
        XCTAssertEqual(next.skidPoints(layout).dx, 0.04 * layout.size.width * 3, accuracy: 0.001)
    }

    func testAnAlarmDueWithinTheNextMinuteIsTheOneHeld() {
        let defaults = UserDefaults(suiteName: "FoilRound4SheetTests-\(UUID().uuidString)")!
        let store = AlarmStore(defaults: defaults)
        let now = Date()
        let soon = Calendar.current.date(byAdding: .second, value: 40, to: now)!
        var kettle = config(Calendar.current.component(.hour, from: soon), Calendar.current.component(.minute, from: soon), label: "Kettle")
        kettle.weekdays = []
        var parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: soon)
        parts.second = 0
        kettle.oneShotDate = Calendar.current.date(from: parts)
        guard let due = kettle.oneShotDate, due > now else { return }   // the minute boundary just passed; nothing to test
        store.upsert(kettle)
        store.upsert(config(6, 43))
        let held = FoilMissionView.nextHeld(store: store, after: now)
        XCTAssertEqual(held?.0.label, "Kettle")
    }
}
