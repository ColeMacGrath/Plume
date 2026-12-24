import Foundation
import Security

/// A Safari web extension found inside an installed app.
///
/// Discovery reads names and identifiers only. Nothing here is trusted until ``signature()`` succeeds.
nonisolated struct BrowserAddon: Hashable, Identifiable, Sendable {
    /// The containing app’s file name, bounded and free of control characters.
    let name: String
    /// The containing app’s identifier.
    let applicationID: String
    /// The extension’s identifier, always nested under its app’s.
    let pluginID: String
    /// The developer team that must have signed both bundles.
    let developer: String
    /// The containing app.
    let application: URL
    /// The extension inside that app.
    let plugin: URL

    /// Separates two developers’ extensions even if one copies the other’s identifier.
    var id: String { developer + "." + pluginID }

    /// The name under which approvals are stored.
    ///
    /// The first two supported providers keep their original names so existing approvals stay valid.
    var record: String {
        switch id {
        case "WY4R6PNRF6.net.raymondhill.uBlock-Origin-Lite.Extension": "blocker"
        case "2PCQH7P6MB.app.ajay.sponsor.macos.extension": "video"
        default: id
        }
    }

    /// Chooses the name under which WebKit keeps this extension’s data in one space.
    ///
    /// Two developers can use the same identifier, so the name includes the developer. An extension from before Plume
    /// did that keeps its first name, and with it everything it saved. Nobody else can take that name.
    ///
    /// - Parameters:
    ///   - known: Whether the person had allowed it in this space before.
    ///   - names: The names already in use, by ``id``. The result is added.
    /// - Returns: The lasting name.
    func storageName(known: Bool, in names: inout [String: String]) -> String {
        if let name = names[id], name == id || name == pluginID { return name }
        let name = known && !names.values.contains(pluginID) ? pluginID : id
        names[id] = name
        return name
    }

    /// Describes one extension after checking that its identifiers are safe to use in a code requirement.
    ///
    /// The result is nil for a malformed identifier, an unrelated extension or an unusable name.
    ///
    /// - Parameters:
    ///   - application: The containing app.
    ///   - plugin: The extension bundle inside it.
    ///   - applicationID: The app’s claimed identifier.
    ///   - pluginID: The extension’s claimed identifier.
    ///   - developer: The team claimed by the extension’s signature.
    init?(application: URL, plugin: URL, applicationID: String, pluginID: String, developer: String) {
        func plain(_ text: String, extra: String) -> Bool {
            (1...155).contains(text.utf8.count)
                && text.unicodeScalars.allSatisfy {
                    ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0)
                        || extra.unicodeScalars.contains($0)
                }
        }
        guard plain(applicationID, extra: ".-"), plain(pluginID, extra: ".-"), pluginID.hasPrefix(applicationID + "."),
            developer.utf8.count == 10, plain(developer, extra: ""),
            let name = Tab.cleanPinTitle(application.deletingPathExtension().lastPathComponent)
        else { return nil }
        self.name = name
        self.applicationID = applicationID
        self.pluginID = pluginID
        self.developer = developer
        self.application = application
        self.plugin = plugin
    }

    /// Finds Safari web extensions in the apps directly inside a folder, without running or verifying them.
    ///
    /// - Parameter folder: The folder to read, normally Applications.
    /// - Returns: Extensions sorted by name. The search stops after the app that brings the total to 32. Unreadable, linked or malformed bundles are skipped.
    @concurrent static func installed(in folder: URL = URL(filePath: "/Applications", directoryHint: .isDirectory))
        async -> [BrowserAddon]
    {
        var found: [BrowserAddon] = []
        for application in bundles(in: folder, type: "app", limit: 2000) {
            guard !Task.isCancelled, found.count < 32 else { break }
            let plugins = application.appending(path: "Contents/PlugIns", directoryHint: .isDirectory)
            for plugin in bundles(in: plugins, type: "appex", limit: 64) {
                guard let details = information(plugin),
                    details.point?.identifier == "com.apple.Safari.web-extension",
                    let pluginID = details.identifier, let applicationID = information(application)?.identifier,
                    let developer = claimedDeveloper(plugin),
                    let addon = BrowserAddon(
                        application: application, plugin: plugin, applicationID: applicationID, pluginID: pluginID,
                        developer: developer)
                else { continue }
                guard let twin = found.firstIndex(where: { $0.id == addon.id }) else {
                    found.append(addon)
                    continue
                }
                // Anyone can claim an identity, so a copy never hides the app that really has it.
                if await found[twin].signature() == nil, await addon.signature() != nil { found[twin] = addon }
            }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func bundles(in folder: URL, type: String, limit: Int) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        let items = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)
        return (items ?? []).filter { $0.pathExtension == type }.prefix(limit).filter {
            guard let values = try? $0.resourceValues(forKeys: Set(keys)) else { return false }
            return values.isDirectory == true && values.isSymbolicLink == false
        }.sorted { $0.path() < $1.path() }
    }

    // The only values discovery needs from an untrusted property list.
    private struct Information: Decodable {
        struct Point: Decodable {
            let identifier: String?
            enum CodingKeys: String, CodingKey { case identifier = "NSExtensionPointIdentifier" }
        }
        let identifier: String?
        let point: Point?
        enum CodingKeys: String, CodingKey {
            case identifier = "CFBundleIdentifier"
            case point = "NSExtension"
        }
    }

    private static func information(_ bundle: URL) -> Information? {
        let file = bundle.appending(path: "Contents/Info.plist")
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, (1...1_048_576).contains(size),
            let data = try? Data(contentsOf: file)
        else { return nil }
        return try? PropertyListDecoder().decode(Information.self, from: data)
    }

    // Reads the team for display and later comparison. Only signature() proves it.
    private static func claimedDeveloper(_ bundle: URL) -> String? {
        var code: SecStaticCode?
        var info: CFDictionary?
        // Security writes retained objects into local optional slots only during each call.
        guard unsafe SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code,
            unsafe SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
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

    private static let known: Set<String> = [
        "activeTab", "alarms", "declarativeNetRequest",
        "declarativeNetRequestWithHostAccess", "scripting", "storage", "unlimitedStorage",
    ]

    /// Mandatory permissions Plume can’t grant, bounded for display.
    var unavailable: [String] {
        Array(
            permissions.filter { !Self.known.contains($0) && $0.utf8.count <= 64 }
                .compactMap { Tab.cleanPinTitle($0) }.prefix(8))
    }

    /// Whether Plume can describe every mandatory permission and safely present this request.
    var supported: Bool {
        Set(permissions).isSubset(of: Self.known) && sites.count <= 64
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
        let key = approvalPurpose(addon.record, space)
        let data = try cipher().seal(encoded, for: key)
        try DecisionReceipt.record(data, key: key)
        return data
    }

    /// Replaces an extension receipt with a tombstone before a previous file could grant access again.
    ///
    /// - Parameters:
    ///   - record: The stored name of the provider, which may no longer be installed.
    ///   - space: The ordinary profile losing this grant.
    /// - Throws: An error if the tombstone could not be stored.
    func revokeApproval(_ record: String, space: UUID) throws {
        try DecisionReceipt.record(Data(), key: approvalPurpose(record, space))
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
        guard let decoded = try? cipher().open(data, for: approvalPurpose(addon.record, space), limit: 65536),
            let approved = try? JSONDecoder().decode(ExtensionRights.self, from: decoded)
        else { return false }
        return rights.matches(approved)
            && (try? DecisionReceipt.matches(data, key: approvalPurpose(addon.record, space))) == true
    }

    private func approvalPurpose(_ record: String, _ space: UUID) -> String {
        "extension.1." + space.uuidString + "." + record
    }
}
