import AppKit
import Security

/// A website's request to open another app through its custom URL scheme.
///
/// Sign-in pages use these links to return to a desktop app, for example a Return to app
/// button after signing in. Plume never opens one silently. The browser asks the person
/// first, naming the verified site and the signed app macOS would use.
nonisolated struct AppLink: Sendable, Equatable {
    /// The complete link passed unchanged to the app after consent.
    let url: URL
    /// The lowercase custom scheme, such as `claude`.
    let scheme: String

    /// Schemes that load web content, reach files or network shares, or run commands and scripts.
    ///
    /// These keep their existing handling or stay blocked even with consent.
    static let excluded: Set<String> = [
        "http", "https", "about", "blob", "data", "file", "javascript", "vbscript", "view-source",
        "webkit-extension", "safari-web-extension", "chrome-extension", "moz-extension",
        "ftp", "ftps", "sftp", "ssh", "telnet", "smb", "afp", "nfs", "cifs", "vnc", "rdp", "x-man-page",
        "x-apple-helpviewer", "help", "applescript", "shortcuts", "workflow", "itms-services",
    ]

    /// Recognizes a bounded custom scheme link without interpreting its contents.
    ///
    /// - Parameter url: The navigation target supplied by WebKit.
    /// - Returns: Nil for web schemes, excluded schemes, credentials or oversized links.
    init?(_ url: URL?) {
        guard let url, url.baseURL == nil, let raw = url.scheme,
            (2...40).contains(raw.utf8.count), raw.first?.isLetter == true,
            raw.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }),
            url.absoluteString.utf8.count <= WebAddress.limit,
            url.user(percentEncoded: true) == nil, url.password(percentEncoded: true) == nil
        else { return nil }
        let scheme = raw.lowercased()
        guard !Self.excluded.contains(scheme), !scheme.hasPrefix("x-apple"), !scheme.hasPrefix("plume") else {
            return nil
        }
        self.url = url
        self.scheme = scheme
    }
}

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

    /// The identity line shown in the native question.
    var summary: String { "\(identifier) · \(team)" }

    /// Finds the default handler and validates its code signature off the main actor.
    ///
    /// - Parameter link: The requested custom scheme link.
    /// - Returns: Nil when no app is registered, the handler is Plume or its signature is not from Apple's chain.
    @MainActor static func find(for link: AppLink) async -> AppHandler? {
        guard let bundle = NSWorkspace.shared.urlForApplication(toOpen: link.url) else { return nil }
        return await identify(bundle)
    }

    /// Opens the exact link with the exact app that the person approved.
    ///
    /// Nothing about the link is logged or passed as command-line arguments.
    ///
    /// - Parameters:
    ///   - link: The approved link.
    ///   - handler: The handler identity shown in the question, already rechecked.
    @MainActor static func open(_ link: AppLink, with handler: AppHandler) async {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        configuration.activates = true
        _ = try? await NSWorkspace.shared.open(
            [link.url], withApplicationAt: handler.bundle, configuration: configuration)
    }

    /// Checks that a bundle is signed by Apple, the App Store or a Developer ID, and reads its identity.
    ///
    /// Resource validation is skipped to keep the check fast for large apps. Launch Services and
    /// Gatekeeper still validate the whole bundle when the app opens.
    @concurrent static func identify(_ bundle: URL) async -> AppHandler? {
        guard !Task.isCancelled, bundle.isFileURL, bundle.pathExtension == "app",
            let info = Bundle(url: bundle), info.bundleIdentifier != Bundle.main.bundleIdentifier
        else { return nil }
        var code: SecStaticCode?
        var platform: SecRequirement?
        var signed: SecRequirement?
        var details: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSDoNotValidateResources)
        // The out parameters refer to local optional slots only during the Security calls.
        guard unsafe SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code,
            unsafe SecRequirementCreateWithString("anchor apple" as CFString, [], &platform) == errSecSuccess,
            let platform,
            unsafe SecRequirementCreateWithString("anchor apple generic" as CFString, [], &signed) == errSecSuccess,
            let signed, SecStaticCodeCheckValidity(code, flags, signed) == errSecSuccess,
            unsafe SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &details)
                == errSecSuccess,
            let fields = details as? [String: Any],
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
        return AppHandler(bundle: bundle, name: name, identifier: identifier, team: team)
    }
}
