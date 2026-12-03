import XCTest
@testable import Rise

/// The merged app: one design switch, one test-alarm API, and model fields both designs share.
final class MergeDesignTests: XCTestCase {
    private func tempDefaults() throws -> (UserDefaults, String) {
        let suite = "merge.tests.\(UUID().uuidString)"
        return (try XCTUnwrap(UserDefaults(suiteName: suite)), suite)
    }

    // MARK: RiseDesign

    func testDesignDefaultsToCausticAndIgnoresUnknownValues() throws {
        let (defaults, suite) = try tempDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(RiseDesign.stored(defaults), .caustic)
        defaults.set("foil", forKey: RiseDesign.key)
        XCTAssertEqual(RiseDesign.stored(defaults), .foil)
        defaults.set("reedglass", forKey: RiseDesign.key)
        XCTAssertEqual(RiseDesign.stored(defaults), .caustic, "only caustic and foil are designs")
    }

    @MainActor
    func testSwitchIsLiveAndRemembered() throws {
        let (defaults, suite) = try tempDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let setting = RiseDesignSetting(defaults: defaults)
        XCTAssertEqual(setting.design, .caustic)
        setting.toggle()
        XCTAssertEqual(setting.design, .foil)
        XCTAssertEqual(defaults.string(forKey: RiseDesign.key), "foil")
        XCTAssertEqual(RiseDesignSetting(defaults: defaults).design, .foil, "the next launch opens on it")
        setting.set(.caustic)
        XCTAssertEqual(defaults.string(forKey: RiseDesign.key), "caustic")
    }

    // MARK: One test-alarm API

    @MainActor
    func testTestAlarmIdentityIsCarriedByItsIntent() {
        var c = AlarmConfig()
        c.label = "Gym"
        let id = UUID()
        let fromFoil = StartMissionIntent(alarmID: id.uuidString, configID: "test:" + id.uuidString, isTest: true)
        XCTAssertTrue(fromFoil.configID.hasPrefix("test:"))
        XCTAssertTrue(fromFoil.isTest)
        let request = AlarmScheduler.testAlarmRequest(for: c)
        XCTAssertEqual(request.title, "Test · Gym")
        XCTAssertTrue(request.metadata.isTest)
    }

    @MainActor
    func testFinishedTestLeavesTheLedgerWithoutIt() {
        let id = UUID()
        AlarmScheduler.finishTest(id: id, store: AlarmStore(defaults: UserDefaults(suiteName: "merge.ledger.\(UUID())")!), clearPending: true)
        XCTAssertFalse(AlarmScheduler.liveTests.contains(id))
    }

    func testPendingMissionIsATestExactlyWhenItHasATestIdentity() {
        XCTAssertFalse(PendingMission(configID: UUID(), steps: []).isTest)
        let test = PendingMission(configID: nil, steps: [], testID: UUID())
        XCTAssertTrue(test.isTest)
        XCTAssertTrue(test.isPractice)
        XCTAssertFalse(test.allSolved)
        XCTAssertTrue(PendingMission(configID: UUID(), steps: [], preview: true).isPractice)
    }

    // MARK: Shared fields

    func testTypingPhraseSetInEitherDesignIsTheOneCopied() {
        var c = AlarmConfig()
        var typing = MissionStep(kind: .typing)
        typing.phrase = "kettle on"
        c.missions = [MissionStep(kind: .math), typing]
        XCTAssertEqual(c.customPhrase, "kettle on", "Foil's layer phrase reaches the Caustic bench")
        c.typingPhrase = "coffee first"
        XCTAssertEqual(c.customPhrase, "coffee first", "the alarm's own phrase wins")
        c.typingPhrase = "  "
        XCTAssertEqual(c.customPhrase, "kettle on")
    }

    func testFoilAndCausticFieldsRoundTripTogether() throws {
        var c = AlarmConfig()
        c.missions = [MissionStep(kind: .scan, difficulty: .hard)]
        c.scanPayload = "A"
        c.scanSymbology = "VNBarcodeSymbologyQR"
        c.scanModules = "101"
        c.addScanCode("B")
        c.typingPhrase = "up"
        c.touchPrint = TouchPrint(samples: [.init(x: 0.5, y: 0.5, radius: 20, t: 0), .init(x: 0.52, y: 0.5, radius: 18, t: 0.2)])
        let back = try JSONDecoder().decode(AlarmConfig.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back, c)
        XCTAssertEqual(back.scanSequence, ["A", "B"])
        var empty = AlarmConfig()
        empty.missions = []
        XCTAssertEqual(try JSONDecoder().decode(AlarmConfig.self, from: JSONEncoder().encode(empty)).missions, [])
    }
}
