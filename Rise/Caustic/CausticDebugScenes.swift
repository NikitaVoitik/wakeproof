import SwiftUI

/// Launches every Caustic Chamber screen and moment directly for the design
/// eval (`-RiseScene <name>`; evals/ui-council/capture.py). Debug builds only.
@MainActor
enum CausticDebugScenes {
    static let names = [
        "home", "home-empty", "bench", "bench-echo", "bench-sockets", "bench-iris", "turret", "closeup",
        "inscribe", "etch", "obscura", "slit", "loupe", "loupe-empty", "nap", "create", "delete", "ember", "fuse",
        "archive", "archive-pop", "mission", "mission-preview", "finale", "caustic-finale-check", "finale-escaped", "emergency", "check",
    ]

    static func apply(scene: CausticScene, store: AlarmStore) {
        #if DEBUG
        guard let name = DebugScene.name else { return }
        let defaults = UserDefaults.standard
        let target = DebugScene.configID.flatMap(store.config(id:)) ?? store.configs.first
        let live = store.activeSessions().first?.0

        // Missions present on frame 0 (same contract as the shared ContentView).
        switch name {
        case "mission", "finale", "emergency", "caustic-finale", "caustic-finale-check", "finale-escaped":
            if let live { store.pendingMission = PendingMission(configID: live.id, steps: live.missionSteps, startAt: DebugScene.chainStep) }
            else if let target { store.pendingMission = PendingMission(configID: target.id, steps: target.missionSteps, startAt: DebugScene.chainStep, preview: true) }
            scene.missionT.value = 1; scene.missionT.target = 1
            return
        case "mission-preview":
            if let target { store.pendingMission = PendingMission(configID: target.id, steps: target.missionSteps, preview: true) }
            scene.missionT.value = 1; scene.missionT.target = 1
            return
        case "check":
            if let id = live?.id ?? target?.id { store.pendingMission = PendingMission(configID: id, steps: [], isCheck: true) }
            scene.missionT.value = 1; scene.missionT.target = 1
            return
        default: break
        }

        Task { @MainActor in
            // Wait for the first layout so the camera has a viewport.
            for _ in 0..<40 where scene.size == .zero { try? await Task.sleep(for: .milliseconds(25)) }
            guard let target else {
                if name == "archive" || name == "archive-pop" { open(scene: scene, store: store, pop: name == "archive-pop") }
                return
            }
            let minute = Double(target.hour * 60 + target.minute)
            switch name {
            case "bench", "bench-echo", "bench-sockets", "bench-iris", "turret", "closeup", "inscribe", "etch", "obscura", "slit", "fuse":
                scene.enterBench(target.id)
                let station: CausticBenchStation? = switch name {
                case "bench-echo": .echo
                case "bench-sockets", "turret", "closeup", "etch", "obscura", "slit": .sockets
                case "bench-iris": .iris
                default: nil
                }
                if let station { scene.pan.target = station.dx }
                try? await Task.sleep(for: .milliseconds(700))
                let typing = target.missions.firstIndex { $0.kind == .typing } ?? 0
                let photo = target.missions.firstIndex { $0.kind == .photo } ?? 0
                let scan = target.missions.firstIndex { $0.kind == .scan } ?? 0
                switch name {
                case "turret": scene.setFocus(.turret(min(target.missions.count, 3)))
                case "closeup": scene.setFocus(.closeUp(0))
                case "inscribe": scene.setFocus(.inscribe)
                case "etch": scene.setFocus(.etch(typing))
                case "obscura":
                    scene.setFocus(.obscura(photo))
                    if defaults.bool(forKey: "RiseTorch") { try? await Task.sleep(for: .milliseconds(400)); scene.toggleTorch() }
                case "slit": scene.setFocus(.slit(scan))
                case "fuse":
                    // The flint struck: a 10-second fuse burning toward a test alarm (not scheduled).
                    // RiseFuseFrozen holds it at that many seconds so captures never race the timer.
                    if defaults.object(forKey: "RiseFuseFrozen") != nil { scene.fuseFrozenLeft = defaults.double(forKey: "RiseFuseFrozen") }
                    scene.fuseEnd = Date().addingTimeInterval(scene.fuseFrozenLeft ?? (defaults.object(forKey: "RiseFuseLeft") == nil ? 7 : defaults.double(forKey: "RiseFuseLeft")))
                default: break
                }
            case "loupe", "loupe-empty":
                // The vernier loupe: dialling slowly around the prism's minute (≥ 12×,
                // and ≥ 14 pt per minute even when dialled into an empty stretch).
                let m = name == "loupe" ? Int(minute) + 2 : (Int(minute) + 190) % 1440
                let others = store.configs.filter { $0.id != target.id }.map { Double($0.hour * 60 + $0.minute) }
                let density = CausticTimeManifold(anchors: others).density(Double(m))
                let gain = CausticTimeManifold.loupeGain(density: density, scale: 1)
                scene.draft[target.id] = m
                scene.loupeMinute = Double(m)
                if name == "loupe-empty" { scene.centre(on: Double(m)) }
                scene.loupe.value = gain; scene.loupe.target = gain
            case "nap":
                let minutes = defaults.object(forKey: "RiseNapMinutes") == nil ? 30 : defaults.integer(forKey: "RiseNapMinutes")
                let pull = CausticNap.threshold + Double(minutes - 10) * CausticNap.pointsPerMinute + 1
                scene.napPull.value = pull; scene.napPull.target = pull
                scene.napMinutes = minutes
            case "create":
                // Long press on empty obsidian: the meniscus rising out of the floor.
                var c = AlarmConfig()
                let m = (Int(minute) + 210) % 1440 / 5 * 5
                c.hour = m / 60; c.minute = m % 60; c.weekdays = []; c.missions = []; c.enabled = true
                scene.embryo = c
                scene.rise[c.id] = { var s = CausticSpring(0, omega: 9); s.target = 0.7; return s }()
                scene.tip[c.id] = CausticSpring(0, omega: 13)
                scene.centre(on: Double(m))
                scene.heatPoint = CGPoint(x: scene.size.width / 2, y: scene.size.height / 2)
                scene.heat.value = 0.2; scene.heat.target = 1
            case "delete":
                // A prism dragged down into the front gutter, stress fractures spreading.
                scene.centre(on: minute)
                scene.dragLift[target.id] = Double(scene.size.height) * 0.32
                scene.gutterStress = 0.82
            case "ember":
                scene.centre(on: minute)
                try? await Task.sleep(for: .milliseconds(500))
                scene.deletePrism(target.id, at: CGPoint(x: scene.size.width / 2, y: scene.size.height * 0.62))
                if let e = scene.ember { scene.ember = (e.config, e.point, Date().addingTimeInterval(120)) }
            case "archive", "archive-pop":
                open(scene: scene, store: store, pop: name == "archive-pop")
            default: break
            }
            scene.animate()
        }
        #endif
    }

    private static func open(scene: CausticScene, store: AlarmStore, pop: Bool) {
        scene.openArchive()
        guard pop else { return }
        let records = Array(store.state.history.reversed())
        let index = min(records.count - 1, UserDefaults.standard.object(forKey: "RisePlate") == nil ? 2 : UserDefaults.standard.integer(forKey: "RisePlate"))
        guard index >= 0 else { return }
        scene.popped = records[index].id
        scene.popT.value = 0; scene.popT.target = 1
    }
}
