import Foundation

/// Owns one private window without access to the ordinary registry or its services.
final class PrivateSession {
    /// The tab list and its memory-only page factory.
    let tabs: TabsModel

    /// The per-window site blocks, never backed by persistent storage.
    let scripts = ScriptPolicy()
    /// Only completed, quarantined files survive this window.
    let downloads = DownloadsModel(privateWindow: true, location: WindowSessions.downloadLocation)

    /// Creates a separate website data store for this window, enforcing global proxy rules and kill switch.
    ///
    /// - Parameters:
    ///   - proxy: Shared proxy controller enforcing global rules and manual kill switch.
    ///   - hardening: Global and private defaults without access to ordinary sites.
    ///   - offlineDocument: Synthetic page used only in a Debug build.
    init(proxy: ProxyController? = nil, hardening: Hardening? = nil, offlineDocument: String? = nil) {
        let storage = WebKitStorage()
        if #available(macOS 26.4, *) {
            storage.protection.useHardening(hardening ?? SettingsModel().privateHardening)
        }
        if let proxy {
            storage.proxy = WebKitProxyBridge(controller: proxy, spaceID: nil)
        }
        let space = SpacesModel(storage: storage)
        tabs = TabsModel(store: nil, usesStartPage: true) { [scripts, downloads] restoration in
            let engine: any PageEngine
            #if DEBUG
                #if os(macOS)
                    let options = CommandLine.arguments
                    let isFixture = options.contains("-uitest-native") || options.contains("-uitest-article")
                    let page = offlineDocument ?? (isFixture ? UITestOptions.shore : nil)
                #else
                    let page = offlineDocument
                #endif
                if let page {
                    engine = WebKitPage(storage: storage, restoration: restoration, simulated: page)
                } else {
                    engine = space.page(restoring: restoration)
                }
            #else
                engine = space.page(restoring: restoration)
            #endif
            let browser = BrowserModel(engine: engine, restoration: restoration)
            browser.navigation.scripts = scripts
            browser.navigation.downloads = downloads
            return browser
        }
    }
}
