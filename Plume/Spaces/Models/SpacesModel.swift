import Foundation
import Observation

/// Owns the website data lifetime of one space or private window.
@Observable final class SpacesModel {
    /// The ordinary profile used for local metadata, absent for temporary spaces.
    let identifier: UUID?
    private let storage: any WebsiteStorage
    #if os(macOS)
        /// The controller for ordinary documents in this space, if supported.
        var extensions: ExtensionHost? {
            guard identifier != nil, !removing, !removed else { return nil }
            return (storage as? WebKitStorage)?.extensions
        }
    #endif

    /// Sets the WebKit defaults for this space before its first navigation.
    /// - Parameter defaults: The global and space-specific choices.
    func configureHardening(_ defaults: Hardening) {
        (storage as? WebKitStorage)?.protection.useHardening(defaults)
    }

    /// Connects an ordinary registry to the app-wide tracking default before its first document.
    /// - Parameter preference: The setting for regular HTTPS browsing only.
    func configureTrackingDefault(_ preference: TrackingDefault) {
        (storage as? WebKitStorage)?.protection.useOrdinaryDefault(preference)
    }

    #if os(macOS)
        /// Connects an ordinary space to its grant store before any extension controller opens.
        ///
        /// - Parameter database: The ordinary installation’s encrypted metadata store.
        func configureApprovals(_ database: LocalStorage) {
            guard identifier != nil else { return }
            (storage as? WebKitStorage)?.approvalStorage = database
        }
    #endif

    /// Connects this space's website storage to the shared proxy controller before any web view opens.
    ///
    /// - Parameters:
    ///   - controller: Shared proxy rule controller.
    ///   - spaceID: Owning ordinary space identifier, or `nil` for private/isolated sessions.
    func configureProxy(_ controller: ProxyController, spaceID: UUID? = nil) {
        (storage as? WebKitStorage)?.proxy = WebKitProxyBridge(
            controller: controller, spaceID: spaceID ?? identifier
        )
    }

    /// The active WebKit proxy bridge bound to this space, if backed by WebKit.
    var proxyBridge: WebKitProxyBridge? {
        (storage as? WebKitStorage)?.proxy
    }

    #if !PLUME_STORE
        /// The space's engine rules, absent for storage that only offers WebKit.
        var engines: EngineChoice? { (storage as? WebKitStorage)?.engines }
    #endif

    #if os(macOS)
        /// The space's saved logins, absent for storage without a profile.
        var logins: LoginVault? { (storage as? WebKitStorage)?.logins }
    #endif

    #if os(macOS)
        /// The space's choices about work sign-in, absent for storage without a profile.
        var work: WorkSignIns? { (storage as? WebKitStorage)?.work }
    #endif

    #if !PLUME_STORE
        /// The space's page colors, absent for storage without websites.
        var colors: SiteColors? { (storage as? WebKitStorage)?.colors }
    #endif

    #if DEBUG
        /// The space’s own storage for an offline page, so Settings shows what the page saved.
        var fixtureStorage: WebKitStorage { storage as? WebKitStorage ?? WebKitStorage() }
    #endif

    #if !PLUME_STORE
        /// The saved Chromium profile that this space’s Chrome extensions use.
        ///
        /// Nil for private windows, temporary Chromium pages and a space that is being removed.
        var chromeSpace: (id: UUID, storage: WebKitStorage)? {
            guard let identifier, !removing, !removed, let storage = storage as? WebKitStorage,
                storage.engines.available,
                !storage.engines.temporary, !storage.engines.resetPending
            else { return nil }
            return (identifier, storage)
        }
    #endif

    #if os(macOS)
        /// Returns the host needed for activation checks without opening a store for an empty window.
        ///
        /// - Parameter displayingPage: Whether this window is presenting a web document.
        /// - Returns: The ordinary host, or nil for a new start page, private window or retiring space.
        func activityHost(displayingPage: Bool) -> ExtensionHost? {
            guard identifier != nil, !removing, !removed else { return nil }
            return displayingPage ? extensions : (storage as? WebKitStorage)?.existingExtensions
        }
    #endif

    /// Whether the space has finished deleting its data.
    private(set) var removed = false
    /// Whether deletion is in progress.
    private(set) var removing = false

    /// Creates a space without opening its website data.
    ///
    /// - Parameters:
    ///   - storage: The isolated store selected by the app.
    ///   - identifier: The profile identity associated with an ordinary space.
    init(storage: any WebsiteStorage, identifier: UUID? = nil) {
        self.identifier = identifier
        self.storage = storage
    }

    /// Creates a page for a tab in this space.
    ///
    /// - Parameter restoration: State from a tab belonging to this space.
    /// - Returns: An unopened page. Its store refuses to open views during or after deletion.
    func page(restoring restoration: PageRestoration) -> any PageEngine {
        storage.page(restoring: restoration)
    }

    #if DEBUG
        /// Builds an offline test document using the same space policy as an ordinary page.
        /// - Parameters:
        ///   - restoration: The synthetic destination.
        ///   - html: The locally supplied fixture.
        /// - Returns: An offline page using this space’s storage policy.
        func page(restoring restoration: PageRestoration, simulated html: String) -> WebKitPage {
            WebKitPage(storage: storage as? WebKitStorage, restoration: restoration, simulated: html)
        }
    #endif

    /// Finds the website data group for an explicit history removal.
    ///
    /// - Parameter address: The selected site.
    /// - Returns: The engine’s current group, absent in a private or retiring space.
    func removal(for address: WebAddress) async -> WebsiteRemoval? {
        guard identifier != nil, !removing, !removed else { return nil }
        return await storage.removal(for: address)
    }

    /// Deletes website data after all the space's pages have closed.
    ///
    /// - Throws: The storage error if removal fails. The caller can retry.
    func remove() async throws {
        guard !removed else { return }
        guard !removing else { throw RemovalError.pending }
        removing = true
        defer { removing = false }
        try await storage.remove()
        removed = true
    }

    /// A conflicting request to delete the same space.
    enum RemovalError: Error {
        /// The first deletion has not finished.
        case pending
    }
}
