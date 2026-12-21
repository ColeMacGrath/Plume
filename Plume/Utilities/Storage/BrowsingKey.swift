import Foundation
import Security

/// Keeps an individual Safe Browsing credential inside the browser, separate from engine profiles and sync.
actor BrowsingKey {
    /// Serializes access without blocking UI or file-storage work.
    static let shared = BrowsingKey()

    /// An unsigned or locally signed host without a provisioned app identifier uses a session key.
    nonisolated static let persistent: Bool = {
        #if DEBUG
            return false
        #else
            guard let task = SecTaskCreateFromSelf(nil), let bundle = Bundle.main.bundleIdentifier,
                let id = SecTaskCopyValueForEntitlement(task, "com.apple.application-identifier" as CFString, nil)
                    as? String,
                let team = SecTaskCopyValueForEntitlement(task, "com.apple.developer.team-identifier" as CFString, nil)
                    as? String
            else { return false }
            return id == team + "." + bundle
        #endif
    }()

    private var session: Data?

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: "google-safe-browsing-v5",
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Plume") + ".safeBrowsing",
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: false,
        ]
    }

    /// Rejects pasted URLs, whitespace, headers and malformed keys before storing anything.
    nonisolated static func valid(_ input: String) -> Bool {
        (25...128).contains(input.utf8.count)
            && input.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
            }
    }

    /// Reads only this app’s credential.
    ///
    /// Missing or locked items leave protection unavailable.
    func read() -> String? {
        var bytes = session
        if Self.persistent {
            var fields = query
            fields[kSecReturnData as String] = true
            var result: CFTypeRef?
            guard unsafe SecItemCopyMatching(fields as CFDictionary, &result) == errSecSuccess else { return nil }
            bytes = result as? Data
        }
        guard let bytes, bytes.count <= 128, let value = String(data: bytes, encoding: .utf8), Self.valid(value)
        else { return nil }
        return value
    }

    /// Replaces the credential or removes it when the owner explicitly chooses Forget.
    /// - Parameter value: One key entered in native Settings, or nil for removal.
    /// - Returns: Whether the requested change succeeded. Never downgrade a failed Keychain operation.
    func replace(_ value: String?) -> Bool {
        guard let value else {
            session = nil
            guard Self.persistent else { return true }
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        guard Self.valid(value) else { return false }
        let bytes = Data(value.utf8)
        guard Self.persistent else { session = bytes; return true }
        let attributes: [String: Any] = [
            kSecValueData as String: bytes,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let fields = query.merging(attributes) { _, new in new }
            status = SecItemAdd(fields as CFDictionary, nil)
        }
        return status == errSecSuccess
    }
}
