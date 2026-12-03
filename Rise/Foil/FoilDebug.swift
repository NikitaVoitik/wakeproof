import Foundation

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
