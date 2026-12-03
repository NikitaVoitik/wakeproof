import Foundation
import QuartzCore
import SwiftUI

/// Opens a Foil scene for screenshots (`-RiseScene foil-…`), debug builds only.
@MainActor
enum FoilDebug {
    static func apply(to sheet: FoilSheet) {
        #if DEBUG
        guard let scene = DebugScene.name, scene.hasPrefix("foil-") else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            let store = sheet.store
            let first = DebugScene.configID.flatMap(store.config(id:)) ?? store.configs.first
            let size = sheet.size
            switch scene {
            case "foil-edge":
                sheet.settleEdge()
            case "foil-roll":
                // Frozen part-way through the edge roll (the two-finger gesture can't be driven).
                sheet.freezeRoll(DebugScene.double("RiseRoll") ?? 0.5)
            case "foil-roll-contact":
                // The thumb planted on the featured contact itself, the second finger halfway.
                let c = sheet.stage.screen(sheet.rollContact)
                sheet.freezePlantedRoll(thumb: c, DebugScene.double("RiseRoll") ?? 0.5)
            case "foil-roll-gesture":
                // The production path, not a set pose: a thumb lands on the saved 06:43 ridge (its
                // pick lands on that ridge), then a second finger on the dated edge claims the roll
                // and drags it part-way. Both fingers stay down.
                guard let c = first else { break }
                sheet.pressIdents()
                let thumbAt = sheet.stage.screen(sheet.dentPoint(c))
                let edgeAt = CGPoint(x: size.width - 18, y: size.height * 0.55)
                let thumb = ObjectIdentifier(Fingers.thumb), roller = ObjectIdentifier(Fingers.roller)
                func t(_ id: ObjectIdentifier, _ phase: FoilTouch.Phase, _ p: CGPoint, _ time: TimeInterval) -> FoilTouch {
                    FoilTouch(id: id, phase: phase, location: p, radius: 21, timestamp: time, coalesced: [])
                }
                sheet.handle(t(thumb, .began, thumbAt, 0))
                if let ident = sheet.pickIdent(of: c.id) { sheet.resolvePick(ident, track: thumb) }
                try? await Task.sleep(for: .milliseconds(200))
                sheet.handle(t(roller, .began, edgeAt, 0.2))
                let drag = (DebugScene.double("RiseRoll") ?? 0.6) * 240
                for k in 1...12 {
                    sheet.handle(t(roller, .moved, CGPoint(x: edgeAt.x - drag * Double(k) / 12, y: edgeAt.y), 0.2 + Double(k) * 0.03))
                    try? await Task.sleep(for: .milliseconds(30))
                }
            case "foil-seal-coverage":
                // Just sealed, AlarmKit having accepted the main alarm and two of its three backups.
                if let c = store.configs.first, var s = WakePlanner.freshSession(for: c, after: Date()) {
                    s.armed = [0: s.backupDate(0), 1: s.backupDate(1)]
                    sheet.sealCoverage = FoilSheet.sealLine(c, mainArmed: true, session: s, now: Date())
                }
            case "foil-roll-back":
                // Out to the edge and back: the clock must come back whole.
                sheet.settleEdge()
                try? await Task.sleep(for: .milliseconds(900))
                sheet.settleFace()
            case "foil-roll-planted":
                // An off-centre thumb planted, the second finger part-way through the roll.
                sheet.freezePlantedRoll(thumb: CGPoint(x: size.width * 0.27, y: size.height * 0.56), DebugScene.double("RiseRoll") ?? 0.6)
            case "foil-pin-minutes":
                // An off-centre thumb holding the contact while the hour is open, three detents down.
                let thumb = CGPoint(x: size.width * 0.2, y: size.height * 0.36)
                sheet.startMaking(at: thumb, isNew: true)
                sheet.minutesOpen = true
                sheet.nudge(3)
                sheet.shownTouches = [thumb]
            case "foil-splay-tuesday":
                // Tuesday picked where First train and Bins out share their 06:43 root: the root stays,
                // the two Tuesday tips fan apart, each name led to its own; Monday's fold stays still.
                if let bins = store.configs.first(where: { $0.label == "Bins out" }),
                   let train = store.configs.first(where: { $0.label == "First train" }),
                   let tuesday = (0..<7).first(where: { sheet.dayMask(bins) & (1 << $0) != 0 }) {
                    sheet.touchedID = bins.id
                    sheet.touchedDay = tuesday
                    sheet.splayFinger = sheet.deformedTip(train, day: tuesday)
                }
                sheet.stage.redraw()
            case "foil-dense-fan", "foil-dense-fan-right":
                // Astra's round-10 case: edge-on, Tuesday's twenty 06:43 alarms at the root; the finger
                // opens the fan there, then walks along the row to one end.
                sheet.settleEdge()
                try? await Task.sleep(for: .milliseconds(1400))
                if let c = first, let tuesday = (0..<7).first(where: { sheet.dayMask(c) & (1 << $0) != 0 }) {
                    sheet.touchedID = c.id
                    sheet.touchedDay = tuesday
                    let root = sheet.deformedTip(c, day: tuesday)
                    sheet.splayFinger = root
                    _ = sheet.fan()
                    let end = scene == "foil-dense-fan" ? 28 : size.width - 28
                    var x = root.x
                    while abs(x - end) > 0.5 {
                        x += max(min(end - x, 4), -4)
                        sheet.splayFinger = CGPoint(x: x, y: root.y)
                        _ = sheet.fan()
                    }
                    sheet.shownTouches = [CGPoint(x: end, y: root.y)]
                }
                sheet.stage.redraw()
            case "foil-splay":
                if let first { sheet.splayFinger = sheet.stage.screen(sheet.dentPoint(first)); sheet.touchedID = first.id }
                sheet.stage.redraw()
            case "foil-ridge", "foil-ridge-coverage":
                sheet.touchedID = first?.id
                sheet.stage.redraw()
            case "foil-scrub":
                sheet.scrubDay = 2
                sheet.stage.redraw()
            case "foil-label-high", "foil-label-low":
                // Typing the label from a hold high on the glass, and from one low enough that the
                // keyboard covers the held point: the face reaches the keys either way.
                let high = scene == "foil-label-high"
                sheet.startMaking(at: CGPoint(x: size.width * 0.42, y: size.height * (high ? 0.3 : 0.74)), isNew: true)
                sheet.updateDraft { d in
                    d.config.label = "First train"
                    d.config.weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
                }
            case "foil-make", "foil-make-minutes", "foil-leaves":
                sheet.startMaking(at: CGPoint(x: size.width * 0.42, y: size.height * 0.5), isNew: true)
                if scene == "foil-make-minutes" { sheet.minutesOpen = true; sheet.followDraft(animated: true) }
                if scene == "foil-leaves" {
                    sheet.leavesOpen = true
                    sheet.updateDraft { $0.config.weekdays = [.monday, .wednesday, .friday]; $0.config.label = "First train" }
                }
            case "foil-edit", "foil-off", "foil-loose", "foil-chain", "foil-sample", "foil-peel", "foil-label", "foil-insert", "foil-chain-photo", "foil-chain-open",
                 "foil-chain-turned", "foil-chain-lift", "foil-chain-full", "foil-chain-carry", "foil-chain-scan":
                guard let first else { return }
                sheet.edit(first)
                try? await Task.sleep(for: .milliseconds(500))
                if scene == "foil-off" { sheet.setShim(true) }
                if scene == "foil-loose" { sheet.erase() }
                if scene == "foil-chain-photo" {
                    sheet.updateDraft { d in
                        if !d.config.missions.contains(where: { $0.kind == .photo }) { d.config.missions.append(MissionStep(kind: .photo)) }
                    }
                }
                if scene == "foil-chain-full" {
                    // Four layers and a 30-minute check: the fold's caption still clear of its stroke.
                    sheet.updateDraft { d in
                        d.config.missions = [MissionStep(kind: .math), MissionStep(kind: .photo), MissionStep(kind: .walk, difficulty: .easy),
                                             MissionStep(kind: .scan)]
                        d.config.wakeCheckMinutes = 30
                    }
                }
                if scene == "foil-chain-carry" { sheet.updateDraft { $0.config.wakeCheckMinutes = 30 } }
                if scene == "foil-chain-scan" {
                    sheet.updateDraft { d in
                        d.config.missions = [MissionStep(kind: .scan), MissionStep(kind: .math)]
                        if let code = FoilCode.standIn() { d.config.register(code) }
                    }
                }
                if scene.hasPrefix("foil-chain") || ["foil-sample", "foil-insert"].contains(scene) { sheet.openChain() }
            case "foil-spent":
                guard var c = store.configs.last else { return }
                c.weekdays = []
                c.enabled = false
                c.oneShotDate = Date().addingTimeInterval(-86400)
                c.label = "Dentist"
                sheet.edit(c)
                sheet.setShim(false)
            case "foil-nap":
                sheet.napArmed = true
                sheet.napDistance = 45
            case "foil-test":
                sheet.startTest()
            case "foil-history", "foil-history-trace", "foil-history-restart":
                sheet.turnOver()
            case _ where scene.hasPrefix("foil-demo-"):
                await FoilDemo(sheet: sheet).run(scene)
            default: break
            }
        }
        #endif
    }

    /// The morning scenes: present the mission chain or the check.
    static func applyMorning(store: AlarmStore) {
        #if DEBUG
        guard let scene = DebugScene.name else { return }
        let live = store.activeSessions().first?.0 ?? store.configs.first { store.session(for: $0.id) != nil }
        switch scene {
        case "mission", "finale", "foil-emergency":
            if let live {
                store.pendingMission = PendingMission(configID: live.id, steps: live.missionSteps, startAt: DebugScene.chainStep)
            }
        case "check":
            if let live { store.pendingMission = PendingMission(configID: live.id, steps: [], isCheck: true) }
        case "foil-two-mornings":
            // Two open mornings: open the second (Swimming, silent and unfinished) the real way,
            // then turn to Week. Its crease and the reserved strip stay bound to it.
            store.settle(now: Date())
            let open = store.state.openMornings(at: Date())
            if open.count > 1 {
                let second = open[1]
                AlarmScheduler.beginMission(configID: second.id, morning: second.session.key(second.id))
                store.pendingMission = nil
            }
        case "foil-cold-open", "foil-morning-partial":
            // The real launch path: settled synchronously, then routed to the open morning.
            store.settle(now: Date())
            AlarmScheduler.beginMission(configID: nil, morning: store.state.entry(at: Date())?.morning)
        default: break
        }
        #endif
    }
}

#if DEBUG
/// Stand-in touch identities for scenes that drive the real touch path.
@MainActor
private enum Fingers {
    static let thumb = NSObject()
    static let roller = NSObject()
}
#endif

#if DEBUG
/// Scripted demo films (`-RiseScene foil-demo-…`): timed touch streams fed through the sheet's own
/// touch path (`sheet.handle`), slow enough to follow, with each fingertip drawn on the glass. Where a
/// control is a SwiftUI gesture (the weekday leaves, Every week), the fingertip is drawn on it and the
/// control's own action runs. Debug builds only; nothing here exists in a release build.
@MainActor
private final class FoilDemo {
    let sheet: FoilSheet
    private var down: [Int: (obj: NSObject, at: CGPoint)] = [:]
    private let t0 = CACurrentMediaTime()

    init(sheet: FoilSheet) { self.sheet = sheet }

    private var clock: TimeInterval { CACurrentMediaTime() - t0 }
    private var size: CGSize { sheet.size }

    private func send(_ k: Int, _ phase: FoilTouch.Phase, _ p: CGPoint, radius: CGFloat = 21) {
        guard let obj = down[k]?.obj else { return }
        sheet.handle(FoilTouch(id: ObjectIdentifier(obj), phase: phase, location: p, radius: radius, timestamp: clock,
                               coalesced: phase == .moved ? [(p, radius, clock)] : []))
    }

    private func show() { sheet.demoFingers = down.mapValues(\.at) }

    func wait(_ s: Double) async { try? await Task.sleep(for: .milliseconds(Int(s * 1000))) }

    /// A fingertip lands (through the touch path unless `drawnOnly`).
    func land(_ k: Int, _ p: CGPoint, drawnOnly: Bool = false) {
        down[k] = (NSObject(), p)
        show()
        if !drawnOnly { send(k, .began, p) }
    }

    /// Slides a fingertip to `to` over `seconds` (eased), 60 moves a second; stops early if `until` holds.
    func slide(_ k: Int, to: CGPoint, over seconds: Double, drawnOnly: Bool = false, radius: CGFloat = 21,
               until: (() -> Bool)? = nil) async {
        guard let from = down[k]?.at else { return }
        let steps = max(Int(seconds * 60), 1)
        for i in 1...steps {
            let f = Double(i) / Double(steps)
            let e = f * f * (3 - 2 * f)
            let p = CGPoint(x: from.x + (to.x - from.x) * e, y: from.y + (to.y - from.y) * e)
            down[k]?.at = p
            show()
            if !drawnOnly { send(k, .moved, p, radius: radius) }
            if until?() == true { return }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    /// Steps a fingertip by `delta` per move (at `perSecond` moves a second) until `until` holds.
    func creep(_ k: Int, by delta: CGVector, perSecond: Double = 30, limit: Int = 400, until: () -> Bool) async {
        for _ in 0..<limit {
            if until() { return }
            guard let at = down[k]?.at else { return }
            let p = CGPoint(x: at.x + delta.dx, y: at.y + delta.dy)
            down[k]?.at = p
            show()
            send(k, .moved, p)
            try? await Task.sleep(for: .milliseconds(Int(1000 / perSecond)))
        }
    }

    func lift(_ k: Int, drawnOnly: Bool = false) {
        guard let at = down[k]?.at else { return }
        if !drawnOnly { send(k, .ended, at) }
        down[k] = nil
        show()
    }

    /// A drawn tap on a SwiftUI control: the fingertip comes down on it, its action runs, it lifts.
    func tap(_ p: CGPoint, _ action: () -> Void) async {
        land(9, p, drawnOnly: true)
        await wait(0.3)
        action()
        await wait(0.3)
        lift(9, drawnOnly: true)
    }

    func run(_ scene: String) async {
        let lead = DebugScene.double("RiseDemoLead") ?? 2.5
        await wait(lead)
        switch scene {
        case "foil-demo-roll": await roll()
        case "foil-demo-make": await make()
        case "foil-demo-splay": await splay()
        case "foil-demo-edit": await edit()
        default: break
        }
    }

    // MARK: Scenes

    /// A thumb on the 06:43 ridge; a second finger rolls the dated edge in, the week opens edge-on
    /// around the thumb, holds, and rolls back to the clock.
    func roll() async {
        guard let c = sheet.store.configs.first else { return }
        sheet.pressIdents()
        let thumbAt = sheet.stage.screen(sheet.dentPoint(c))
        land(0, thumbAt)
        if let ident = sheet.pickIdent(of: c.id), let obj = down[0]?.obj { sheet.resolvePick(ident, track: ObjectIdentifier(obj)) }
        await wait(1.1)
        let edgeAt = CGPoint(x: size.width - 18, y: size.height * 0.6)
        land(1, edgeAt)
        await wait(0.35)
        await slide(1, to: CGPoint(x: edgeAt.x - 200, y: edgeAt.y + 6), over: 3.4)
        await wait(DebugScene.double("RiseDemoHold") ?? 4.0)
        await slide(1, to: edgeAt, over: 2.8)
        await wait(0.3)
        lift(1)
        await wait(1.0)
        lift(0)
    }

    /// Hold a bare spot, sweep the hours back to 6, pull down into the minutes, step to :43, lift the
    /// thumb, turn Every week, slip in Mon Wed Fri, then press Set with a small leftward skid and lift.
    func make() async {
        let layout = sheet.layout
        // A point whose own minute (rounded to five) is 09:45: three hours' sweep from 06:45.
        let anchor = CGPoint(x: size.width * 0.38, y: layout.y(minute: 9 * 60 + 45))
        land(0, anchor)
        await wait(1.3)   // the 420 ms hold opens the draft under the thumb
        guard sheet.draft != nil else { lift(0); return }
        let moverAt = CGPoint(x: size.width * 0.8, y: anchor.y + 120)
        land(1, moverAt)
        await wait(0.5)
        // Sweep left at a deliberate pace until the hour reads 6.
        await creep(1, by: CGVector(dx: -1.4, dy: 0), perSecond: 45) { (self.sheet.draft?.minuteOfDay ?? 0) / 60 <= 6 }
        await wait(0.8)
        // Pull down: the hour opens into its minutes.
        await creep(1, by: CGVector(dx: 0, dy: 2.2), perSecond: 45) { self.sheet.minutesOpen }
        await wait(1.0)
        // One minute per 12 pt: down to :43.
        await creep(1, by: CGVector(dx: 0, dy: 0.8), perSecond: 30) { (self.sheet.draft?.minuteOfDay ?? 0) % 60 <= 43 }
        await wait(1.0)
        lift(1)
        await wait(0.6)
        lift(0)   // the contact stays latched
        await wait(1.2)
        // Every week, then Monday, Wednesday and Friday's leaves.
        let edgeTop = sheet.safeTop + 90, edgeBottom = size.height - sheet.safeBottom - 150
        let step = (edgeBottom - edgeTop) / 14
        await tap(CGPoint(x: size.width - 24, y: edgeBottom + 64)) {
            withAnimation(.snappy) { sheet.leavesOpen = true }
            FoilHaptics.knock()
        }
        await wait(1.0)
        for day in [Weekday.monday, .wednesday, .friday] {
            let cal = Calendar.current
            let d = (0..<7).first { cal.component(.weekday, from: sheet.startOfDay($0)) == day.rawValue } ?? 0
            let hinge = CGPoint(x: size.width - 48, y: edgeTop + (CGFloat(d) + 0.5) * step)
            await tap(CGPoint(x: hinge.x - 54, y: hinge.y + 4)) {
                sheet.updateDraft { $0.config.weekdays.insert(day) }
                sheet.datePrompt = false
                FoilHaptics.knock()
            }
            await wait(0.7)
        }
        await wait(0.8)
        // Set: press the original dent, the thumb skids a little left as it lifts.
        guard let draft = sheet.draft else { return }
        let a = sheet.stageAnchor(draft)
        land(2, a)
        await wait(0.9)
        await slide(2, to: CGPoint(x: a.x - 9, y: a.y + 1.5), over: 0.35, radius: 17)
        lift(2)
    }

    /// Two alarms share Tuesday 06:43: a finger approaches their shared root and they fan apart.
    func splay() async {
        let store = sheet.store
        guard let bins = store.configs.first(where: { $0.label == "Bins out" }),
              let train = store.configs.first(where: { $0.label == "First train" }),
              let tuesday = (0..<7).first(where: { sheet.dayMask(bins) & (1 << $0) != 0 }) else { return }
        sheet.pressIdents()
        let root = sheet.deformedTip(train, day: tuesday)
        let start = CGPoint(x: root.x - 110, y: root.y + 70)
        land(0, start)
        await slide(0, to: CGPoint(x: root.x - 40, y: root.y + 25), over: 0.5)
        await slide(0, to: CGPoint(x: root.x - 6, y: root.y + 4), over: 1.6)
        await wait(1.8)
        await slide(0, to: CGPoint(x: root.x + 30, y: root.y - 4), over: 1.4)
        await wait(1.4)
        await slide(0, to: CGPoint(x: root.x - 20, y: root.y + 6), over: 1.4)
        await wait(1.2)
        lift(0)
    }

    /// Take hold of the saved 06:43 ridge: the hold opens it for editing under the thumb.
    func edit() async {
        guard let c = sheet.store.configs.first else { return }
        sheet.pressIdents()
        let at = sheet.stage.screen(sheet.dentPoint(c))
        land(0, at)
        if let ident = sheet.pickIdent(of: c.id), let obj = down[0]?.obj { sheet.resolvePick(ident, track: ObjectIdentifier(obj)) }
        await wait(1.4)
        lift(0)
    }
}
#endif

#if DEBUG
/// Demo films (`-RiseDemoArmed YES`): every real touch on the app's window drawn as a fingertip,
/// so taps sent from outside the app read on video. Reads touches only; never claims or delays one.
struct FoilDemoTouches: UIViewRepresentable {
    func makeUIView(context: Context) -> Host { Host() }
    func updateUIView(_ v: Host, context: Context) {}

    final class Host: UIView {
        private var recognizer: Reader?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            recognizer?.view?.removeGestureRecognizer(recognizer!)
            recognizer = nil
            guard DebugScene.demoArmed, let window else { return }
            let r = Reader()
            window.addGestureRecognizer(r)
            recognizer = r
        }
    }

    final class Reader: UIGestureRecognizer, UIGestureRecognizerDelegate {
        private var dots: [ObjectIdentifier: CALayer] = [:]
        override init(target: Any? = nil, action: Selector? = nil) {
            super.init(target: target, action: action)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            delegate = self
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        private func dot() -> CALayer {
            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: 46, height: 46)
            l.cornerRadius = 23
            l.backgroundColor = UIColor.white.withAlphaComponent(0.2).cgColor
            l.borderColor = UIColor.white.withAlphaComponent(0.85).cgColor
            l.borderWidth = 1.6
            l.shadowColor = UIColor.black.cgColor
            l.shadowOpacity = 0.5
            l.shadowRadius = 6
            l.shadowOffset = .zero
            l.zPosition = 10_000
            return l
        }
        private func place(_ touches: Set<UITouch>) {
            guard let window = view as? UIWindow ?? view?.window else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            for t in touches {
                let id = ObjectIdentifier(t)
                let l = dots[id] ?? {
                    let l = dot(); window.layer.addSublayer(l); dots[id] = l
                    let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 1; a.duration = 0.12
                    l.add(a, forKey: "in")
                    return l
                }()
                l.position = t.location(in: window)
            }
            CATransaction.commit()
        }
        private func remove(_ touches: Set<UITouch>) {
            for t in touches {
                guard let l = dots.removeValue(forKey: ObjectIdentifier(t)) else { continue }
                CATransaction.begin()
                CATransaction.setCompletionBlock { l.removeFromSuperlayer() }
                let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 1; a.toValue = 0; a.duration = 0.35
                l.opacity = 0
                l.add(a, forKey: "out")
                CATransaction.commit()
            }
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { place(touches) }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { place(touches) }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            remove(touches)
            if dots.isEmpty { state = .failed }
        }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            remove(touches)
            if dots.isEmpty { state = .failed }
        }
    }
}
#endif
