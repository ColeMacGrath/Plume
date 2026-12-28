import Foundation
import Observation

/// The app that can show the page on screen, while the site panel is open.
///
/// Nothing is looked up before the panel opens, and nothing is remembered after it closes.
@Observable final class SiteAppModel {
    /// The app for the page, absent until one is found.
    private(set) var app: AppHandler?
    /// Whether the app didn’t accept the page, or was replaced meanwhile.
    private(set) var failed = false
    /// Whether the page is on its way to the app.
    private(set) var opening = false
    private let links: any UniversalLinks
    @ObservationIgnored private var address: WebAddress?

    /// Creates the state of one panel.
    ///
    /// - Parameter links: Where apps are found.
    init(links: any UniversalLinks = SiteAppModel.links) { self.links = links }

    /// The connections for this launch.
    static var links: any UniversalLinks {
        #if DEBUG
            if CommandLine.arguments.contains("-uitest-site-app") { return FakeUniversalLinks() }
        #endif
        return SystemUniversalLinks()
    }

    /// Returns the address that may be handed to an app.
    ///
    /// - Parameter page: The page behind the panel.
    /// - Returns: The committed secure address, or nil for any other page and while another one loads.
    static func address(of page: PageNavigation) -> WebAddress? {
        // The panel’s own rule already refuses a page without a trusted connection.
        guard page.scriptSite != nil, case .web(let address, _) = page.location,
            address.url.scheme?.lowercased() == "https"
        else { return nil }
        return address
    }

    /// Looks for the app of a page.
    ///
    /// - Parameter address: The page on screen, or nil when it can’t be handed to an app.
    func look(for address: WebAddress?) async {
        self.address = address
        app = nil
        failed = false
        guard let address else { return }
        let found = await links.app(for: address)
        guard !Task.isCancelled, self.address == address else { return }
        app = found
    }

    /// Hands the page to the app after checking that neither changed since the button appeared.
    ///
    /// - Parameter page: The page behind the panel.
    func open(_ page: PageNavigation) async {
        guard let app, let address, !opening, Self.address(of: page) == address else { return }
        opening = true
        defer { opening = false }
        failed = false
        let current = await links.app(for: address)
        guard Self.address(of: page) == address, self.address == address else { return }
        guard current == app else {
            self.app = current
            failed = true
            return
        }
        failed = !(await links.open(address, in: app))
        if !failed { page.showingScripts = false }
    }
}
