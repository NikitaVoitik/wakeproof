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
        // The cut follows the impression stretched along its skid, and holds the inscription beside it
        // (each line to its own end).
        XCTAssertGreaterThan(g.along, g.across)
        XCTAssertTrue(g.outline.contains(g.contact))
        for r in g.lineFrames { XCTAssertTrue(g.outline.contains(CGPoint(x: r.maxX - 2, y: r.midY))) }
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
        // Where the clamped framing says it settles (the check line is placed under that point).
        let settled = FoilMissionView.framedPoint(next, layout: layout)
        XCTAssertEqual(screen.x, settled.x, accuracy: 0.5)
        XCTAssertEqual(screen.y, settled.y, accuracy: 0.5)
        // 01:49 sits high on the sheet: the slide stops where the sheet's own top edge reaches the
        // glass, so no black band opens above it.
        let top = pose.project(SIMD3(Double(at.x), layout.yTop, 0), layout: layout)
        XCTAssertLessThanOrEqual(top.y, 0.5)
        let bottom = pose.project(SIMD3(Double(at.x), layout.y(minute: 1440), 0), layout: layout)
        XCTAssertGreaterThanOrEqual(bottom.y, layout.size.height - 0.5)
        // A mid-morning impression comes to the framing line itself.
        let mid = FoilHeldImpression(x: 0.5, minute: 9 * 60, radius: 20, skid: .zero)
        XCTAssertEqual(FoilMissionView.framedPoint(mid, layout: layout).y, layout.size.height * FoilPrintState.framedAt, accuracy: 0.5)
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
