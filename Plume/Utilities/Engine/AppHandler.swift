import AppKit
import Security

/// The signed app macOS would use for an ``AppLink``, checked before and after consent.
nonisolated struct AppHandler: Sendable, Equatable {
    /// The handler's bundle location.
    let bundle: URL
    /// A short display name from the bundle.
    let name: String
    /// The identifier from the validated signature.
    let identifier: String
    /// The signing team, or Apple for platform apps.
    let team: String

    /// The code directory hash of the particular signed build presented for consent.
    let build: Data

    /// The identity line shown in the native question.
    var summary: String { "\(identifier) · \(team)" }

    /// Finds the default handler and validates its code signature off the main actor.
    ///
    /// - Parameter link: The requested custom scheme link.
    /// - Returns: Nil when no app is registered, the handler is Plume or its signature is not from Apple's chain.
    @MainActor static func find(for link: AppLink) async -> AppHandler? {
        guard let bundle = NSWorkspace.shared.urlForApplication(toOpen: link.url) else { return nil }
        guard let handler = await identify(bundle), !Task.isCancelled, declares(link.scheme, bundle),
            NSWorkspace.shared.urlForApplication(toOpen: link.url) == bundle
        else { return nil }
        return handler
    }

    /// Whether an app is where macOS and people install apps, and not only reached through a link.
    ///
    /// A disk image or the Downloads folder can hold an app that nobody chose to install.
    ///
    /// - Parameter bundle: The app’s location.
    /// - Returns: True inside Applications, the person’s own Applications folder or the system.
    static func installed(_ bundle: URL) -> Bool {
        let path = bundle.standardizedFileURL.path
        let folders = [
            "/Applications/", "/System/Applications/", "/System/Library/CoreServices/",
            "/System/Volumes/Preboot/Cryptexes/App/System/Applications/", "/Users/\(NSUserName())/Applications/",
        ]
        let real = bundle.resolvingSymlinksInPath().path
        return folders.contains { path.hasPrefix($0) } && folders.contains { real.hasPrefix($0) }
    }

    /// Whether an app says itself that it opens links of this kind.
    private static func declares(_ scheme: String, _ bundle: URL) -> Bool {
        let types = Bundle(url: bundle)?.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        return types?.contains { type in
            (type["CFBundleURLSchemes"] as? [String])?.contains { $0.lowercased() == scheme } == true
        } == true
    }

    /// Opens the exact link with the exact app that the person approved.
    ///
    /// Nothing about the link is logged or passed as command-line arguments.
    ///
    /// - Parameters:
    ///   - link: The approved link.
    ///   - handler: The handler identity shown in the question, already rechecked.
    @MainActor static func open(_ link: AppLink, with handler: AppHandler) async {
        _ = await open(link.url, with: handler)
    }

    /// Opens an address with the exact app that the person chose.
    ///
    /// - Parameters:
    ///   - url: A checked address.
    ///   - handler: The app shown to the person, already rechecked.
    /// - Returns: Whether the app accepted the address.
    @MainActor static func open(_ url: URL, with handler: AppHandler) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        configuration.activates = true
        do {
            _ = try await NSWorkspace.shared.open(
                [url], withApplicationAt: handler.bundle, configuration: configuration)
            return true
        } catch { return false }
    }

    /// Checks that a bundle is signed by Apple, the App Store or a Developer ID, and reads its identity.
    ///
    /// Validate nested code and sealed resources off the main actor on both sides of consent.
    @concurrent static func identify(_ bundle: URL) async -> AppHandler? {
        guard !Task.isCancelled, bundle.isFileURL, bundle.pathExtension == "app", installed(bundle),
            let info = Bundle(url: bundle), info.bundleIdentifier != Bundle.main.bundleIdentifier
        else { return nil }
        var code: SecStaticCode?
        var platform: SecRequirement?
        var signed: SecRequirement?
        var details: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        let distribution =
            "anchor apple or (anchor apple generic and (certificate leaf[field.1.2.840.113635.100.6.1.9] exists "
            + "or (certificate 1[field.1.2.840.113635.100.6.2.6] exists "
            + "and certificate leaf[field.1.2.840.113635.100.6.1.13] exists)))"
        // The out parameters refer to local optional slots only during the Security calls.
        guard unsafe SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code,
            unsafe SecRequirementCreateWithString("anchor apple" as CFString, [], &platform) == errSecSuccess,
            let platform,
            unsafe SecRequirementCreateWithString(distribution as CFString, [], &signed) == errSecSuccess,
            let signed, SecStaticCodeCheckValidity(code, flags, signed) == errSecSuccess,
            unsafe SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &details)
                == errSecSuccess,
            let fields = details as? [String: Any],
            let build = fields[kSecCodeInfoUnique as String] as? Data, !build.isEmpty,
            let identifier = fields[kSecCodeInfoIdentifier as String] as? String,
            identifier == info.bundleIdentifier, identifier.utf8.count <= 200,
            identifier.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) })
        else { return nil }
        let apple = SecStaticCodeCheckValidity(code, flags, platform) == errSecSuccess
        let team = apple ? "Apple" : (fields[kSecCodeInfoTeamIdentifier as String] as? String ?? "")
        guard apple || (team.utf8.count == 10 && team.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }))
        else { return nil }
        let display =
            (info.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (info.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? bundle.deletingPathExtension().lastPathComponent
        // A bundle name is untrusted text: drop controls and direction overrides, keep one short line.
        let visible = display.unicodeScalars.prefix(48).filter {
            ![.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
        }
        let name = String(String.UnicodeScalarView(visible)).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        return AppHandler(bundle: bundle, name: name, identifier: identifier, team: team, build: build)
    }
}
