import WebKit

/// One website data boundary shared by the pages of a space.
protocol WebsiteStorage: AnyObject {
    /// Creates a page that uses this space's data when opened.
    ///
    /// - Parameter restoration: The destination and state of a tab from this space.
    /// - Returns: An unopened engine.
    func page(restoring restoration: PageRestoration) -> any PageEngine

    /// Retires this store after its pages have been released.
    ///
    /// - Throws: An error if pages are still live or WebKit cannot remove the data.
    func remove() async throws
}

/// A lazily opened WebKit profile or a single in-memory session.
final class WebKitStorage: WebsiteStorage {
    /// A store cannot be removed while one of its views or another removal is active.
    enum Failure: Error {
        /// Release all pages and wait for any pending removal before trying again.
        case inUse
    }

    private let identifier: UUID?
    private let views = NSHashTable<WKWebView>.weakObjects()
    private var removing = false
    private var retired = false
    private var purged = false
    private var data: WKWebsiteDataStore?

    /// Creates an unopened profile for a validated space identifier.
    ///
    /// - Parameter identifier: A nonzero profile identifier. WebKit raises an exception for zero.
    init?(identifier: UUID) {
        guard identifier.uuidString != "00000000-0000-0000-0000-000000000000" else { return nil }
        self.identifier = identifier
    }

    /// Creates a distinct session that can only use memory.
    init() {
        identifier = nil
    }

    func page(restoring restoration: PageRestoration) -> any PageEngine {
        WebKitPage(storage: self, restoration: restoration)
    }

    /// Creates a view with this session's store assigned before initialization.
    ///
    /// - Parameter configuration: The caller's navigation and security settings.
    /// - Returns: A registered view, or nil once removal has begun.
    func makeView(configuration: WKWebViewConfiguration) -> WKWebView? {
        guard !retired, !removing, !purged else { return nil }
        let store = data ?? identifier.map { WKWebsiteDataStore(forIdentifier: $0) } ?? .nonPersistent()
        data = store
        configuration.websiteDataStore = store
        let view = WKWebView(frame: .zero, configuration: configuration)
        views.add(view)
        return view
    }

    func remove() async throws {
        guard !retired else { return }
        guard !removing, views.allObjects.isEmpty else { throw Failure.inUse }
        removing = true
        defer { removing = false }
        // On macOS 27.3, deletion alone left cookies on immediate reuse. Retest without
        // this purge when the two-space test finds an empty jar on all supported systems.
        if !purged {
            if let identifier, data == nil { data = WKWebsiteDataStore(forIdentifier: identifier) }
            await data?.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            data = nil
            purged = true
        }
        if let identifier {
            // On macOS 27.3 the network process can still hold the cleared store.
            // Drop retries when repeated first attempts succeed across supported systems.
            for delay in [20, 80, 320] {
                do {
                    try await WKWebsiteDataStore.remove(forIdentifier: identifier)
                    retired = true
                    return
                } catch {
                    try await Task.sleep(for: .milliseconds(delay))
                }
            }
            try await WKWebsiteDataStore.remove(forIdentifier: identifier)
        }
        retired = true
    }
}
