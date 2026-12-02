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
                sheet.stage.set { $0.anchor = CGPoint(x: size.width * 0.5, y: size.height * 0.45) }
                sheet.settleEdge()
            case "foil-roll":
                // Frozen part-way through the edge roll (the two-finger gesture can't be driven).
                sheet.stage.set { $0.anchor = CGPoint(x: size.width * 0.5, y: size.height * 0.45) }
                sheet.freezeRoll(DebugScene.double("RiseRoll") ?? 0.45)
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
            case "foil-splay":
                if let first { sheet.splayFinger = sheet.stage.screen(sheet.dentPoint(first)); sheet.touchedID = first.id }
                sheet.stage.redraw()
            case "foil-ridge":
                sheet.touchedID = first?.id
                sheet.stage.redraw()
            case "foil-scrub":
                sheet.scrubDay = 2
                sheet.stage.redraw()
            case "foil-make", "foil-make-minutes", "foil-leaves":
                sheet.startMaking(at: CGPoint(x: size.width * 0.42, y: size.height * 0.5), isNew: true)
                if scene == "foil-make-minutes" { sheet.minutesOpen = true; sheet.followDraft(animated: true) }
                if scene == "foil-leaves" {
                    sheet.leavesOpen = true
                    sheet.updateDraft { $0.config.weekdays = [.monday, .wednesday, .friday]; $0.config.label = "First train" }
                }
            case "foil-edit", "foil-off", "foil-loose", "foil-chain", "foil-sample", "foil-peel", "foil-label", "foil-insert", "foil-chain-photo", "foil-chain-open":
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
                if ["foil-chain", "foil-sample", "foil-insert", "foil-chain-photo", "foil-chain-open"].contains(scene) { sheet.openChain() }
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
            case "foil-history", "foil-history-trace":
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
        default: break
        }
        #endif
    }
}
