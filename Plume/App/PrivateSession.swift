import Foundation

/// Owns one private window without access to the ordinary registry or its services.
final class PrivateSession {
    /// The tab list and its memory-only page factory.
    let tabs: TabsModel

    /// The per-window site blocks, never backed by persistent storage.
    let scripts = ScriptPolicy()
    /// Only completed, quarantined files survive this window.
    let downloads = DownloadsModel(privateWindow: true)

    /// Creates a separate website data store for this window.
    ///
    /// - Parameter offlineDocument: Synthetic page used only in a Debug build.
    init(offlineDocument: String? = nil) {
        let storage = WebKitStorage()
        let space = SpacesModel(storage: storage)
        tabs = TabsModel(store: nil, usesStartPage: true) { [scripts, downloads] restoration in
            let engine: any PageEngine
            #if DEBUG
                if offlineDocument != nil || CommandLine.arguments.contains("-uitest-native")
                    || CommandLine.arguments.contains("-uitest-article")
                {
                    engine = WebKitPage(
                        storage: storage, restoration: restoration,
                        simulated: offlineDocument ?? UITestOptions.shore)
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
