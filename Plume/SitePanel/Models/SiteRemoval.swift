import Foundation

/// Everything that Forget Site removes, captured when the person confirms.
///
/// The page can move on, or the panel can close, while the work waits for storage. Nothing here looks at the page again
/// to find out which site was meant.
struct SiteRemoval {
    /// What the panel may say afterwards.
    enum Outcome {
        /// Every store confirmed that it holds nothing more about the site.
        case complete
        /// Website data and visits are gone, but a saved choice may remain.
        case choicesRemain
        /// Website data or visits may remain.
        case dataRemains
    }

    /// The confirmed site’s HTTPS authority.
    let site: String
    private let host: String
    private let address: WebAddress
    private let page: PageNavigation
    private let store: WebKitStorage
    private let group: WebsiteRemoval?
    private let permissions: SitePanelModel
    private let scripts: ScriptPolicy?
    private let exceptions: HTTPExceptions?
    private let forgetVisits: (String) async throws -> Void
    #if !PLUME_STORE
        private let clearChromium: ((WebAddress) async -> Bool)?
        private let usesChromium: Bool
    #endif

    /// Captures the owners of the site’s data, or fails when the page shows another site or browses privately.
    ///
    /// - Parameters:
    ///   - site: The authority shown in the panel.
    ///   - page: The page that opened it.
    ///   - store: The website data of its space.
    ///   - group: The site’s own records, if it has any.
    ///   - permissions: The device choices of its space.
    init?(
        site: String, page: PageNavigation, store: WebKitStorage, group: WebsiteRemoval?, permissions: SitePanelModel
    ) {
        guard page.privacyStore === store, page.secureSite == site, let forgetVisits = page.forgetVisits,
            case .web(let address, _) = page.location, let host = address.url.host()
        else { return nil }
        self.site = site
        self.host = host
        self.address = address
        self.page = page
        self.store = store
        self.group = group
        self.permissions = permissions
        self.forgetVisits = forgetVisits
        scripts = page.scripts
        exceptions = page.httpExceptions
        #if !PLUME_STORE
            clearChromium = page.clearChromiumSite
            usesChromium = page.engine == .chromium
        #endif
    }

    /// Removes everything it can.
    ///
    /// One store that fails doesn’t keep the others from trying.
    ///
    /// - Returns: Whether something may remain.
    func run() async -> Outcome {
        page.panels.permit(nil)
        var choicesGone = await forgetScripts()
        permissions.reset(site)
        if page.secureSite == site { page.changeZoom?(0) }
        choicesGone = store.forgetChoices(for: site) && choicesGone
        choicesGone = await exceptions?.forget(host: host) != false && choicesGone
        await permissions.flushLocation()
        choicesGone = !permissions.locationError && choicesGone
        return await forgetData() ? choicesGone ? .complete : .choicesRemain : .dataRemains
    }

    /// Takes back autoplay and downloads without a question.
    ///
    /// Blocked scripts stay.
    private func forgetScripts() async -> Bool {
        guard let scripts else { return true }
        await scripts.prepare()
        scripts.setAutoplay(site, allow: false)
        await scripts.flush()
        let trust = scripts.downloads
        await trust.prepare()
        trust.set(site, allow: false)
        await trust.flush()
        return scripts.ready && !scripts.autoplay.contains(site) && scripts.playbackFailure != site && trust.ready
            && trust.failedSite != site
    }

    private func forgetData() async -> Bool {
        var isGone = true
        for name in site.contains(":") ? [site] : [site, site + ":443"] {
            do { try await forgetVisits(name) } catch { isGone = false }
        }
        do { try await group?.remove() } catch { isGone = false }
        #if !PLUME_STORE
            if usesChromium { isGone = await clearChromium?(address) == true && isGone }
        #endif
        return isGone
    }
}
