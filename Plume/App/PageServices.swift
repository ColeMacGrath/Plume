import Foundation

/// The services of one space that every ordinary page needs, on Mac, iPhone and iPad.
struct PageServices {
    private let space: SpacesModel
    private let downloads: DownloadsModel
    private let scripts: ScriptPolicy?
    private let history: LibraryModel?
    private let library: LibraryAccess?
    private let httpExceptions: HTTPExceptions
    private weak var sessions: WindowSessions?

    /// Collects the services once, before the first page of a window exists.
    ///
    /// - Parameter sessions: The space’s windows, which this value never keeps alive.
    init(_ sessions: WindowSessions) {
        space = sessions.space
        downloads = sessions.downloads
        scripts = sessions.scripts
        history = sessions.history
        library = LibraryAccess.ordinary(sessions)
        httpExceptions = sessions.httpExceptions
        self.sessions = sessions
    }

    /// Creates the page of one tab.
    ///
    /// - Parameter restoration: The destination, or the state that a sleeping tab kept.
    /// - Returns: A page that hasn’t loaded anything yet.
    func page(_ restoration: PageRestoration) -> BrowserModel {
        let browser = BrowserModel(engine: space.page(restoring: restoration), restoration: restoration)
        browser.navigation.allowsSiteIcon = true
        return browser
    }

    /// Lets a page record visits, save files and follow the space’s site rules.
    ///
    /// - Parameter model: A page of this space.
    func connect(_ model: BrowserModel) {
        let page = model.navigation
        if let history, space.identifier != nil {
            page.onVisit = { [weak history, weak space] address, title in
                guard let space, !space.removing, !space.removed else { return }
                history?.record(address, title: title)
            }
        }
        if let library, let history {
            page.forgetVisits = { [weak history, weak sessions] authority in
                await history?.flush()
                try await library.store.eraseHistory(in: library.space, authority: authority, since: .distantPast)
                sessions?.forgetClosedTabs()
            }
        }
        if page.scripts == nil { page.scripts = scripts }
        page.httpExceptions = httpExceptions
        page.downloads = downloads
        #if os(macOS)
            page.pickFiles = UploadPicker.choose
        #endif
    }
}
