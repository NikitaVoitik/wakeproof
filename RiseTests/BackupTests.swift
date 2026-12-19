import XCTest
@testable import Rise

/// Stands in for the Keychain.
final class MemoryVault: BackupVault {
    var items: [String: Data] = [:]
    func read(_ account: String) -> Data? { items[account] }
    func write(_ data: Data, _ account: String) { items[account] = data }
    func delete(_ account: String) { items[account] = nil }
}

@MainActor
final class BackupTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "rise.tests.backup.\(UUID().uuidString)")!
    }

    private func alarm(hour: Int) -> AlarmConfig {
        var c = AlarmConfig()
        c.hour = hour
        c.minute = 30
        c.label = "Gym"
        return c
    }

    func testAlarmsComeBackAfterReinstall() {
        let vault = MemoryVault()
        let before = AlarmStore(defaults: freshDefaults(), vault: vault)
        let c = alarm(hour: 6)
        XCTAssertTrue(before.upsert(c))
        before.mutate {
            $0.scheduledMain[c.id] = c.mainSignature
            $0.scheduledBackups[c.id] = [UUID(): Date()]
        }

        // Deleting the app wipes UserDefaults; the Keychain stays.
        let defaults = freshDefaults()
        let after = AlarmStore(defaults: defaults, vault: vault)
        XCTAssertEqual(after.configs.map(\.id), [c.id])
        XCTAssertEqual(after.config(id: c.id)?.label, "Gym")
        XCTAssertEqual(after.config(id: c.id)?.hour, 6)
        // iOS dropped the armed alarms with the app, so nothing counts as scheduled.
        XCTAssertTrue(after.state.scheduledMain.isEmpty)
        XCTAssertTrue(after.state.scheduledBackups.isEmpty)
        // The restored state is saved locally again.
        XCTAssertNotNil(defaults.data(forKey: "rise.state.v1"))
    }

    func testDeletingAnAlarmAlsoDeletesItsBackup() {
        let vault = MemoryVault()
        let store = AlarmStore(defaults: freshDefaults(), vault: vault)
        let c = alarm(hour: 6)
        store.upsert(c)
        XCTAssertTrue(store.delete(id: c.id))
        XCTAssertTrue(AlarmStore(defaults: freshDefaults(), vault: vault).configs.isEmpty)
    }

    func testExistingStateIsBackedUpOnLaunch() throws {
        // State saved by a build that had no backup.
        let defaults = freshDefaults()
        let c = alarm(hour: 8)
        AlarmStore(defaults: defaults, vault: MemoryVault()).upsert(c)

        let vault = MemoryVault()
        _ = AlarmStore(defaults: defaults, vault: vault)
        XCTAssertEqual(AlarmStore(defaults: freshDefaults(), vault: vault).configs.map(\.id), [c.id])
    }

    func testLocalStateWinsOverTheBackup() {
        let vault = MemoryVault()
        AlarmStore(defaults: freshDefaults(), vault: vault).upsert(alarm(hour: 6))
        let defaults = freshDefaults()
        let local = alarm(hour: 9)
        AlarmStore(defaults: defaults, vault: MemoryVault()).upsert(local)
        XCTAssertEqual(AlarmStore(defaults: defaults, vault: vault).configs.map(\.id), [local.id])
    }

    func testKeychainRoundTrip() {
        let vault = KeychainVault(service: "dev.nikitavoitik.rise.tests.\(UUID().uuidString)")
        XCTAssertNil(vault.read("a"))
        vault.write(Data("one".utf8), "a")
        XCTAssertEqual(vault.read("a"), Data("one".utf8))
        vault.write(Data("two".utf8), "a")
        XCTAssertEqual(vault.read("a"), Data("two".utf8))
        vault.delete("a")
        XCTAssertNil(vault.read("a"))
    }
}
