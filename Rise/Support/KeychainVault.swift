import Foundation
import os
import Security

/// Small blobs that must outlive the app itself.
///
/// Deleting an app wipes its container (UserDefaults, Application Support), but
/// iOS keeps the app's Keychain items, and a reinstall signed by the same team
/// reads them again. Rise is signed with a free Personal Team, which can't use
/// iCloud, so the Keychain is where alarms survive a delete.
protocol BackupVault {
    func read(_ account: String) -> Data?
    func write(_ data: Data, _ account: String)
    func delete(_ account: String)
}

struct KeychainVault: BackupVault {
    private static let log = Logger(subsystem: "dev.nikitavoitik.rise", category: "backup")

    var service = "dev.nikitavoitik.rise.backup"

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func read(_ account: String) -> Data? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status != errSecSuccess && status != errSecItemNotFound {
            Self.log.error("Reading \(account, privacy: .public) failed: \(status)")
        }
        return status == errSecSuccess ? result as? Data : nil
    }

    func write(_ data: Data, _ account: String) {
        // After first unlock: alarm intents save state while the phone is locked.
        let attributes: [String: Any] = [kSecValueData as String: data,
                                         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        var status = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(account).merging(attributes) { $1 } as CFDictionary, nil)
        }
        if status != errSecSuccess {
            Self.log.error("Writing \(account, privacy: .public) failed: \(status)")
        }
    }

    func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
