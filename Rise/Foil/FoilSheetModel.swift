import SwiftUI
import UIKit

/// The whole home: one sheet, read face-on, rolled edge-on around a held point,
/// opened at a contact to make or edit, and turned over for history. Every touch
/// on the foil comes through here, raw, so two fingers can do two jobs.
@MainActor
@Observable
final class FoilSheet {
    enum Mode: Equatable { case face, edge, making, chain, history }

    let stage = FoilStage()
    @ObservationIgnored let store: AlarmStore

    var mode: Mode = .face
    var now = Date()
    var safeTop: CGFloat = 59
    var safeBottom: CGFloat = 34

    // Face / edge
    var touchedID: UUID?
    var scrubDay: Int?
    var splayFinger: CGPoint?
    var turnProgress: Double = 0

    // Making
    var draft: FoilDraft?
    var minutesOpen = false
    var leavesOpen = false
    var datePrompt = false
    var holdingAnchor = false
    var setPressing = false

    // Edges
    var napDistance: Double?
    var napArmed = false
    var testEnds: Date?
    var testSimulated = false
    var loose: AlarmConfig?

    /// Dent object IDs from the last frame -> alarm.
    @ObservationIgnored private var identMap: [UInt32: UUID] = [:]
    @ObservationIgnored private var tracks: [ObjectIdentifier: Track] = [:]
    @ObservationIgnored private var lastDetentMinute: Int?
    @ObservationIgnored private var holdTimer: Task<Void, Never>?
    @ObservationIgnored private var looseTimer: Task<Void, Never>?

    private struct Track {
        enum Role: Equatable {
            case undecided, bare, anchor, mover, scrub, roll, turnOver, ridge(UUID), setPress, splay, nap, ignore
        }
        var role: Role
        let start: CGPoint
        var location: CGPoint
        let startTime: TimeInterval
        var time: TimeInterval
        var samples: [TouchPrint.Sample] = []
        // Mover bookkeeping
        var baseMinute = 0
        var openedAtY: CGFloat?
        var baseTurn: Double = 0
        var appliedHours = 0
    }

    init(store: AlarmStore) {
        self.store = store
        stage.content = { [weak self] pose, time in
            self?.frame(pose: pose, time: time) ?? FoilFrame(pose: pose)
        }
    }

    var size: CGSize { stage.layout.size }
    var layout: FoilLayout { stage.layout }

    // MARK: Facts on the sheet

    /// The next enabled occurrence: the large face-on time.
    var nextAlarm: (config: AlarmConfig, date: Date)? {
        store.configs.filter(\.enabled)
            .compactMap { c in WakePlanner.nextOccurrence(of: c, after: now).map { (c, $0) } }
            .min { $0.1 < $1.1 }
    }

    /// What the big time shows: the scrubbed occurrence, else the next alarm.
    var featured: (config: AlarmConfig, date: Date)? {
        if let scrubDay {
            let day = occurrences(onDay: scrubDay)
            if let pick = day.first(where: { $0.config.enabled }) ?? day.first { return pick }
        }
        return nextAlarm
    }

    var activeMorning: (AlarmConfig, WakeSession)? { store.activeSessions(now: now).first }

    func startOfDay(_ offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: now)) ?? now
    }

    /// Bit d set when `config` rings on day d of the displayed week (0 = today).
    func dayMask(_ c: AlarmConfig) -> UInt32 {
        var mask: UInt32 = 0
        let cal = Calendar.current
        for d in 0..<7 {
            let day = startOfDay(d)
            if c.repeats {
                if let wd = Weekday(rawValue: cal.component(.weekday, from: day)), c.weekdays.contains(wd) { mask |= 1 << d }
            } else if let date = c.oneShotDate, cal.isDate(date, inSameDayAs: day) {
                mask |= 1 << d
            }
        }
        return mask
    }

    func occurrences(onDay d: Int) -> [(config: AlarmConfig, date: Date)] {
        let day = startOfDay(d)
        return store.configs.filter { dayMask($0) & (1 << d) != 0 }.compactMap { c in
            Calendar.current.date(bySettingHour: c.hour, minute: c.minute, second: 0, of: day).map { (c, $0) }
        }.sorted { $0.1 < $1.1 }
    }

    /// Where an alarm's dent sits across the sheet: where the finger that set it was.
    func dentX(_ c: AlarmConfig) -> Double {
        if let a = c.touchPrint?.anchor { return a.x * size.width }
        let h = abs(c.id.uuidString.hashValue % 1000)
        return size.width * (0.22 + 0.5 * Double(h) / 1000)
    }

    func dentPoint(_ c: AlarmConfig) -> CGPoint {
        CGPoint(x: dentX(c), y: layout.y(minute: Double(c.hour * 60 + c.minute)))
    }

    /// Splay: dense or coincident folds spread around an approaching finger, keeping their roots.
    func splayOffsets() -> [UUID: Double] {
        guard let finger = splayFinger, mode == .face || mode == .edge else { return [:] }
        let near = store.configs.compactMap { c -> (AlarmConfig, CGPoint)? in
            let p = stage.screen(dentPoint(c))
            return hypot(p.x - finger.x, p.y - finger.y) < 90 ? (c, p) : nil
        }
        guard near.count > 1 else { return [:] }
        let sorted = near.sorted { ($0.1.x, $0.0.id.uuidString) < ($1.1.x, $1.0.id.uuidString) }
        let mean = sorted.map(\.1.x).reduce(0, +) / Double(sorted.count)
        var out: [UUID: Double] = [:]
        for (i, item) in sorted.enumerated() {
            let fanned = mean + (Double(i) - Double(sorted.count - 1) / 2) * 58
            let proximity = max(0, 1 - hypot(item.1.x - finger.x, item.1.y - finger.y) / 90)
            out[item.0.id] = (fanned - item.1.x) * min(1, proximity * 1.6) / max(stage.pose.scale, 1)
        }
        return out
    }

    // MARK: Frame for the renderer

    private func frame(pose: FoilPose, time: CFTimeInterval) -> FoilFrame {
        var f = FoilFrame(pose: pose)
        identMap = [:]
        let splay = splayOffsets()
        for (i, c) in store.configs.enumerated() where i < 28 {
            if draft?.config.id == c.id { continue }
            let ident = UInt32(i + 1)
            identMap[ident] = c.id
            var d = FoilGPUDent()
            let p = dentPoint(c)
            d.pos = SIMD2(Float(p.x), Float(p.y))
            let print = c.touchPrint
            d.radius = Float(min(max((print?.meanRadius ?? 20) * 0.85, 13), 30))
            if let print {
                d.skid = SIMD2(Float(print.skid.dx * size.width * 3), Float(print.skid.dy * size.height * 3))
            }
            d.depth = c.enabled ? 12 : 6
            d.pull = c.enabled ? 1 : 0.35
            d.shim = c.enabled ? 0 : 1
            var mask = dayMask(c)
            if mask == 0 { mask = 1 << 7 } // spent: only its impression on the front face
            d.dayMask = mask
            d.ident = ident
            d.highlight = touchedID == c.id ? 1 : (scrubDay.map { mask & (1 << $0) != 0 ? 0.6 : 0 } ?? 0)
            d.splay = Float(splay[c.id] ?? 0)
            f.dents.append(d)
        }
        if let draft {
            // The draft is held at the anchor: a deep dent wedging the fold open.
            var d = FoilGPUDent()
            let sheetAnchor = CGPoint(x: draft.anchor.x, y: layout.y(minute: Double(draft.minuteOfDay)))
            d.pos = SIMD2(Float(sheetAnchor.x), Float(sheetAnchor.y))
            // Sized on the glass, not the sheet: it stays a fingertip at any magnification.
            let k = Float(max(pose.scale, 1))
            d.radius = 22 / k
            d.depth = (setPressing ? 22 : 16) / k
            d.pull = 1
            d.dayMask = draft.config.repeats ? dayMask(draft.config) | 1 : 1 << UInt32(min(max(draft.dayOffset, 0), 6))
            d.ident = 999
            d.highlight = 0.4
            d.shim = draft.config.enabled ? 0 : 1
            f.dents.append(d)
        }
        // The big face-on time, printed in registration across the pleats.
        if let featured, let atlas = stage.renderer?.atlas, mode != .history, mode != .chain {
            let text = FoilText.time(featured.date)
            let width = size.width * 0.84
            f.glyphs = atlas.layout(text, origin: CGPoint(x: size.width * 0.08, y: bigTimeTop), width: width,
                                    alpha: mode == .making ? 0.18 : 1)
        }
        if store.configs.isEmpty, draft == nil, mode == .face {
            // The empty sheet's slight hollow at thumb height.
            var h = FoilGPUDent()
            h.pos = SIMD2(Float(hollow.x), Float(hollow.y))
            h.radius = 26
            h.depth = 3.5
            h.dayMask = 1
            f.dents.append(h)
        }
        f.night = 0
        f.underside = mode == .history ? 1 : 0
        return f
    }

    var bigTimeTop: CGFloat { safeTop + 14 }
    var bigTimeHeight: CGFloat {
        guard let featured, let atlas = stage.renderer?.atlas else { return 120 }
        return atlas.height(FoilText.time(featured.date), width: size.width * 0.84)
    }

    // MARK: Regions of the glass

    var datedEdge: CGRect { CGRect(x: size.width - 40, y: safeTop + 190, width: 40, height: size.height - safeTop - 190 - 150) }
    var nearEdge: CGRect { CGRect(x: 0, y: size.height - safeBottom - 74, width: size.width, height: safeBottom + 74) }
    var napCorner: CGRect { CGRect(x: size.width - 130, y: nearEdge.minY - (napDistance ?? 0) * 0.5, width: 130, height: nearEdge.height + (napDistance ?? 0) * 0.5) }
    var leaveCorner: CGRect { CGRect(x: 0, y: nearEdge.minY, width: 130, height: nearEdge.height) }
    var testLip: CGRect { CGRect(x: 130, y: nearEdge.minY + 18, width: size.width - 260, height: nearEdge.height - 18) }
    var turnLine: CGRect { CGRect(x: 0, y: safeTop - 10, width: size.width * 0.7, height: 34) }
    var hollow: CGPoint { CGPoint(x: size.width * 0.5, y: size.height * 0.64) }

    // MARK: Touches

    func handle(_ t: FoilTouch) {
        now = Date()
        switch t.phase {
        case .began: began(t)
        case .moved: moved(t)
        case .ended: ended(t, cancelled: false)
        case .cancelled: ended(t, cancelled: true)
        }
    }

    private func sample(_ p: CGPoint, _ r: CGFloat, _ time: TimeInterval) -> TouchPrint.Sample {
        TouchPrint.Sample(x: p.x / max(size.width, 1), y: p.y / max(size.height, 1), radius: r, t: time)
    }

    private func began(_ t: FoilTouch) {
        var track = Track(role: .undecided, start: t.location, location: t.location, startTime: t.timestamp, time: t.timestamp)
        track.samples = [sample(t.location, t.radius, t.timestamp)]
        let p = t.location
        let others = tracks.values

        switch mode {
        case .history:
            track.role = turnLine.insetBy(dx: 0, dy: -10).contains(p) ? .turnOver : .ignore
            if track.role == .turnOver { stage.set { $0.anchor = p } }
        case .chain:
            track.role = .ignore
        case .making:
            guard let draft else { track.role = .ignore; break }
            let a = stageAnchor(draft)
            if others.contains(where: { $0.role == .anchor }) {
                track.role = .mover
            } else if hypot(p.x - a.x, p.y - a.y) < 34, !holdingAnchor {
                track.role = .setPress
                setPressing = true
                stage.redraw()
            } else {
                track.role = .mover
            }
            if track.role == .mover {
                track.baseMinute = draft.minuteOfDay
                FoilHaptics.prepare()
            }
        case .face, .edge:
            if let anchor = others.first(where: { $0.role == .bare || $0.role == .anchor }),
               hypot(anchor.location.x - anchor.start.x, anchor.location.y - anchor.start.y) < 14 {
                // A second finger while the first holds still.
                if datedEdge.insetBy(dx: -14, dy: 0).contains(p) {
                    track.role = .roll
                    track.baseTurn = stage.pose.turn
                    stage.set { $0.anchor = anchor.location }
                } else {
                    startMaking(at: anchor.location, isNew: true)
                    tracks = tracks.mapValues { var v = $0; if v.role == .bare { v.role = .anchor }; return v }
                    holdingAnchor = true
                    track.role = .mover
                    track.baseMinute = self.draft?.minuteOfDay ?? 0
                }
            } else if mode == .face, turnLine.contains(p) {
                track.role = .turnOver
                stage.set { $0.anchor = p }
            } else if datedEdge.insetBy(dx: -8, dy: 0).contains(p) {
                track.role = .scrub
                track.baseTurn = stage.pose.turn
                scrub(at: p)
            } else if mode == .face, activeMorning == nil, napCorner.contains(p) || (napArmed && napCorner.insetBy(dx: -20, dy: -20).contains(p)) {
                track.role = .nap
            } else if mode == .face, activeMorning == nil, testLip.contains(p) {
                track.role = .ignore // the lip is a SwiftUI control
            } else if mode == .face, activeMorning == nil, leaveCorner.contains(p) {
                track.role = .bare
                scheduleHold(for: t.id, at: CGPoint(x: 64, y: nearEdge.minY - 40))
            } else {
                track.role = .undecided
                let id = t.id
                stage.pick(p) { [weak self] ident in
                    self?.resolvePick(ident, track: id)
                }
            }
        }
        tracks[t.id] = track
    }

    private func resolvePick(_ ident: UInt32, track id: ObjectIdentifier) {
        guard var track = tracks[id], track.role == .undecided else { return }
        if let config = identMap[ident] {
            track.role = .ridge(config)
            touchedID = config
            splayFinger = track.location
            FoilHaptics.detent()
            scheduleHold(for: id, at: track.start, editing: config)
        } else if mode == .face {
            track.role = .bare
            scheduleHold(for: id, at: track.start)
        } else {
            track.role = .splay
            splayFinger = track.location
        }
        tracks[id] = track
        stage.redraw()
    }

    /// Holding still opens: a bare patch starts a draft, a saved ridge opens it for editing.
    private func scheduleHold(for id: ObjectIdentifier, at p: CGPoint, editing: UUID? = nil) {
        holdTimer?.cancel()
        holdTimer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(editing == nil ? 420 : 520))
            guard let self, !Task.isCancelled, let track = self.tracks[id],
                  hypot(track.location.x - track.start.x, track.location.y - track.start.y) < 12 else { return }
            if let editing, let config = self.store.config(id: editing) {
                self.edit(config)
                self.tracks[id]?.role = .ignore
            } else if track.role == .bare {
                self.startMaking(at: p, isNew: true)
                self.tracks[id]?.role = .anchor
                self.holdingAnchor = true
            }
        }
    }

    private func moved(_ t: FoilTouch) {
        guard var track = tracks[t.id] else { return }
        track.location = t.location
        track.time = t.timestamp
        for c in t.coalesced { track.samples.append(sample(c.0, c.1, c.2)) }
        if track.samples.count > 240 { track.samples.removeFirst(track.samples.count - 240) }
        let dx = t.location.x - track.start.x, dy = t.location.y - track.start.y

        switch track.role {
        case .undecided, .bare:
            if hypot(dx, dy) > 12, track.role == .bare { track.role = .splay }
        case .ridge:
            if hypot(dx, dy) > 10 { track.role = .splay; holdTimer?.cancel() }
        case .splay:
            splayFinger = t.location
            let id = t.id
            stage.pick(t.location) { [weak self] ident in
                guard let self, self.tracks[id] != nil else { return }
                if let c = self.identMap[ident], c != self.touchedID {
                    self.touchedID = c
                    FoilHaptics.detent()
                }
            }
            stage.redraw()
        case .roll:
            let turn = max(min(track.baseTurn - Double(-dx) / 240 * 1.42, 0), -1.5)
            stage.set { $0.turn = turn }
            turnProgress = turn
        case .scrub:
            if abs(dx) > 28, abs(dx) > abs(dy) * 1.4 {
                // Rolling the dated edge inward turns the week edge-on around the sheet's middle.
                if tracks.values.allSatisfy({ $0.role != .anchor && $0.role != .bare }) {
                    stage.set { $0.anchor = CGPoint(x: size.width * 0.5, y: t.location.y) }
                }
                track.role = .roll
                track.baseTurn = stage.pose.turn
            } else {
                scrub(at: t.location)
            }
        case .turnOver:
            let turn = min(max(Double(dx) / Double(size.width) * Double.pi * 1.1 + (mode == .history ? Double.pi : 0), 0), Double.pi)
            stage.set { $0.turn = turn }
            turnProgress = turn / Double.pi
        case .nap:
            let d = max(Double(-dy), Double(-dx) * 0.8, 0)
            napDistance = d
            napArmed = true
            let m = FoilDefaults.napMinutes(forDistance: d)
            if m != lastDetentMinute { lastDetentMinute = m; FoilHaptics.detent() }
        case .mover:
            moveTime(&track)
        case .setPress:
            if hypot(dx, dy) > 70 { track.role = .mover; setPressing = false; track.baseMinute = draft?.minuteOfDay ?? 0 }
        case .anchor, .ignore:
            break
        }
        tracks[t.id] = track
    }

    private func ended(_ t: FoilTouch, cancelled: Bool) {
        guard let track = tracks.removeValue(forKey: t.id) else { return }
        let dx = t.location.x - track.start.x, dy = t.location.y - track.start.y
        let quick = t.timestamp - track.startTime < 0.32 && hypot(dx, dy) < 10
        holdTimer?.cancel()

        switch track.role {
        case .undecided, .bare:
            if mode == .face, quick, !cancelled {
                // A single tap latches the first contact for one-handed setting.
                startMaking(at: track.start, isNew: true)
            } else if mode == .edge, quick {
                settleFace()
            }
        case .ridge(let id):
            if quick { touchedID = id } // leave the readout up
        case .splay:
            if mode == .face {
                splayFinger = nil
                stage.redraw()
            }
        case .roll:
            if stage.pose.turn < -0.55 {
                mode = .edge
                stage.settle(response: 0.5) { $0.turn = -1.42 }
            } else {
                settleFace()
            }
        case .scrub:
            if quick, mode == .edge { settleFace() }
        case .turnOver:
            // The turn followed the finger's hinge; the sheet comes to rest centred on its own middle.
            recentre()
            if stage.pose.turn > Double.pi / 2 {
                mode = .history
                stage.settle(response: 0.6) { $0.turn = .pi; $0.pan = .zero }
            } else {
                mode = .face
                stage.settle(response: 0.6) { $0.turn = 0; $0.pan = .zero }
            }
        case .nap:
            if quick, napArmed, (napDistance ?? 0) > 0 {
                commitNap()
            } else if (napDistance ?? 0) < 6 {
                napArmed = false
                napDistance = nil
            }
        case .anchor:
            // Lifting the held thumb leaves the contact latched.
            holdingAnchor = false
        case .mover:
            if quick, let draft {
                // Taps either side of the selected ridge: a one-minute adjustment.
                let a = stageAnchor(draft)
                if abs(t.location.x - a.x) < 120, abs(t.location.y - a.y) < 160, abs(t.location.y - a.y) > 30 {
                    nudge(t.location.y < a.y ? -1 : 1)
                }
            }
        case .setPress:
            setPressing = false
            if !cancelled, hypot(dx, dy) < 70, t.timestamp - track.startTime > 0.05 {
                var samples = track.samples
                // A lifting finger often reports no contact size; keep the last one it had.
                samples.append(sample(t.location, t.radius >= 1 ? t.radius : CGFloat(samples.last?.radius ?? 22), t.timestamp))
                commit(print: TouchPrint(samples: samples))
            }
            stage.redraw()
        case .ignore:
            break
        }
        if tracks.isEmpty, mode == .face { splayFinger = nil }
    }

    // MARK: Find

    private func scrub(at p: CGPoint) {
        let f = (p.y - datedEdge.minY) / max(datedEdge.height, 1)
        let day = min(max(Int(f * 7), 0), 6)
        if day != scrubDay {
            scrubDay = day
            FoilHaptics.detent()
            stage.redraw()
        }
    }

    func clearReadout() {
        touchedID = nil
        scrubDay = nil
        splayFinger = nil
        stage.redraw()
    }

    func settleFace() {
        mode = .face
        splayFinger = nil
        stage.settle(response: 0.55) { $0.turn = 0; $0.pitch = 0; $0.scale = 1; $0.slide = 0; $0.pan = .zero }
    }

    // MARK: Make and edit

    func stageAnchor(_ draft: FoilDraft) -> CGPoint { CGPoint(x: draft.anchor.x, y: draft.anchor.y) }

    func startMaking(at p: CGPoint, isNew: Bool, config existing: AlarmConfig? = nil) {
        var config = existing ?? AlarmConfig()
        if existing == nil {
            FoilDefaults.apply(to: &config)
            config.weekdays = []
            let m = Int((layout.minute(y: p.y) / 5).rounded()) * 5
            config.hour = ((m % 1440) + 1440) % 1440 / 60
            config.minute = ((m % 1440) + 1440) % 1440 % 60
        }
        var draft = FoilDraft(config: config, isNew: isNew, anchor: CGPointCodable(x: p.x, y: p.y))
        if let date = config.oneShotDate, !config.repeats {
            draft.dayOffset = max(Calendar.current.dateComponents([.day], from: startOfDay(0), to: Calendar.current.startOfDay(for: date)).day ?? 0, 0)
        }
        self.draft = draft
        minutesOpen = false
        leavesOpen = false
        touchedID = nil
        scrubDay = nil
        splayFinger = nil
        mode = .making
        FoilHaptics.knock()
        stage.set { $0.anchor = p }
        followDraft(animated: true)
    }

    /// Taking hold of a saved ridge opens the same physical section.
    func edit(_ config: AlarmConfig) {
        var p = stage.screen(dentPoint(config))
        // Opening an impression near either edge: the sheet slides it into the band where the
        // readout, ridge, leaves and accordion all fit around it (followDraft carries the sheet).
        let low = safeTop + 236, high = max(low, size.height - safeBottom - 340)
        p.y = min(max(p.y, low), high)
        startMaking(at: p, isNew: false, config: config)
    }

    /// The sheet slid so the draft's minute sits under the held point; magnified once the hour opens.
    func followDraft(animated: Bool) {
        guard let draft else { return }
        let slide = draft.anchor.y - layout.y(minute: Double(draft.minuteOfDay))
        let scale = minutesOpen ? 12 / layout.pointsPerMinute : 1
        if animated {
            stage.settle(response: 0.42) { $0.slide = slide; $0.scale = scale; $0.turn = 0; $0.pitch = 0.0; $0.pan = .zero }
        } else {
            stage.set { $0.slide = slide; $0.scale = scale; $0.turn = 0; $0.pan = .zero }
        }
    }

    private func moveTime(_ track: inout Track) {
        guard var draft else { return }
        let dx = track.location.x - track.start.x
        let dy = track.location.y - track.start.y
        if !minutesOpen {
            if dy > 44, abs(dy) > abs(dx) * 0.8 {
                // Pull down: the selected hour opens into sixty minute ridges.
                minutesOpen = true
                track.openedAtY = track.location.y
                track.baseMinute = draft.minuteOfDay
                FoilHaptics.knock()
                self.draft = draft
                followDraft(animated: true)
                return
            }
            // Sweep horizontally through hours (40 points per hour).
            let hours = Int((dx / 40).rounded())
            if hours != track.appliedHours {
                draft.slide(by: (hours - track.appliedHours) * 60)
                track.appliedHours = hours
                FoilHaptics.detent()
                self.draft = draft
                followDraft(animated: true)
            }
        } else {
            // One minute per 12 points, the sheet moving with the finger.
            let base = track.openedAtY ?? track.start.y
            let minutes = Int((-(track.location.y - base) / 12).rounded())
            let hourStart = track.baseMinute / 60 * 60
            let target = min(max(track.baseMinute + minutes, hourStart), hourStart + 59)
            if target != draft.minuteOfDay {
                draft.minuteOfDay = target
                FoilHaptics.detent()
                self.draft = draft
                followDraft(animated: false)
            }
        }
    }

    func nudge(_ delta: Int) {
        guard var draft else { return }
        draft.slide(by: delta)
        self.draft = draft
        FoilHaptics.detent()
        followDraft(animated: true)
    }

    func updateDraft(_ change: (inout FoilDraft) -> Void) {
        guard var draft else { return }
        change(&draft)
        self.draft = draft
        stage.redraw()
    }

    /// Press the original dent ("Set 06:43"): seal it, keeping that final touch.
    func commit(print: TouchPrint?) {
        guard let draft else { return }
        var config = draft.resolved(now: now)
        if let print { config.touchPrint = print }
        if draft.isNew || datePrompt { config.enabled = true }
        datePrompt = false
        store.upsert(config)
        FoilHaptics.commit()
        Task {
            await AlarmScheduler.requestAuthorization()
            await AlarmScheduler.sync()
        }
        close(after: 0.45)
    }

    /// Pull the open edges apart at Discard.
    func discard() {
        datePrompt = false
        FoilHaptics.slip()
        close(after: 0)
    }

    private func close(after delay: Double) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self else { return }
            self.draft = nil
            self.minutesOpen = false
            self.leavesOpen = false
            self.holdingAnchor = false
            self.settleFace()
        }
    }

    // MARK: Off, on, erase

    /// The Off shim: slipping it in disarms; withdrawing re-arms (a spent one-off opens on its date).
    func setShim(_ inserted: Bool) {
        guard var draft else { return }
        if inserted {
            draft.config.enabled = false
        } else {
            draft.config.enabled = true
            if !draft.config.repeats, (draft.config.oneShotDate ?? .distantPast) <= now {
                datePrompt = true
                draft.dayOffset = 0
            }
        }
        self.draft = draft
        FoilHaptics.knock()
        if !draft.isNew, !datePrompt {
            store.upsert(draft.resolved(now: now))
            Task { await AlarmScheduler.sync() }
        }
        stage.redraw()
    }

    /// Peel the labelled impression through the perforation.
    func erase() {
        guard let draft, !draft.isNew else { discard(); return }
        let config = store.config(id: draft.config.id) ?? draft.config
        finalizeLoose()
        store.mutate { state in
            state.configs.removeAll { $0.id == config.id }
            state.sessions[config.id] = nil
        }
        loose = config
        FoilHaptics.slip()
        Task { await AlarmScheduler.sync() }
        looseTimer?.cancel()
        looseTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(9))
            guard !Task.isCancelled else { return }
            self?.finalizeLoose()
        }
        close(after: 0)
    }

    /// Press the loose impression back: Undo.
    func pressBack() {
        guard let config = loose else { return }
        looseTimer?.cancel()
        loose = nil
        store.upsert(config)
        FoilHaptics.commit()
        Task { await AlarmScheduler.sync() }
        stage.redraw()
    }

    private func finalizeLoose() {
        guard let config = loose else { return }
        loose = nil
        var photos = Set(config.missions.compactMap(\.photoID))
        if let p = config.photoID { photos.insert(p) }
        for p in photos { PhotoStore.delete(p) }
    }

    // MARK: Nap and test

    var napMinutes: Int { FoilDefaults.napMinutes(forDistance: napDistance ?? 0) }

    func commitNap() {
        let config = FoilDefaults.nap(minutes: napMinutes, now: Date())
        store.upsert(config)
        napArmed = false
        napDistance = nil
        FoilHaptics.commit()
        Task {
            await AlarmScheduler.requestAuthorization()
            await AlarmScheduler.sync()
        }
        stage.redraw()
    }

    func cancelNap() {
        napArmed = false
        napDistance = nil
    }

    /// The chain a test runs: the touched (or next) alarm's, else the defaults.
    var testChain: [MissionStep] {
        if let id = touchedID, let c = store.config(id: id) { return c.missionSteps }
        if let next = nextAlarm { return next.config.missionSteps }
        return FoilTestChain.load(defaults: UserDefaults(suiteName: "foil.empty") ?? .standard)
    }

    func startTest() {
        FoilTestChain.save(testChain)
        testEnds = Date().addingTimeInterval(10)
        testSimulated = false
        FoilHaptics.commit()
        let ends = testEnds!
        Task {
            do {
                await AlarmScheduler.requestAuthorization()
                try await AlarmScheduler.scheduleTestAlarm(in: max(ends.timeIntervalSinceNow, 1))
            } catch {
                // The simulator can't schedule AlarmKit alarms: prove the chain locally instead.
                testSimulated = true
            }
        }
        Task {
            // The countdown on the lip is the truth: end exactly when it reads 0.
            try? await Task.sleep(for: .seconds(max(ends.timeIntervalSinceNow, 0)))
            guard testEnds == ends else { return }
            testEnds = nil
            if testSimulated { AlarmScheduler.beginMission(configID: nil) }
        }
    }

    func cancelTest() {
        testEnds = nil
        AlarmScheduler.cancelTestAlarm()
        FoilHaptics.slip()
    }

    // MARK: History

    /// Moves the hinge to the middle without moving the picture: the pan absorbs the difference
    /// (x' = a + pan + cos θ · (x − a)), and then springs back to zero.
    private func recentre() {
        let a = stage.pose.anchor, c = CGPoint(x: size.width / 2, y: size.height / 2)
        let k = 1 - cos(stage.pose.turn)
        stage.set { $0.anchor = c; $0.pan.width += (a.x - c.x) * k }
    }

    func turnOver() {
        stage.set { $0.anchor = CGPoint(x: size.width / 2, y: size.height / 2) }
        mode = .history
        stage.settle(response: 0.6) { $0.turn = .pi }
    }

    func turnBack() {
        stage.set { $0.anchor = CGPoint(x: size.width / 2, y: size.height / 2) }
        mode = .face
        stage.settle(response: 0.6) { $0.turn = 0 }
    }

    func openChain() {
        guard draft != nil else { return }
        mode = .chain
        FoilHaptics.knock()
        stage.settle(response: 0.6) { $0.scale = 64 / max(self.layout.pointsPerMinute, 0.1) / 6; $0.pitch = 0.05 }
    }

    func closeChain() {
        mode = .making
        followDraft(animated: true)
    }
}
