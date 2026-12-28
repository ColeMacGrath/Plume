import SwiftUI
import Observation

/// A single isolated document with no persistent history or window restoration.
@Observable final class PeekModel: Identifiable {
    /// The presentation identity, independent of the address.
    let id = UUID()
    /// The checked initial link.
    let link: PreviewLink
    /// Current page information from the preview engine.
    var page: PageNavigation { engine.status }
    /// Whether the page failed to open.
    private(set) var unavailable = false
    /// Whether the initial document has finished.
    private(set) var ready = false
    /// Whether the page has already been torn down.
    private(set) var closed = false
    private let engine: any PageEngine
    #if DEBUG
        private let injected: Bool
    #endif

    /// Creates a temporary page applying the originating window’s script and proxy restrictions.
    ///
    /// - Parameters:
    ///   - link: The checked link.
    ///   - scripts: The source's script policy, or nil to block scripts.
    ///   - proxy: Optional shared proxy controller from the owning window.
    ///   - spaceID: Owning space identifier for per-space proxy rules.
    ///   - engine: A substitute for isolated tests and offline previews.
    init(
        link: PreviewLink,
        scripts: ScriptPolicy?,
        proxy: ProxyController? = nil,
        spaceID: UUID? = nil,
        engine: (any PageEngine)? = nil
    ) {
        self.link = link
        #if DEBUG
            injected = engine != nil
        #endif
        if let engine {
            self.engine = engine
        } else {
            let storage = WebKitStorage()
            if let proxy {
                storage.proxy = WebKitProxyBridge(controller: proxy, spaceID: spaceID)
            }
            self.engine = WebKitPage(storage: storage, restoration: PageRestoration(address: link.address))
        }
        page.previewOnly = true
        page.scripts = scripts
    }

    /// The last committed destination that can be reopened as a new HTTPS request.
    var destination: WebAddress? {
        guard !closed, ready, !unavailable, !page.failed, page.failure == nil, !page.isLoading,
            case .web(let address, let secure) = page.location, address.url.scheme == "https"
        else { return nil }
        #if DEBUG
            // Only the nonroutable offline article can be kept by the synthetic preview driver.
            if injected, !secure, link.address.authority == "stars.example",
                ["https://stars.example", "https://stars.example/"].contains(address.url.absoluteString),
                CommandLine.arguments.contains("-preview-peek") || CommandLine.arguments.contains("-preview-mini")
            {
                return address
            }
        #endif
        return secure ? address : nil
    }

    /// Returns the borrowed document view without transferring its session to a tab.
    func open() -> PlatformView {
        guard !closed else { return PlatformView(frame: .zero) }
        return engine.open { [weak self] success in
            guard let self, !closed else { return }
            ready = success
            unavailable = !success
        }
    }

    /// Ends all activity, including a load that has not yet committed.
    func close() {
        guard !closed else { return }
        closed = true
        page.dismissPanels()
        page.revoke()
        page.revokeLocation()
        engine.close()
    }
}
