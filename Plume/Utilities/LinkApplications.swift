import AppKit
import Security

/// Limits handoff to explicitly selected signed handlers in Applications.
enum LinkApplications {
    /// Looks up candidates using a reserved domain without opening it.
    ///
    /// - Returns: Verified choices. Debug exposes no real applications.
    static func choices() async -> [LinkBrowser] {
        #if DEBUG
            return []
        #else
            guard let sample = URL(string: "https://browser.example/") else { return [] }
            var choices: [LinkBrowser] = []
            for url in NSWorkspace.shared.urlsForApplications(toOpen: sample).prefix(24) {
                if Task.isCancelled { break }
                guard let item = await identify(url), item.identifier != Bundle.main.bundleIdentifier,
                    !choices.contains(item)
                else { continue }
                choices.append(item)
            }
            return choices
        #endif
    }

    /// Rechecks the user-selected path and signer before sending the URL to that app.
    ///
    /// - Parameters:
    ///   - address: A cleaned HTTPS link from outside the browser.
    ///   - browser: The identity recorded when the rule was created.
    /// - Returns: Whether the requested application accepted the open request.
    static func open(_ address: WebAddress, in browser: LinkBrowser) async -> Bool {
        #if DEBUG
            return false
        #else
            guard browser.valid, browser.identifier != Bundle.main.bundleIdentifier,
                address.url.scheme?.lowercased() == "https"
            else { return false }
            let url = URL(filePath: "/Applications/\(browser.name).app", directoryHint: .isDirectory)
            guard await identify(url) == browser, !Task.isCancelled else { return false }
            do {
                _ = try await NSWorkspace.shared.open([address.url], withApplicationAt: url, configuration: .init())
                return true
            } catch { return false }
        #endif
    }

    /// Whether a bundle is directly in Applications and isn’t a link to somewhere else.
    ///
    /// Safari is the exception. macOS keeps it on a sealed system volume and shows it in Applications.
    ///
    /// - Parameter url: A bundle that macOS or a rule names.
    /// - Returns: False for any other place, including subfolders.
    nonisolated static func installed(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let real = url.resolvingSymlinksInPath().path
        let safari = "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"
        if path == safari || path == "/Applications/Safari.app" { return real == path || real == safari }
        return path == "/Applications/" + url.lastPathComponent && url.pathExtension == "app" && real == path
    }

    /// Returns the signature identity of a direct Applications bundle, or nil for an untrusted handler.
    @concurrent static func identify(_ url: URL) async -> LinkBrowser? {
        let name = url.deletingPathExtension().lastPathComponent
        guard !Task.isCancelled, installed(url) else { return nil }
        let apple = name == "Safari"
        let rule =
            apple
            ? "anchor apple and identifier \"com.apple.Safari\""
            : "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and "
                + "certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        var code: SecStaticCode?
        var requirement: SecRequirement?
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        // The three out parameters refer to local optional slots only during the Security calls.
        guard unsafe SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
            unsafe SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
            let requirement, SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess,
            unsafe SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                == errSecSuccess,
            let fields = info as? [String: Any],
            let identifier = fields[kSecCodeInfoIdentifier as String] as? String
        else { return nil }
        let team = apple ? "Apple" : (fields[kSecCodeInfoTeamIdentifier as String] as? String ?? "")
        let item = LinkBrowser(name: name, identifier: identifier, team: team)
        return item.valid ? item : nil
    }
}
