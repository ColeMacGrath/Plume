import AppKit

/// Resolves and rechecks a unique signed handler before releasing a confirmed app callback.
enum ExternalAppHandler {
    /// Finds one direct Applications bundle registered for the exact custom scheme.
    ///
    /// - Parameter endpoint: The original transaction's endpoint without any credentials.
    /// - Returns: The signed application identity, or nil for an unavailable or ambiguous handler.
    static func identify(_ endpoint: URL) async -> (URL, LinkBrowser)? {
        #if DEBUG
            return nil
        #else
            guard let scheme = endpoint.scheme else { return nil }
            let candidates = Set(NSWorkspace.shared.urlsForApplications(toOpen: endpoint))
            guard candidates.count == 1, let url = candidates.first, let application = Bundle(url: url),
                let identity = await LinkApplications.identify(url),
                identity.identifier != Bundle.main.bundleIdentifier,
                identity.team != "Apple", application.bundleIdentifier == identity.identifier,
                let declarations = application.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]],
                declarations.contains(where: { declaration in
                    (declaration["CFBundleURLSchemes"] as? [String])?.contains(scheme) == true
                })
            else { return nil }
            return (url, identity)
        #endif
    }

    /// Opens the single authorized callback with the exact application originally presented.
    ///
    /// No URL data is logged or passed as command-line arguments.
    static func open(_ url: URL, application: URL) async {
        #if !DEBUG
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.addsToRecentItems = false
            configuration.promptsUserIfNeeded = false
            _ = try? await NSWorkspace.shared.open([url], withApplicationAt: application, configuration: configuration)
        #endif
    }
}
