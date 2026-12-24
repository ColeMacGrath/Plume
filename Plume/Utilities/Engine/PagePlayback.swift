import Observation

/// Whether a Chromium page was refused protected playback and WebKit is worth offering.
///
/// The engine reports only that a refusal happened. A page can fake one, and many ask for protected playback just to
/// tell browsers apart. So this state never changes the engine. It only decides when a person may see the offer.
@Observable final class PagePlayback {
    private var refused = false
    private var settled = false
    @ObservationIgnored private weak var page: PageNavigation?

    /// Connects the page once, when it is created.
    ///
    /// - Parameter page: The owner.
    func attach(_ page: PageNavigation) { self.page = page }

    /// The verified site to offer WebKit for, or nil when there is nothing to ask.
    ///
    /// Peeks, sign-in windows, the inactive side of a split and sites declined earlier never ask.
    var site: String? {
        guard refused, settled, let page, page.engine == .chromium, !page.passive, !page.previewOnly,
            page.finishAuthentication == nil, page.externalCallback == nil, page.replacePage != nil,
            page.failure == nil, let site = page.secureSite, let engines = page.engines, engines.available,
            !engines.declinedPlayback.contains(site)
        else { return nil }
        return site
    }

    /// Notes that Chromium refused this document's request, and waits for a load in progress to finish.
    func refuse() {
        refused = true
        if page?.isLoading == false { settled = true }
    }

    /// Lets a refusal from this load reach the person.
    func finished() { settled = true }

    /// Forgets the refusal when a new document replaces the old one, or the page closes.
    func forget() {
        refused = false
        settled = false
    }

    /// Hides the offer for this site in the whole space until Plume quits.
    ///
    /// - Parameter site: The site the person saw.
    func decline(_ site: String) {
        guard site == self.site else { return }
        page?.engines?.declinePlayback(on: site)
    }
}
