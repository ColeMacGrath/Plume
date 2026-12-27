import AppKit
import SafariServices
import Security

/// Finds the installed app that belongs to a website, and hands it a page.
protocol UniversalLinks: Sendable {
    /// Finds the app that macOS connects with an address.
    ///
    /// - Parameter address: The secure page on screen.
    /// - Returns: The signed app, or nil when no installed app belongs to the page.
    func app(for address: WebAddress) async -> AppHandler?
    /// Opens a page in the app that the person chose.
    ///
    /// - Parameters:
    ///   - address: The page.
    ///   - app: The app from ``app(for:)``, found again just before.
    /// - Returns: Whether the app accepted the page.
    func open(_ address: WebAddress, in app: AppHandler) async -> Bool
}

/// The connections between websites and apps that macOS has verified.
///
/// The website and the app each name the other, and macOS checks both sides. Plume keeps no list of its own.
struct SystemUniversalLinks: UniversalLinks {
    /// Whether the running signature carries Apple’s permission.
    ///
    /// Asking macOS without it can end the app, so every other build finds no app.
    nonisolated static let permitted: Bool = {
        let name = "com.apple.developer.associated-domains.applinks.read-write"
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, name as CFString, nil) as? Bool == true
    }()

    @concurrent func app(for address: WebAddress) async -> AppHandler? {
        guard Self.permitted, address.url.scheme?.lowercased() == "https", !Task.isCancelled,
            let link = SFUniversalLink(webpageURL: address.url)
        else { return nil }
        return await AppHandler.identify(link.applicationURL)
    }

    func open(_ address: WebAddress, in app: AppHandler) async -> Bool {
        guard Self.permitted, address.url.scheme?.lowercased() == "https" else { return false }
        return await AppHandler.open(address.url, with: app)
    }
}
