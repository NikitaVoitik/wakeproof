import XCTest
@testable import Rise

/// Non-UI logic behind the Caustic Chamber: the time manifold, the physical
/// encodings of settings (echo cavity, iris rail, nap pull), the archive plate,
/// mission specs, gait verification and the backup fuse.
final class CausticModelTests: XCTestCase {

    // MARK: Time manifold

    func testManifoldIsMonotoneAndInvertible() {
        let m = CausticTimeManifold(anchors: [345, 360, 420])
        var last = -1.0
        for minute in stride(from: 0.0, through: 1439, by: 7) {
            let p = m.position(minute)
            XCTAssertGreaterThan(p, last)
            last = p
            XCTAssertEqual(m.minute(at: p), minute, accuracy: 0.05)
        }
    }

    func testLensStretchesTimeAroundAlarms() {
        let m = CausticTimeManifold(anchors: [360])
        // 15 minutes next to an alarm take far more floor than 15 minutes at 15:00.
        let near = m.position(375) - m.position(360)
        let empty = m.position(915) - m.position(900)
        XCTAssertGreaterThan(near, empty * 4)
        XCTAssertEqual(m.density(900), m.base, accuracy: 0.01)
    }

    func testLoupeMagnifiesTwelveTimes() {
        let plain = CausticTimeManifold(anchors: [])
        let loupe = CausticTimeManifold(anchors: [], loupe: (600, 12))
        XCTAssertEqual(loupe.density(600) / plain.density(600), 12, accuracy: 0.1)
        XCTAssertEqual(loupe.density(700), plain.density(700), accuracy: 0.001)
    }

    func testCyclicDistanceWrapsAcrossMidnight() {
        XCTAssertEqual(CausticTimeManifold.cyclic(1430, 10), 20)
        XCTAssertEqual(CausticTimeManifold.cyclic(10, 1430), -20)
        XCTAssertEqual(CausticTimeManifold.wrap(1450), 10)
        XCTAssertEqual(CausticTimeManifold.wrap(-5), 1435)
    }

    func testOffsetTakesTheShortWayRound() {
        let m = CausticTimeManifold(anchors: [])
        XCTAssertGreaterThan(m.offset(of: 5, from: 1435), 0)
        XCTAssertLessThan(m.offset(of: 1435, from: 5), 0)
    }

    // MARK: Nesting

    func testOverlappingDaySpansNestIntoRows() {
        // M W F (0...4) and S S (5...6) share a row; T T (1...3) needs its own.
        XCTAssertEqual(CausticNesting.rows(for: [0...4, 5...6, 1...3]), [0, 0, 1])
        XCTAssertEqual(CausticNesting.rows(for: [0...6, 0...6, 0...6]), [0, 1, 2])
    }

    // MARK: Echo cavity, iris rail, nap

    func testEchoNotchesMapToBackups() {
        var c = AlarmConfig()
        CausticEcho.apply(notch: 0, to: &c)
        XCTAssertFalse(c.backupsUntilDone); XCTAssertEqual(c.backupCount, 0)
        XCTAssertEqual(CausticEcho.readout(for: c), "BACKUPS OFF")
        CausticEcho.apply(notch: 6, to: &c)
        c.backupIntervalMinutes = 2
        XCTAssertEqual(CausticEcho.readout(for: c), "×6 EVERY 2m")
        CausticEcho.apply(notch: 21, to: &c)
        XCTAssertTrue(c.backupsUntilDone)
        XCTAssertEqual(CausticEcho.notch(for: c), CausticEcho.infinityNotch)
        XCTAssertEqual(CausticEcho.readout(for: c), "∞ UNTIL DONE · EVERY 2m")
        CausticEcho.apply(notch: 99, to: &c)
        XCTAssertTrue(c.backupsUntilDone)
    }

    func testIrisRail() {
        XCTAssertEqual(CausticIrisRail.readout(minutes: 10), "CHECK +10m · 2m WINDOW")
        XCTAssertEqual(CausticIrisRail.readout(minutes: 0), "CHECK OFF")
        XCTAssertEqual(CausticIrisRail.clamp(1), 3)
        XCTAssertEqual(CausticIrisRail.clamp(45), 30)
    }

    func testNapPullSnapsToTenThenCountsMinutes() {
        XCTAssertNil(CausticNap.minutes(forPull: 5))
        XCTAssertEqual(CausticNap.minutes(forPull: CausticNap.threshold), 10)
        XCTAssertEqual(CausticNap.minutes(forPull: CausticNap.threshold + 20 * CausticNap.pointsPerMinute), 30)
        XCTAssertEqual(CausticNap.minutes(forPull: 10_000), 90)
    }

    // MARK: Archive plate

    private func record(up: TimeInterval?, rung: Int, outcome: WakeRecord.Outcome, check: WakeRecord.Check?) -> WakeRecord {
        let ring = Date(timeIntervalSince1970: 1_796_000_000)
        return WakeRecord(configID: UUID(), label: "Weekday wake", missions: [], ringAt: ring, startedAt: nil,
                          doneAt: up.map { ring.addingTimeInterval($0) }, backupsRung: rung, outcome: outcome,
                          checkMinutes: check == nil ? 0 : 10, check: check)
    }

    func testPlateEncodesTheMorning() {
        let brisk = CausticPlate.encode(record(up: 40, rung: 0, outcome: .done, check: .passed))
        let slow = CausticPlate.encode(record(up: 15 * 60, rung: 9, outcome: .done, check: .missed))
        XCTAssertLessThan(brisk.barLength, slow.barLength)
        XCTAssertGreaterThan(brisk.focus, slow.focus)
        XCTAssertEqual(brisk.seal, .sunRing)
        XCTAssertEqual(slow.seal, .eclipsed)
        XCTAssertEqual(slow.notches, 9)
        let shutter = CausticPlate.encode(record(up: 200, rung: 2, outcome: .escaped, check: nil))
        XCTAssertTrue(shutter.fractured)
        XCTAssertEqual(shutter.seal, CausticPlate.Seal.none)
        XCTAssertTrue(CausticPlate.encode(record(up: nil, rung: 14, outcome: .unfinished, check: nil)).unfinished)
    }

    func testPlateTelemetry() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let r = record(up: 198, rung: 1, outcome: .done, check: .passed)
        let text = CausticPlate.telemetry(r, calendar: cal)
        XCTAssertTrue(text.hasSuffix("(3m 18s) · 1 BACKUP · CHECK PASSED"), text)
        XCTAssertEqual(CausticPlate.duration(52), "52s")
        XCTAssertEqual(CausticPlate.duration(3840), "1h 04m")
    }

    // MARK: Mission specs

    func testSpecsEscalateWithDifficulty() {
        func spec(_ k: MissionKind, _ d: Difficulty) -> CausticSpec { CausticSpec(MissionStep(kind: k, difficulty: d)) }
        XCTAssertEqual(spec(.shake, .easy).shakeTarget, 15)
        XCTAssertEqual(spec(.shake, .hard).shakeTarget, 60)
        XCTAssertEqual(spec(.walk, .normal).walkSteps, 25)
        XCTAssertEqual(spec(.order, .hard).orderCount, 20)
        XCTAssertEqual(spec(.none, .easy).holdSeconds, 5)
        XCTAssertTrue(spec(.none, .hard).holdDrifts)
        XCTAssertTrue(spec(.typing, .hard).typingStrict)
        XCTAssertTrue(spec(.scan, .easy).scanAnyCode)
        XCTAssertGreaterThan(spec(.photo, .easy).photoThreshold, spec(.photo, .hard).photoThreshold)
        XCTAssertEqual(CausticSpec.turretOrder.count, 9)
        XCTAssertEqual(Set(CausticSpec.turretOrder).count, 9)
    }

    func testEquationsAnswerThemselves() {
        var rng = SplitMix(seed: 1)
        for d in [Difficulty.easy, .normal, .hard] {
            for _ in 0..<200 {
                let e = CausticEquation.random(d, using: &rng)
                XCTAssertGreaterThanOrEqual(e.answer, 0, e.text)
            }
        }
        let hard = CausticEquation.random(.hard, using: &rng)
        XCTAssertTrue(hard.text.contains("×") && hard.text.contains("+"))
    }

    func testTypingComparison() {
        XCTAssertTrue(CausticPhrases.matches("a", "A", strict: false))
        XCTAssertFalse(CausticPhrases.matches("a", "A", strict: true))
        XCTAssertFalse(CausticPhrases.mustType(",", strict: false))
        XCTAssertTrue(CausticPhrases.mustType(",", strict: true))
        XCTAssertEqual(CausticPhrases.phrase(for: CausticSpec(MissionStep(kind: .typing, difficulty: .easy)), custom: "  my own words "), "  my own words ")
    }

    // MARK: Gait

    private func gait(hz: Double, amplitude: Double) -> CausticGait {
        var g = CausticGait()
        for i in 0..<150 {
            let t = Double(i) / 50
            g.add(time: t, vertical: amplitude * sin(2 * .pi * hz * t))
        }
        return g
    }

    func testWalkingCadenceIsAccepted() {
        let g = gait(hz: 1.8, amplitude: 0.25)
        XCTAssertEqual(g.cadence ?? 0, 1.8, accuracy: 0.25)
        XCTAssertTrue(g.isWalking)
    }

    func testShakingAndStillnessAreRejected() {
        XCTAssertFalse(gait(hz: 6, amplitude: 1.2).isWalking)       // shaking in bed
        XCTAssertFalse(gait(hz: 1.8, amplitude: 0.01).isWalking)    // sensor noise
        XCTAssertFalse(CausticGait().isWalking)
    }

    // MARK: Fuse

    func testFuseCountsDownToTheNextBackup() {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let s = WakeSession(occurrence: now.addingTimeInterval(-240), backupsStart: now.addingTimeInterval(-180), count: 5, interval: 60)
        let text = CausticFuse.readout(session: s, now: now.addingTimeInterval(2))
        XCTAssertEqual(text, "NEXT BACKUP 00:58 · #5 OF 5")
        XCTAssertEqual(CausticFuse.remaining(session: s, now: now.addingTimeInterval(30), window: 60), 0.5, accuracy: 0.01)
        var open = s
        open.count = nil
        XCTAssertTrue(CausticFuse.readout(session: open, now: now)?.hasSuffix("· ∞") ?? false)
    }

    // MARK: Native per-alarm persistence (zero-mission chains, phrase, scan codes)

    private func tempDefaults() throws -> (UserDefaults, String) {
        let suite = "caustic.tests.\(UUID().uuidString)"
        return (try XCTUnwrap(UserDefaults(suiteName: suite)), suite)
    }

    func testEmptyChainRoundTripsButMissingKeyIsLegacyDefault() throws {
        var c = AlarmConfig()
        c.missions = []
        let data = try JSONEncoder().encode(c)
        XCTAssertEqual(try JSONDecoder().decode(AlarmConfig.self, from: data).missions, [])

        // No `missions` key at all (older builds): the single `mission`, else the default chain.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["missions"] = nil
        let bare = try JSONDecoder().decode(AlarmConfig.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(bare.missions, AlarmConfig.defaultMissions)
        json["mission"] = "walk"
        let legacy = try JSONDecoder().decode(AlarmConfig.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(legacy.missions, [MissionStep(kind: .walk)])
    }

    @MainActor
    func testEmptyChainSurvivesTheStore() throws {
        let (defaults, suite) = try tempDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AlarmStore(defaults: defaults)
        var c = AlarmConfig()
        c.missions = []
        store.upsert(c)
        XCTAssertEqual(AlarmStore(defaults: defaults).config(id: c.id)?.missions, [])
    }

    func testPhraseAndScanSequencePersistOnTheConfig() throws {
        var c = AlarmConfig()
        c.missions = [MissionStep(kind: .scan, difficulty: .hard), MissionStep(kind: .typing)]
        c.scanPayload = "A"
        c.typingPhrase = "coffee first"
        c.addScanCode("B")
        c.addScanCode("A")   // the first code isn't repeated
        c.addScanCode("C")
        c.addScanCode("D")   // keeps the newest two extras
        XCTAssertEqual(c.scanExtraCodes, ["C", "D"])
        let back = try JSONDecoder().decode(AlarmConfig.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back, c)
        XCTAssertEqual(back.scanSequence, ["A", "C", "D"])
        XCTAssertEqual(back.customPhrase, "coffee first")

        var normal = back
        normal.missions[0].difficulty = .normal
        XCTAssertEqual(normal.scanSequence, ["A"])
        normal.typingPhrase = "   "
        XCTAssertNil(normal.customPhrase)
        normal.scanPayload = nil
        XCTAssertEqual(normal.scanSequence, [])
    }

    @MainActor
    func testCausticExtrasSidecarMigratesOntoConfigsOnce() throws {
        let (defaults, suite) = try tempDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        var gate = AlarmConfig()           // saved by the old decoder: [] came back as the default
        gate.label = "gate"
        var changed = AlarmConfig()        // flagged empty, but another UI set a chain since
        changed.missions = [MissionStep(kind: .shake, difficulty: .hard)]
        var typed = AlarmConfig()
        typed.missions = [MissionStep(kind: .scan, difficulty: .hard), MissionStep(kind: .typing)]
        typed.scanPayload = "A"
        let seed = AlarmStore(defaults: defaults)
        [gate, changed, typed].forEach(seed.upsert)

        // Exactly what the retired `CausticExtras` wrote: JSONEncoder over [UUID: CausticExtra].
        struct OldExtra: Encodable { var phrase: String?; var extraCodes: [String] = []; var dawnGate: Bool? }
        let sidecar: [UUID: OldExtra] = [
            gate.id: OldExtra(dawnGate: true),
            changed.id: OldExtra(dawnGate: true),
            typed.id: OldExtra(phrase: "good morning", extraCodes: ["B", "C"]),
        ]
        defaults.set(try JSONEncoder().encode(sidecar), forKey: AlarmStore.legacyCausticExtrasKey)

        let store = AlarmStore(defaults: defaults)
        XCTAssertNil(defaults.data(forKey: AlarmStore.legacyCausticExtrasKey), "sidecar is retired")
        XCTAssertEqual(store.config(id: gate.id)?.missions, [])
        XCTAssertEqual(store.config(id: changed.id)?.missions, changed.missions)
        XCTAssertEqual(store.config(id: typed.id)?.typingPhrase, "good morning")
        XCTAssertEqual(store.config(id: typed.id)?.scanSequence, ["A", "B", "C"])

        // Persisted: a fresh load (no sidecar any more) still sees it.
        let again = AlarmStore(defaults: defaults)
        XCTAssertEqual(again.config(id: gate.id)?.missions, [])
        XCTAssertEqual(again.config(id: typed.id)?.typingPhrase, "good morning")
    }

    // MARK: TEST 10s (per-alarm test run)

    @MainActor
    func testTestAlarmCarriesTheAlarmItself() {
        var c = AlarmConfig()
        c.label = "Gym"
        c.missions = [MissionStep(kind: .photo), MissionStep(kind: .walk)]
        let r = AlarmScheduler.testAlarmRequest(for: c)
        XCTAssertEqual(r.title, "Test · Gym")
        XCTAssertEqual(r.button, "Mission")
        XCTAssertEqual(r.metadata.configID, c.id)
        XCTAssertEqual(r.metadata.mission, .photo)
        XCTAssertTrue(r.metadata.isTest)
        XCTAssertFalse(r.metadata.isBackup)

        var gate = c
        gate.missions = []
        XCTAssertEqual(AlarmScheduler.testAlarmRequest(for: gate).button, "I'm up")
        XCTAssertNil(AlarmScheduler.testAlarmRequest(for: nil).metadata.configID)
        XCTAssertTrue(AlarmScheduler.testAlarmRequest(for: nil).metadata.isTest)
    }

    func testMetadataFromOlderBuildsIsNotATest() throws {
        let m = try JSONDecoder().decode(RiseMetadata.self, from: Data(#"{"mission":"math","isBackup":true}"#.utf8))
        XCTAssertFalse(m.isTest)
        XCTAssertTrue(m.isBackup)
    }

    @MainActor
    func testTestRunOpensTheRealChainWithoutTouchingTheMorning() throws {
        let (defaults, suite) = try tempDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AlarmStore(defaults: defaults)
        var c = AlarmConfig()
        c.missions = [MissionStep(kind: .order, difficulty: .hard), MissionStep(kind: .typing)]
        store.upsert(c)
        var gate = AlarmConfig()
        gate.missions = []
        store.upsert(gate)
        let now = Date()
        store.mutate { s in
            s.sessions[c.id] = WakeSession(occurrence: now.addingTimeInterval(-60), backupsStart: now.addingTimeInterval(60), count: 5, interval: 60)
            s.scheduledMain[c.id] = c.mainSignature
            s.scheduledBackups[c.id] = [UUID(): now.addingTimeInterval(60)]
        }
        store.missionProgress[c.id] = 1
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let before = try encoder.encode(store.state)

        // Test: the alarm is frozen under the test's own identity (photo copies isolated), and
        // the test's mission is bound to no morning.
        let testID = UUID()
        FoilTestChain.saveSnapshot(c, id: testID, defaults: defaults, copy: { $0 })
        AlarmScheduler.beginTest(id: testID, store: store, defaults: defaults)
        let pending = try XCTUnwrap(store.pendingMission)
        XCTAssertTrue(pending.isTest)
        XCTAssertTrue(pending.isPractice)
        XCTAssertFalse(pending.preview)
        XCTAssertEqual(pending.testID, testID)
        XCTAssertNil(pending.configID, "a test never binds to the alarm's real morning")
        XCTAssertEqual(pending.steps, c.missions)
        XCTAssertEqual(pending.startAt, 0)

        AlarmScheduler.finishTest(id: testID, store: store)
        XCTAssertNil(store.pendingMission)
        XCTAssertEqual(try encoder.encode(store.state), before, "no history, session or schedule change")
        XCTAssertTrue(store.state.history.isEmpty)
        XCTAssertEqual(store.missionProgress[c.id], 1, "the real morning's progress is kept")

        // A zero-mission alarm tests its Dawn Gate.
        let gateTest = UUID()
        FoilTestChain.saveSnapshot(gate, id: gateTest, defaults: defaults, copy: { $0 })
        AlarmScheduler.beginTest(id: gateTest, store: store, defaults: defaults)
        XCTAssertEqual(store.pendingMission?.steps, gate.missionSteps)
        XCTAssertEqual(FoilTestChain.snapshot(id: gateTest, defaults: defaults)?.missions, [])
        XCTAssertEqual(store.config(id: gate.id)?.missions, [])

        // Nothing frozen under that identity (discarded meanwhile): the default test chain.
        AlarmScheduler.beginTest(id: UUID(), store: store, defaults: defaults)
        XCTAssertNil(store.pendingMission?.configID)
        XCTAssertEqual(store.pendingMission?.isTest, true)
        XCTAssertEqual(store.pendingMission?.steps, FoilTestChain.load(defaults: defaults))
    }
}
