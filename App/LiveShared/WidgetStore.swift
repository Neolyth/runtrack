import Foundation
import RunTrackCore
import Security

/// Hands the widget's data from the app to the widget, through a keychain group both can open.
///
/// An App Group would be the usual way, but it can only be set up by hand on developer.apple.com.
/// Keychain groups are part of every provisioning profile, and the data is about one kilobyte.
enum WidgetStore {
    static let kind = "RunTrackWeek"
    private static let service = "com.neolyth.runtrack.widget"
    private static let account = "snapshot"

    /// Saves the snapshot. False when nothing changed or it could not be saved.
    static func save(_ snapshot: WidgetSnapshot) -> Bool {
        guard let data = snapshot.encoded(), data != loadData() else { return false }
        var item = query
        item[kSecAttrAccessGroup as String] = sharedGroup
        SecItemDelete(item as CFDictionary)
        item[kSecValueData as String] = data
        // Readable while the phone is locked, so the lock screen widget can draw itself.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status != errSecSuccess { NSLog("Widget data not saved: \(status)") }
        return status == errSecSuccess
    }

    static func load() -> WidgetSnapshot? {
        loadData().flatMap(WidgetSnapshot.decode)
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private static func loadData() -> Data? {
        var item = query
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    /// The group's full name starts with the team ID, which only the signed app knows: read it
    /// from an item saved in the app's own group.
    private static let sharedGroup: String = {
        let own = "com.neolyth.runtrack", shared = "com.neolyth.runtrack.shared"
        let probe: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "group-name",
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        SecItemAdd(probe as CFDictionary, nil)
        var lookup = probe
        lookup[kSecAttrAccessible as String] = nil
        lookup[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        SecItemCopyMatching(lookup as CFDictionary, &result)
        let group = (result as? [String: Any])?[kSecAttrAccessGroup as String] as? String ?? own
        return group.hasSuffix(own) ? group.dropLast(own.count) + shared : shared
    }()
}
