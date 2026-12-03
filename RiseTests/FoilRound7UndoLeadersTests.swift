import XCTest
import SwiftUI
@testable import Rise

/// Review round 6, items 7 and 11: the cut piece kept exactly through Undo (one smooth piece, each
/// wrapped line at its laid-out extent, frozen at detachment, restored on the press), and each
/// Tuesday name led to its own tip (only what the page draws fans; adjustable scrubbing finds the
/// scrubbed occurrence's page).
@MainActor
final class FoilRound7UndoLeadersTests: XCTestCase {
    private let layout = FoilLayout(size: CGSize(width: 402, height: 874))
    private let block = CGRect(x: -150, y: -160, width: 330, height: 108)

    private func firstTrain() -> AlarmConfig {
        var c = AlarmConfig()
        c.hour = 6; c.minute = 43
        c.label = "First train"
        c.weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
        c.touchPrint = TouchPrint(samples: [.init(x: 0.46, y: 0.42, radius: 21, t: 0), .init(x: 0.43, y: 0.424, radius: 17, t: 0.42)])
        return c
    }

    private func freshStore() -> (AlarmStore, UserDefaults) {
        let defaults = UserDefaults(suiteName: "FoilRound7UndoLeadersTests-\(UUID().uuidString)")!
        return (AlarmStore(defaults: defaults), defaults)
    }

    // MARK: #11 one smooth piece

    /// Points along a path's boundary, evenly `step` apart.
    private func boundary(_ path: Path, step: CGFloat = 1) -> [[CGPoint]] {
        var subs: [[CGPoint]] = []
        var cur: [CGPoint] = []
        var last = CGPoint.zero, start = CGPoint.zero
        func add(_ p: CGPoint) { cur.append(p); last = p }
        path.forEach { e in
            switch e {
            case .move(let p):
                if cur.count > 1 { subs.append(cur) }
                cur = []; start = p; add(p)
            case .line(let p): add(p)
            case .quadCurve(let p, let c):
                let a = last
                for i in 1...24 {
                    let t = CGFloat(i) / 24, u = 1 - t
                    add(CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * p.x, y: u * u * a.y + 2 * u * t * c.y + t * t * p.y))
                }
            case .curve(let p, let c1, let c2):
                let a = last
                for i in 1...24 {
                    let t = CGFloat(i) / 24, u = 1 - t
                    let x = u * u * u * a.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * p.x
                    let y = u * u * u * a.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * p.y
                    add(CGPoint(x: x, y: y))
                }
            case .closeSubpath:
                add(start)
                if cur.count > 1 { subs.append(cur) }
                cur = []
            }
        }
        if cur.count > 1 { subs.append(cur) }
        return subs.map { pts in
            var out = [pts[0]]
            var carry: CGFloat = 0
            for (a, b) in zip(pts, pts.dropFirst()) {
                let l = hypot(b.x - a.x, b.y - a.y)
                guard l > 0 else { continue }
                var d = step - carry
                while d <= l {
                    out.append(CGPoint(x: a.x + (b.x - a.x) * d / l, y: a.y + (b.y - a.y) * d / l))
                    d += step
                }
                carry = l - (d - step)
            }
            return out
        }
    }

    /// The sharpest turn (degrees) over 4 pt of boundary, within `reach` of any of `near`.
    private func sharpestTurn(_ path: Path, near: [CGPoint], reach: CGFloat = 10) -> CGFloat {
        var worst: CGFloat = 0
        for pts in boundary(path) where pts.count > 6 {
            for i in 2..<(pts.count - 2) {
                let a = pts[i - 2], p = pts[i], b = pts[i + 2]
                guard near.contains(where: { hypot($0.x - p.x, $0.y - p.y) < reach }) else { continue }
                let v1 = CGVector(dx: p.x - a.x, dy: p.y - a.y), v2 = CGVector(dx: b.x - p.x, dy: b.y - p.y)
                let l1 = hypot(v1.dx, v1.dy), l2 = hypot(v2.dx, v2.dy)
                guard l1 > 1, l2 > 1 else { continue }
                let c = max(-1, min(1, (v1.dx * v2.dx + v1.dy * v2.dy) / (l1 * l2)))
                worst = max(worst, acos(c) * 180 / .pi)
            }
        }
        return worst
    }

    /// Where the plain union's boundary leaves the impression's oval for the shoulder.
    private func junctions(_ g: FoilPatchGeometry) -> [CGPoint] {
        let angle = atan2(g.direction.dy, g.direction.dx)
        func onOval(_ p: CGPoint) -> Bool {
            let x = p.x - g.whorlOffset.dx, y = p.y - g.whorlOffset.dy
            let u = x * cos(-angle) - y * sin(-angle), v = x * sin(-angle) + y * cos(-angle)
            let r = sqrt(pow(u / (g.along * 1.18), 2) + pow(v / (g.across * 1.18), 2))
            return abs(r - 1) < 0.02
        }
        var out: [CGPoint] = []
        for pts in boundary(g.impressionAndShoulder(filleted: false)) {
            for (a, b) in zip(pts, pts.dropFirst()) where onOval(a) != onOval(b) { out.append(onOval(a) ? a : b) }
        }
        return out
    }

    func testTheShoulderGrowsOutOfTheImpressionWithoutAKink() {
        let g = FoilPatchGeometry.of(firstTrain(), layout: layout, text: block)
        XCTAssertNotNil(g.shoulderSpine(0), "this layout has a shoulder")
        let joins = junctions(g)
        XCTAssertGreaterThanOrEqual(joins.count, 2, "the shoulder leaves the oval on both sides")
        // The plain union of oval and shoulder has the kink Astra saw (the metric catches it)…
        let raw = sharpestTurn(g.impressionAndShoulder(filleted: false), near: joins)
        XCTAssertGreaterThan(raw, 30, "the unfilleted join is a corner")
        // …the piece itself turns smoothly there (a radius-7 fillet turns ~33° per 4 pt).
        let smooth = sharpestTurn(g.impressionAndShoulder, near: joins)
        XCTAssertLessThan(smooth, 40, "the shoulder leaves the oval through a fillet (raw \(raw)°)")
    }

    // MARK: #11 each wrapped line at its laid-out extent

    func testEachWrappedRecurrenceLineIsItsOwnLaidOutExtent() {
        let font = FoilPatchGeometry.recurrenceFont
        let text = "Mon Tue Wed Thu Fri · next Fri 06:43 · then every weekday until Tue 8 Dec"
        let frame = CGRect(x: 10, y: 20, width: 150, height: 200)
        let lines = FoilPatchGeometry.wrappedLines(text, font: font, in: frame)
        XCTAssertGreaterThan(lines.count, 2)
        // Lay the same text out independently and check every line, the last included.
        let storage = NSTextStorage(string: text, attributes: [.font: font])
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 150, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        var substrings: [String] = []
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) { _, _, _, glyphs, _ in
            let r = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            substrings.append((text as NSString).substring(with: r).trimmingCharacters(in: .whitespaces))
        }
        XCTAssertEqual(lines.count, substrings.count)
        for (r, sub) in zip(lines, substrings) {
            let ink = (sub as NSString).size(withAttributes: [.font: font]).width
            XCTAssertEqual(r.width, ink, accuracy: 1.5, "'\(sub)'")
            XCTAssertLessThanOrEqual(r.maxX, frame.maxX + 0.5)
        }
        // A measured face is taken as it stood, not re-laid.
        let measured = [CGRect(x: -140, y: -150, width: 200, height: 31), CGRect(x: -140, y: -112, width: 96, height: 23)]
        let g = FoilPatchGeometry.of(firstTrain(), layout: layout, text: block, lines: measured)
        XCTAssertEqual(g.lines, measured)
    }

    // MARK: #11 frozen at detachment, restored on the press

    func testTheLoosePieceIsFrozenAsTheFaceShowedItAtDetachment() {
        let (store, _) = freshStore()
        store.upsert(firstTrain())
        let sheet = FoilSheet(store: store)
        sheet.stage.resize(layout.size)
        let c = store.configs[0]
        sheet.edit(c)
        // The face shows an edited label when it is peeled away.
        sheet.updateDraft { $0.config.label = "Edited train" }
        sheet.erase()
        let frozen = sheet.loosePatch
        XCTAssertNotNil(frozen)
        XCTAssertEqual(frozen?.label, "Edited train", "the lettering that was cut, not the saved label")
        XCTAssertEqual(sheet.loose?.label, "First train", "Undo restores the alarm as it was saved")
        // Nothing that changes while it lies loose reshapes it.
        sheet.now = sheet.now.addingTimeInterval(3 * 86_400)
        var other = firstTrain(); other.id = UUID(); other.label = "Bins out"; other.weekdays = [.tuesday]
        store.upsert(other)
        XCTAssertEqual(sheet.loosePatch, frozen)
    }

    func testAnAcceptedUndoIsSavedOnThePressSoAKillDuringSeatingKeepsTheAlarm() {
        let (store, defaults) = freshStore()
        store.upsert(firstTrain())
        let sheet = FoilSheet(store: store)
        sheet.stage.resize(layout.size)
        let c = store.configs[0]
        sheet.edit(c)
        sheet.erase()
        XCTAssertNil(AlarmStore(defaults: defaults).config(id: c.id), "erased")
        XCTAssertTrue(sheet.acceptUndo())
        // Killed now, during the 760 ms seating: a relaunch reads the alarm back.
        XCTAssertEqual(AlarmStore(defaults: defaults).config(id: c.id)?.label, "First train")
        // Seating completes once, without a duplicate.
        sheet.pressBack()
        XCTAssertEqual(store.configs.filter { $0.id == c.id }.count, 1)
        XCTAssertNil(sheet.loose)
        XCTAssertNil(sheet.loosePatch)
    }

    // MARK: #7 leads, fans and scrubbing

    func testEachNameLeadsToThePickedDatesLipNotItsFirstDate() {
        let (store, _) = freshStore()
        store.upsert(firstTrain())
        let sheet = FoilSheet(store: store)
        sheet.stage.resize(layout.size)
        let c = store.configs[0]
        let mask = sheet.dayMask(c)
        let days = (0..<7).filter { mask & (1 << $0) != 0 }
        let first = days[0], later = days[days.count - 1]
        XCTAssertNotEqual(first, later)
        sheet.touchedID = c.id
        sheet.touchedDay = later
        XCTAssertEqual(sheet.lipDay(c), later)
        sheet.touchedDay = first
        XCTAssertEqual(sheet.lipDay(c), first)
    }

    func testOnlyOccurrencesDrawnOnThePageInViewFan() {
        let (store, _) = freshStore()
        // 125 at one minute on Mondays only: Monday splits across two passes (120 + 5).
        for i in 0..<125 {
            var c = firstTrain()
            c.id = UUID()
            c.label = "N\(i)"
            c.weekdays = [.monday]
            store.upsert(c)
        }
        let sheet = FoilSheet(store: store)
        sheet.stage.resize(layout.size)
        let c0 = store.configs[0]
        let day = (0..<7).first { sheet.dayMask(c0) & (1 << $0) != 0 }!
        XCTAssertGreaterThan(sheet.pages.count, 1, "the date is split across passes")
        sheet.touchedID = c0.id
        sheet.touchedDay = day
        let page = sheet.pages[sheet.currentPage]
        XCTAssertTrue(page.contains { $0.day == day && $0.range.contains(0) })
        sheet.splayFinger = sheet.deformedTip(c0, day: day)
        let fanned = sheet.splayOffsets()
        XCTAssertFalse(fanned.isEmpty)
        for occ in fanned.keys {
            let c = store.config(id: occ.id)!
            let k = sheet.ordinal(c, day: occ.day)
            XCTAssertTrue(page.contains { $0.day == occ.day && $0.range.contains(k) }, "\(c.label) is not drawn on this page")
        }
    }

    func testAdjustableScrubbingFindsTheScrubbedOccurrencesPageLikeOrdinaryScrubbing() {
        let (store, _) = freshStore()
        for i in 0..<260 {
            var c = AlarmConfig()
            c.hour = i / 60; c.minute = i % 60; c.label = "N\(i)"
            c.weekdays = Set(Weekday.allCases)
            store.upsert(c)
        }
        let sheet = FoilSheet(store: store)
        sheet.stage.resize(layout.size)
        // An earlier pick on the first page…
        sheet.touchedID = store.configs[0].id
        sheet.touchedDay = 0
        sheet.scrubDay = 0
        sheet.scrubIndex = 255
        // …then VoiceOver's adjustable step onto the 257th.
        sheet.scrubStep(1)
        XCTAssertEqual(sheet.scrubIndex, 256)
        XCTAssertNil(sheet.touchedID, "the earlier pick no longer holds its page")
        XCTAssertTrue(sheet.pages[sheet.currentPage].contains { $0.day == 0 && $0.range.contains(256) })
    }
}
