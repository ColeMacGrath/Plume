import SwiftUI

/// A tab as the touch interface handles it: one identity over Plume’s tab list and the page that may be alive in it.
final class TouchTab: Identifiable {
    /// The identity in the tab list.
    let id: UUID
    /// The list that owns the tab.
    ///
    /// A tab of another space stays usable while a circle covers it.
    let model: TabsModel
    /// The web view on screen, set by the view that shows it.
    weak var document: (any TouchPage)?
    /// Whether Back can show the shelf after this pin replaced a start page.
    var returnsToStart = false

    /// Creates the handle.
    ///
    /// - Parameters:
    ///   - id: The identity in the tab list.
    ///   - model: The list that owns the tab.
    init(id: UUID, model: TabsModel) {
        self.id = id
        self.model = model
    }

    /// The saved state of the tab, absent once it closed.
    var record: Tab? { model.tab(id) }

    /// The page, absent while the tab sleeps or shows a start page.
    var browser: BrowserModel? {
        // Reading the current page follows every wake and every replacement.
        let current = model.current
        return (model.session.selection == id ? current : model.livePage(id)) as? BrowserModel
    }

    /// The state of the page.
    var page: PageNavigation? { browser?.navigation }

    /// The HTML file from this device, only while the tab is on screen.
    var file: LocalHTMLPage? { model.session.selection == id ? model.localPage : nil }

    /// Whether the tab shows the start page.
    var isBlank: Bool { browser == nil && record?.address == nil && record?.localFile != true }

    /// Whether Plume explains a problem instead of the page.
    var failed: Bool { browser.map { $0.phase == .failed || $0.navigation.failure != nil } ?? false }

    /// The address of the page on screen, or of the one that is opening or failed to open.
    ///
    /// Until a page arrives, ``record`` still holds the address before it, or none in a new tab.
    var address: WebAddress? {
        guard let browser else { return record?.address }
        if let retry = browser.navigation.retryAddress, browser.navigation.failure != nil { return retry }
        if case .web(let address, _) = browser.navigation.location { return address }
        return browser.openingAddress ?? record?.address
    }

    /// The site of ``address``, or nothing without one.
    var host: String { address?.authority ?? "" }

    /// Whether the page came over an open connection.
    var isInsecure: Bool {
        if let page, page.failure == nil, case .web(_, false) = page.location { true } else { false }
    }

    /// The name for cards and strips.
    var title: String { record.map(model.caption) ?? "" }
    /// The page’s small picture and name.
    var badge: PageDecoration { model.decoration(for: id) }
    /// Whether the site stands on the shelf.
    var isPinned: Bool { record?.pinned == true }
    /// Whether the site on screen is the pinned one, not another that the pinned tab moved on to.
    var isPinnedHere: Bool { record.map { $0.pinned && !model.isAway($0) } == true }
    /// Whether Pin or Unpin can do what it says.
    ///
    /// A pinned tab that moved on to another site needs room for a second one.
    var canPin: Bool { record.map { $0.address != nil && (!model.isAway($0) || model.hasRoom) } == true }
    /// Whether the page can go back or return to the shelf.
    var canGoBack: Bool {
        guard let page else { return false }
        if page.failure != nil, browser?.phase == .ready { return true }
        return page.canGoBack || canReturnToStart
    }
    /// Whether the pin can reveal the shelf without replacing a document.
    var canReturnToStart: Bool { returnsToStart && isPinned && model.canShowStartPage }
    /// Whether the page can go forward.
    var canGoForward: Bool { page?.canGoForward == true && page?.failure == nil }
    /// Whether the page is loading.
    var isLoading: Bool { page?.isLoading == true }
    /// How much of the page has arrived.
    var progress: Double { page?.progress ?? 0 }
    /// Whether pulling the page down may mean something else than scrolling.
    ///
    /// - Parameter point: The finger, in the window.
    /// - Returns: True when nothing under the finger can scroll up.
    func isAtTop(under point: CGPoint) -> Bool {
        isBlank || failed || (file?.isAtTop(under: point) ?? document?.isAtTop(under: point)) != false
    }

    /// Stops loading.
    func stop() { browser?.perform(.stop) }

    /// Returns to the page before this one, or to what stood under a message.
    ///
    /// - Returns: False when the start page has to come back instead, which changes the tab.
    func goBack() -> Bool {
        guard let browser else { return false }
        if browser.navigation.failure != nil, browser.phase == .ready { browser.returnToPage(); return true }
        guard browser.navigation.canGoBack else { return false }
        browser.perform(.back)
        return true
    }

    /// Goes to the next page.
    func goForward() { browser?.perform(.forward) }

    /// Loads the page again, or repeats the request that failed.
    func reload() {
        if let file { return file.reload() }
        guard let browser else { return }
        if browser.phase == .failed {
            if model.session.selection == id { model.retrySelected() }
        } else if browser.navigation.failure != nil {
            browser.retryFailure()
        } else {
            browser.perform(.reload)
        }
    }

    /// Opens an address or searches for words.
    ///
    /// - Parameter text: What a person typed.
    /// - Returns: False if it can’t become a safe request.
    func open(_ text: String) -> Bool {
        if let browser { return browser.submit(text) }
        guard let address = SearchProviders.shared.submitted(text) else { return false }
        return open(address)
    }

    /// Opens a checked address.
    ///
    /// - Parameter address: The destination.
    /// - Returns: False if the page can’t leave now.
    func open(_ address: WebAddress) -> Bool {
        guard let browser else { return model.session.selection == id && model.visitFromStart(address) }
        if browser.phase == .failed { return model.session.selection == id && model.startOver(with: address) }
        return browser.submit(address)
    }
}
