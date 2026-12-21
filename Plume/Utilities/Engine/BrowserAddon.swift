import Foundation
import Security

/// The two Safari web extensions whose published identities Plume recognizes.
nonisolated enum BrowserAddon: String, CaseIterable, Sendable {
    /// The content blocker.
    case blocker
    /// The community video segment tool.
    case video

    /// The installed product's name, independent of bundle-supplied display text.
    var name: String { self == .blocker ? "uBlock Origin Lite" : "SponsorBlock" }
    /// The required host application identifier.
    var applicationID: String { self == .blocker ? "net.raymondhill.uBlock-Origin-Lite" : "app.ajay.sponsor.macos" }
    /// The required plugin identifier.
    var pluginID: String { applicationID + (self == .blocker ? ".Extension" : ".extension") }
    /// The public developer team in both signed code directories.
    var developer: String { self == .blocker ? "WY4R6PNRF6" : "2PCQH7P6MB" }
    /// The only accepted host location.
    var application: URL { URL(filePath: "/Applications/\(name).app", directoryHint: .isDirectory) }
    /// The only accepted extension inside that app.
    var plugin: URL {
        application.appending(path: "Contents/PlugIns/\(name) Extension.appex", directoryHint: .isDirectory)
    }

    /// Validates each containing signature, nested code, sealed resources and every architecture.
    ///
    /// - Returns: The verified plug-in code identity, or nil for a modified or unexpected bundle.
    @concurrent func signature() async -> Data? {
        guard !Task.isCancelled, signature(application, identifier: applicationID) != nil,
            !Task.isCancelled
        else { return nil }
        return signature(plugin, identifier: pluginID)
    }

    private func signature(_ url: URL, identifier: String) -> Data? {
        guard url.resolvingSymlinksInPath().path() == url.path() else { return nil }
        let store = "certificate leaf[field.1.2.840.113635.100.6.1.9] exists"
        let direct =
            "certificate 1[field.1.2.840.113635.100.6.2.6] exists and "
            + "certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"\(developer)\""
        let rule = "anchor apple generic and identifier \"\(identifier)\" and (\(store) or (\(direct)))"
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        var code: SecStaticCode?
        var requirement: SecRequirement?
        var info: CFDictionary?
        // Security writes retained objects into local optional slots only during each call.
        guard unsafe SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
            unsafe SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
            let requirement, SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess,
            unsafe SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                == errSecSuccess,
            let fields = info as? [String: Any],
            fields[kSecCodeInfoIdentifier as String] as? String == identifier,
            fields[kSecCodeInfoTeamIdentifier as String] as? String == developer,
            let digest = fields[kSecCodeInfoUnique as String] as? Data, !digest.isEmpty
        else { return nil }
        return digest
    }
}

/// A sorted review of mandatory rights without any optional privileges.
nonisolated struct ExtensionRights: Equatable, Codable, Sendable {
    /// The permission names in the validated manifest.
    let permissions: [String]
    /// The mandatory match patterns, including content scripts.
    let sites: [String]

    /// Determines whether these exact rights were already approved.
    ///
    /// - Parameter previous: A grant in the same ordinary space.
    /// - Returns: True only for an unchanged, supported manifest.
    func matches(_ previous: ExtensionRights?) -> Bool { supported && self == previous }

    /// Whether Plume can describe every mandatory permission and safely present this request.
    var supported: Bool {
        let known: Set<String> = [
            "activeTab", "alarms", "declarativeNetRequest",
            "declarativeNetRequestWithHostAccess", "scripting", "storage", "unlimitedStorage",
        ]
        return Set(permissions).isSubset(of: known) && sites.count <= 64
            && sites.allSatisfy {
                !$0.isEmpty && $0.utf8.count <= 512 && $0.utf8.allSatisfy { (33...126).contains($0) }
            }
    }
}

extension LocalStorage {
    /// Seals the exact reviewed permissions for one provider in one ordinary space.
    ///
    /// - Parameters:
    ///   - rights: The approved mandatory permissions and site patterns.
    ///   - addon: The validated extension identity.
    ///   - space: The ordinary profile receiving this grant.
    /// - Returns: Authenticated bytes suitable for storing in local preferences.
    /// - Throws: An error if the permissions, key or encrypted representation are unavailable.
    func protectApproval(_ rights: ExtensionRights, addon: BrowserAddon, space: UUID) throws -> Data {
        guard rights.supported else { throw Failure.invalid }
        let encoded = try JSONEncoder().encode(rights)
        guard encoded.count <= 65536 else { throw Failure.invalid }
        let key = approvalPurpose(addon, space)
        let data = try cipher().seal(encoded, for: key)
        try DecisionReceipt.record(data, key: key)
        return data
    }

    /// Replaces an extension receipt with a tombstone before a previous file could grant access again.
    func revokeApproval(_ addon: BrowserAddon, space: UUID) throws {
        try DecisionReceipt.record(Data(), key: approvalPurpose(addon, space))
    }

    /// Checks both the grant’s authenticity and the exact signed manifest requirements.
    ///
    /// - Parameters:
    ///   - data: Untrusted local preferences.
    ///   - rights: The current mandatory permissions and site patterns.
    ///   - addon: The provider being checked.
    ///   - space: Its ordinary profile.
    /// - Returns: False for legacy plaintext, changed rights, a missing key or a mismatched record.
    func acceptsApproval(_ data: Data, for rights: ExtensionRights, addon: BrowserAddon, space: UUID) -> Bool {
        guard let decoded = try? cipher().open(data, for: approvalPurpose(addon, space), limit: 65536),
            let approved = try? JSONDecoder().decode(ExtensionRights.self, from: decoded)
        else { return false }
        return rights.matches(approved)
            && (try? DecisionReceipt.matches(data, key: approvalPurpose(addon, space))) == true
    }

    private func approvalPurpose(_ addon: BrowserAddon, _ space: UUID) -> String {
        "extension.1." + space.uuidString + "." + addon.rawValue
    }
}
