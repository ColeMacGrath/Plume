// plume-allow: WebKit’s menus, key flags and pictures are UIKit types on iPhone and iPad.
import Foundation
import WebKit
#if DEBUG
    import os
#endif

/// The lifetime of one page and the native view a window borrows to display it.
protocol PageEngine: AnyObject {
    /// The history, loading and committed security state for this page.
    var status: PageNavigation { get }

    /// Sends a command to the open page.
    ///
    /// - Parameter command: A user request from the browser controls.
    func perform(_ command: PageCommand)

    /// Opens the saved document on first use and returns its view until the page closes.
    ///
    /// - Parameter report: Receives the outcome of loading the document or losing its content process.
    /// - Returns: The same view on repeated calls until close.
    func open(report: @escaping (Bool) -> Void) -> PlatformView

    /// Checks playback, capture and possible edits before releasing an inactive page.
    ///
    /// - Parameter allowPicture: Whether this window permits snapshots.
    /// - Returns: The in-memory state, or nil if release is unsafe.
    func prepareForSleep(allowPicture: Bool) async -> PageRestoration?

    /// Checks for unsaved input and work that an automatic engine change would interrupt.
    /// - Returns: True only while this document can be reopened by a space preference change.
    func allowsDefaultSwitch() async -> Bool

    /// Stops the current load and releases the page, if open.
    func close()
}

/// A per-tab, in-memory store for services on one private device.
///
/// The tab hands it off directly without serialization or host lookup.
final class LocalHTTPSession {
    fileprivate let storage = WebKitStorage()
    fileprivate weak var owner: WebKitStorage?
    private let host: String?

    fileprivate init(_ visit: HTTPDestination, owner: WebKitStorage?) {
        host = visit.plain.host()
        self.owner = owner
    }

    /// Checks a destination before the selected tab passes its session to another service.
    ///
    /// - Parameter visit: The pending native HTTP choice.
    /// - Returns: True for the same private IP, regardless of the separately approved port.
    func matches(_ visit: HTTPDestination) -> Bool {
        visit.isRouter && host != nil && visit.plain.host() == host
    }
}

/// A browser page bound to one website data store.
final class WebKitPage: NSObject, PageEngine, WKNavigationDelegate {
    let status = PageNavigation()
    /// Every open WebKit page in the app, because WebKit's capture rules cross windows and spaces.
    private static let live = NSHashTable<WebKitPage>.weakObjects()
    private var interrupted: (devices: Set<DeviceRequest.Resource>, limit: ContinuousClock.Instant)?
    /// Whether this page was just allowed to capture and hasn't started yet.
    private var joining = false
    private var returning: Task<Void, Never>?
    private var observations: [NSKeyValueObservation] = []
    private var active: WKNavigation?
    private var pendingScripts = false
    private var pendingAutoplay: String?
    private var pendingAutoplayPreferences: WKWebpagePreferences?
    private var committedAutoplay: String?
    private var committedAutoplayPreferences: WKWebpagePreferences?
    // Retain granted preferences only while their WebKit history items still exist.
    private var autoplayHistory: NSMapTable<WKBackForwardListItem, WKWebpagePreferences>?
    private var firstFrameRevision: UUID?
    private var pendingProtection = DocumentProtection()
    private var pendingProtectionRevision: Int?
    // Only history loaded after a changed default needs explicit evidence. Weak,
    // pointer-identity keys cannot migrate to another item at the same URL.
    private let protectionHistory = NSHashTable<WKBackForwardListItem>(
        options: [.weakMemory, .objectPointerPersonality], capacity: 0)
    private var protectionHistoryRevision: Int?
    private var proxyRevision: UInt64 = 0
    private var pendingProxyDecision: ProxyDecision = .direct
    private var failingURL: URL?
    /// The load that was answered with an empty 404, and the start page of that server.
    private var missing: (navigation: WKNavigation, site: WebAddress)?
    private var missingScriptRules = false
    private var permitsLocalResponse = false
    private var pendingAddress: WebAddress?
    private var upgrade: HTTPDestination?
    /// The last answer about a work account or a certificate.
    ///
    /// Agreeing once lasts while the tab stays on that server.
    #if os(macOS)
        private var workAnswer: (server: String, visit: WKNavigation?, answer: Task<WorkProof?, Never>)?
    #endif
    private var routerReview: HTTPDestination?
    /// The submission behind the secure attempt if it asked for a public site over HTTP.
    private var plainRequest: WebAddress?
    private weak var secureAttempt: WKNavigation? {
        didSet {
            if secureAttempt == nil {
                routerReview = nil
                plainRequest = nil
            }
        }
    }
    #if PLUME_STORE
        /// This version has no assistant connection.
        private var assistant: Bool { false }
        private func assistantScripts(_ url: URL?) -> Bool { false }
    #else
        private let assistant: Bool
        /// The native decision applied only to validated assistant navigations.
        enum AssistantScriptGrant {
            /// One approved HTTPS authority.
            case site(String)
            /// All eligible main documents in this temporary connection.
            case session
        }

        /// Absent unless the person explicitly allowed website scripts.
        var assistantScriptGrant: AssistantScriptGrant?

        private func assistantScripts(_ url: URL?) -> Bool {
            guard assistant, let assistantScriptGrant, let url, let address = WebAddress.assistantDestination(url)
            else { return false }
            switch assistantScriptGrant {
            case .site(let authority): return address.authority == authority
            case .session: return true
            }
        }

        /// Requires a visible host even when checking the status of a provisional document.
        var visibleAssistantWindow: Bool {
            // NSView.window is unretained. Hold it during this synchronous main-actor check.
            guard assistant, let page, !page.isHiddenOrHasHiddenAncestor, let window = unsafe page.window,
                window.occlusionState.contains(.visible)
            else { return false }
            return true
        }

        /// Whether this temporary document remains visible and authenticated outside key-window focus.
        var visibleAssistantPage: Bool {
            guard visibleAssistantWindow, let page, let url = page.url, case .web(let address, true) = status.location,
                url == address.url,
                page.serverTrust != nil, page.hasOnlySecureContent, !provisional, !page.isLoading, report != nil
            else { return false }
            return true
        }
    #endif
    private let isolatedVisit: HTTPDestination?
    private let chosenEngine: EngineKind?
    private var permittedRequest: HTTPDestination?
    private var permittedResponse: HTTPDestination?
    #if os(macOS)
        private var exitControl: NSView?
        private var leavingFullScreen = false
    #endif
    private var clickedResource: URL?
    private var generatedResource: TransferPolicy.GeneratedRequest?
    private weak var clickedNavigation: WKNavigation?
    /// The HTTPS server that answers the load in progress, whatever the request’s method.
    private var issuer: WebAddress?
    private var pendingGenerated: WebTransfer?
    private var pendingGeneratedID: UUID?
    private var nativeNavigation = false
    // WebKit can interrupt the document load before it delivers the new download.
    private var downloadHandoff:
        (
            navigation: WKNavigation?, action: WKNavigationAction?, response: WKNavigationResponse?, source: URL,
            document: UUID, generated: TransferPolicy.GeneratedRequest?, ordinary: Bool
        )?
    private var documentID = UUID()
    #if os(iOS)
        /// Whether iOS ended the page’s process and the page still has to load again.
        private var isLost = false
        /// When a lost page last loaded again by itself.
        private var recovered: ContinuousClock.Instant?
        /// Whether the load in progress is that one.
        private var isRecovering = false
        /// When the page last came on screen.
        private var appeared: ContinuousClock.Instant?
        private var activation: (any NSObjectProtocol)?
    #endif
    // A provisional navigation cancelled because it redirected to another app.
    private var appHandoff: WKNavigation?
    // A provisional navigation cancelled because its redirect belongs to an app that waits on this Mac.
    #if os(macOS)
        private var loopbackHandoff: WKNavigation?
    #endif
    private var appOffer: Task<Void, Never>?
    private var iconDocument: UUID?
    private var edits: PageEdits?
    private var printButton: PagePrintButton?
    #if os(macOS)
        private var loginFields: LoginFields?
        private var passkeyBridge: PasskeyBridge?
    #endif
    private var locationBridge: LocationBridge?
    /// Where websites' positions come from, replaced by a fixed place in tests.
    var positions: any PositionSource = SiteLocation.source
    private lazy var place = SiteLocation(status: status, source: positions) { [weak self] document, _, answer in
        self?.locationBridge?.send(answer, to: document)
    }
    private var provisional = false {
        didSet { status.awaitingSiteCommit = provisional }
    }
    private var hasDisplayedPage = false
    private var page: WKWebView?
    private var report: ((Bool) -> Void)?
    private var awaitingInitialRequest = false

    private var unavailable: PlatformView?
    private let storage: WebKitStorage?
    private weak var restoredNavigation: WKNavigation?
    private var restoration: PageRestoration?
    private var resume: Task<Void, Never>?
    private var position: (URL, CGPoint)?
    private let simulated: String?
    private var initialLoad: Task<Void, Never>?
    #if !PLUME_STORE
        private weak var pageColors: PageColors?
    #endif
    private var installedRules = false
    private let starter: StarterRules
    private var startFailure: Task<Void, Never>?
    private let start: (WKWebView, String) -> WKNavigation?

    /// Creates an unopened page with a replaceable document loader for failure tests.
    ///
    /// - Parameters:
    ///   - storage: A shared space, or nil for a fresh isolated in-memory view.
    ///   - restoration: An optional destination and state from the same tab.
    ///   - assistant: Restrict a temporary assistant window to HTTPS main-frame visits.
    ///   - starter: The list compiler that must finish before any remote page can load.
    ///   - simulated: Supplies saved HTML for initial loads, subsequent addresses and reloads in tests.
    ///   - start: Starts the document load or returns nil when WebKit refuses it.
    init(
        storage: WebKitStorage? = nil,
        restoration: PageRestoration? = nil,
        assistant: Bool = false,
        starter: StarterRules = .shared,
        simulated: String? = nil,
        start: @escaping (WKWebView, String) -> WKNavigation? = { $0.loadHTMLString($1, baseURL: nil) }
    ) {
        #if !PLUME_STORE
            self.assistant = assistant
        #endif
        isolatedVisit = restoration?.httpVisit
        chosenEngine = restoration?.engine
        var local: LocalHTTPSession?
        if let visit = restoration?.httpVisit {
            if visit.isRouter {
                if let storage, let prior = restoration?.localSession, prior.owner === storage, prior.matches(visit) {
                    local = prior
                } else {
                    local = LocalHTTPSession(visit, owner: storage)
                }
            }
            let isolated = local?.storage ?? WebKitStorage()
            if isolated.proxy == nil, let proxy = storage?.proxy {
                isolated.proxy = proxy.separate()
            }
            self.storage = isolated
        } else {
            self.storage = storage
        }
        self.restoration = restoration
        self.starter = starter
        #if DEBUG
            let words = CommandLine.arguments
            let article = words.contains("-uitest-article") || words.contains("-uitest-native")
            // A test can bring its own offline page: -uitest-page <percent-encoded HTML>. Xcode changes quotes and line
            // breaks in an argument.
            let own = words.firstIndex(of: "-uitest-page")
                .flatMap { $0 + 1 < words.count ? words[$0 + 1].removingPercentEncoding : nil }
            self.simulated = simulated ?? own ?? (article ? Self.document : nil)
            // Only a site with a certificate may ask questions. That trust covers just the first document of the test.
            if own != nil, words.contains("-uitest-page-trusted") { uploadExample = restoration?.address }
        #else
            self.simulated = simulated
        #endif
        self.start = start
        super.init()
        status.localSession = local
    }

    private static let document = """
        <!doctype html>
        <html lang="en"><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <meta name="color-scheme" content="light dark">
        <title>Flight feathers</title>
        <style>
          body { margin: 0; background: light-dark(#f7f6f2,#202122); color: light-dark(#252724,#efeee8);
                 font: 18px/1.55 system-ui; display: grid; min-height: 100vh; place-items: center }
          article { max-width: 30em; padding: 2em }
          small { font: 600 12px system-ui; letter-spacing: .17em; color: light-dark(#526856,#abc8ac) }
          h1 { font: 500 clamp(40px,6vw,68px)/1.1 Georgia,serif; margin: .28em 0 }
          ::selection { color: #101a1c; background: #ffe088 }
          ::search-text { color: #101a1c; background: #ffe088 }
          p { margin: .8em 0 0 }
        </style>
        <article><small>FIELD NOTES  /  01</small>
        <h1>Flight feathers</h1>
        <p>Run a finger against the grain of a feather and its smooth surface splits into strands.
        Stroke it the other way and tiny hooks catch again, stitching the strands back together.</p></article></html>
        """

    func open(report: @escaping (Bool) -> Void) -> PlatformView {
        if let page { return page }
        if let unavailable { return unavailable }
        let configuration = WKWebViewConfiguration()
        if status.finishAuthentication == nil {
            let observer = PageEdits()
            observer.install(in: configuration.userContentController)
            edits = observer
            // Private windows can't print, so their pages keep WebKit's own function.
            if status.onPrintRequest != nil, !assistant {
                let button = PagePrintButton()
                button.install(in: configuration.userContentController)
                button.requested = { [weak self] in
                    guard let self, !provisional, status.failure == nil, status.canAnswerDevice else { return }
                    status.onPrintRequest?()
                }
                printButton = button
            }
        }
        // Sign-in windows for other apps run no script of Plume's.
        if !assistant, status.finishAuthentication == nil {
            #if os(macOS)
                let fields = LoginFields()
                fields.install(in: configuration.userContentController)
                fields.changed = { [weak self] in self?.status.login.offer(self?.provisional == false ? $0 : nil) }
                fields.moved = { [weak self] step in
                    guard let login = self?.status.login else { return }
                    if step == 0 { _ = login.confirm() } else { login.move(step) }
                }
                fields.submitted = { [weak self] in
                    self?.status.login.submitted(name: $0, password: $1, origin: $2)
                }
                status.login.fill = { [weak fields] in
                    await fields?.fill(name: $0, password: $1, origin: $2) == true
                }
                status.login.showsPassword = { [weak fields] in await fields?.showsPassword() }
                loginFields = fields
                if storage?.logins != nil {
                    let bridge = PasskeyBridge()
                    bridge.install(in: configuration.userContentController)
                    bridge.requested = { [passkeys = status.passkeys] text, origin, clicked in
                        await passkeys.answer(text, origin: origin, clicked: clicked)
                    }
                    passkeyBridge = bridge
                }
            #endif
            if storage?.ordinary == true {
                // Private pages never get the location.
                let places = LocationBridge()
                places.install(in: configuration.userContentController)
                places.requested = { [weak self] in self?.locate($0) }
                locationBridge = places
            }
        }
        #if os(macOS)
            configuration.preferences.isElementFullscreenEnabled = !assistant && status.makeFullScreenNotice != nil
        #else
            configuration.preferences.isElementFullscreenEnabled = true
        #endif
        configuration.preferences.isFraudulentWebsiteWarningEnabled = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.upgradeKnownHostsToHTTPS = true
        configuration.defaultWebpagePreferences.preferredHTTPSNavigationPolicy = .errorOnFailure
        if #available(macOS 27, *) {
            configuration.defaultWebpagePreferences.globalPrivacyControlEnabled = true
        }
        status.privacyStore = storage
        status.proxyController = storage?.proxy?.controller
        status.proxySpaceID = storage?.proxy?.spaceID
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        // Deny autoplay before the first document begins. Navigation preferences can
        // subsequently grant an exception only for an authenticated site rule.
        let autoplayReady: Bool
        switch PrivateWebKit.live.setAutoplay(false, on: configuration.defaultWebpagePreferences) {
        case .applied, .unavailable: autoplayReady = true
        case .restorationFailed: autoplayReady = false
        }
        configuration.allowsAirPlayForMediaPlayback = false
        let version = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        #if os(macOS)
            configuration.applicationNameForUserAgent = "Version/\(version).0 Safari/605.1.15"
        #else
            configuration.applicationNameForUserAgent = "Version/\(version).0 Mobile/15E148 Safari/604.1"
            // An iPhone otherwise takes every playing video full screen.
            configuration.allowsInlineMediaPlayback = true
            configuration.allowsPictureInPictureMediaPlayback = true
        #endif

        let boundary = storage ?? WebKitStorage()
        #if !PLUME_STORE
            let binding: PageColors?
            if #available(macOS 27.3, *), status.finishAuthentication == nil {
                binding = PageColors(
                    settings: boundary.colors, preferences: configuration.preferences, address: restoration?.address)
            } else {
                binding = nil
            }
            pageColors = binding
        #endif
        guard autoplayReady,
            let view = boundary.makeView(
                configuration: configuration, window: status.extensionWindow)
        else {
            startFailure?.cancel()
            startFailure = Task {
                guard !Task.isCancelled else { return }
                report(false)
            }
            let placeholder = PlatformView()
            unavailable = placeholder
            return placeholder
        }
        #if !PLUME_STORE
            (view as? DocumentSurface)?.pageColors = binding
        #endif
        #if os(macOS)
            view.allowsBackForwardNavigationGestures = true
            view.underPageBackgroundColor = .windowBackgroundColor
            view.allowsMagnification = true
        #endif
        (view as? any ShieldedPage)?.gestureOwner = status
        status.certificate = { [weak self, weak view] in
            guard let self, let view, page === view, !provisional, status.failure == nil,
                case .web(let address, true) = status.location
            else { return nil }
            return ConnectionInfo.read(view, address: address)
        }
        #if os(macOS)
            status.output = { [weak self, weak view] window in
                guard let self, let view, page === view, let content = window.contentView,
                    view.isDescendant(of: content), let url = view.url
                else { return nil }
                let identity = documentID
                return { [weak self, weak view, weak window] file in
                    guard let self, let view, let window, view === page, let content = window.contentView,
                        view.isDescendant(of: content),
                        window.isKeyWindow, window.attachedSheet == nil, !view.isHiddenOrHasHiddenAncestor,
                        !provisional, documentID == identity, view.url == url, status.failure == nil,
                        !status.isLoading, status.exitWebsite == nil, status.panels.question == nil,
                        status.panels.popup == nil, let operation = PagePrinting.operation(view, file: file)
                    else { return false }
                    if file != nil { return await PagePrinting.save(operation, in: window) }
                    // AppKit takes an optional raw context. No pointer or callback crosses this boundary.
                    unsafe operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
                    return true
                }
            }
        #else
            status.output = { [weak self, weak view] window in
                guard let self, let view, page === view, view.window === window, view.url != nil else { return nil }
                let identity = documentID
                return { [weak self, weak view] _ in
                    guard let self, let view, view === page, FrontWindow.holds(view),
                        !view.isHiddenOrHasHiddenAncestor, !provisional, documentID == identity,
                        status.failure == nil, !status.isLoading, status.panels.question == nil,
                        status.panels.popup == nil
                    else { return false }
                    return await PagePrinting.present(view)
                }
            }
        #endif
        status.installSignals = { [weak self, weak view] site, receive in
            guard let self, let view, let token = status.alertToken,
                status.canAnswerDevice, status.secureSite == site
            else { return false }
            let identity = documentID
            let bridge = PageSignals(
                view: view, site: site,
                accepts: { [weak self, weak view] in
                    guard let self, let view, view === page, documentID == identity, !provisional,
                        status.alertToken == token, status.secureSite == site, status.runningScripts,
                        !status.previewOnly, status.finishAuthentication == nil, !view.isLoading,
                        view.serverTrust != nil, view.hasOnlySecureContent, let url = view.url,
                        let address = WebAddress(url), url.scheme?.lowercased() == "https"
                    else { return false }
                    return DeviceRequest.authority(address) == site
                }, received: receive)
            status.cancelSignals = { bridge.stop() }
            return await bridge.start()
        }
        status.tabPicture = { [weak self] sidebar in await self?.cardPicture(sidebar: sidebar) }
        status.containsText = { [weak self, weak view] phrase in
            guard let self, let view, view === page, !provisional, !status.previewOnly,
                status.finishAuthentication == nil, status.failure == nil, !status.failed,
                hasDisplayedPage, !status.isLoading, let url = view.url,
                case .web(let address, _) = status.location, address.url == url
            else { return false }
            let identity = documentID
            let found = await DocumentSearch.contains(phrase, in: view)
            return found && !Task.isCancelled && view === page && identity == documentID && !provisional
                && !status.isLoading && !status.failed && view.url == url
        }
        status.find = { [weak self, weak view] text, backwards, completion in
            guard let self, let view, page === view, !provisional, status.failure == nil,
                text.utf8.count <= 2048
            else { completion(false); return }
            let identity = documentID
            let configuration = WKFindConfiguration()
            configuration.backwards = backwards
            configuration.wraps = true
            configuration.caseSensitive = false
            view.find(text, configuration: configuration) { [weak self, weak view] result in
                completion(self?.page === view && self?.documentID == identity && result.matchFound)
            }
        }
        status.changeZoom = { [weak self] direction in self?.changeZoom(direction) }
        view.navigationDelegate = self
        view.uiDelegate = self
        status.stopLocation = { [weak self] in self?.place.refuse() }
        status.onPresenter = { [weak self] in self?.place.ask() }
        status.canAnswer = { [weak self, weak view] in
            guard let self, !status.passive, !status.previewOnly, status.peek == nil, let view, view === page,
                FrontWindow.holds(view), !view.isHiddenOrHasHiddenAncestor,
                !provisional, status.exitWebsite == nil, status.failure == nil, self.report != nil,
                view.serverTrust != nil,
                view.hasOnlySecureContent,
                let url = view.url, let address = WebAddress(url), url.scheme?.lowercased() == "https"
            else { return false }
            return status.secureSite == DeviceRequest.authority(address)
        }
        status.endCallDocument = { [weak self, weak view] in
            guard let self, let view, self.page === view, status.hasCall else { return }
            let notify = self.report
            close()
            status.failure = .callEnded
            notify?(false)
        }
        status.stopCapture = { [weak view] in
            view?.setCameraCaptureState(.none, completionHandler: nil)
            view?.setMicrophoneCaptureState(.none, completionHandler: nil)
        }
        status.resumeCapture = { [weak self, weak view] resource in
            guard let self, let view, self.page === view, status.hasCall else { return }
            resume(resource, in: view)
        }
        Self.live.add(self)
        self.report = report
        page = view
        status.scripts?.webKitPages.add(self)
        edits?.attach(view)
        printButton?.attach(view)
        #if os(macOS)
            loginFields?.attach(view)
            passkeyBridge?.attach(view)
            if status.extensionWindow != nil, let windows = storage?.extensions?.windows {
                status.extensionFocus = { [weak view, weak windows] focused in
                    if let view { windows?.select(view, focused: focused) }
                }
            }
        #endif
        locationBridge?.attach(view)
        #if os(iOS)
            (view as? DocumentSurface)?.appeared = { [weak self] in self?.returned() }
            activation = NotificationCenter.default.addObserver(forName: FrontWindow.changed, object: nil, queue: .main)
            {
                [weak self] _ in MainActor.assumeIsolated { self?.returned() }
            }
        #endif
        #if os(macOS)
            status.takeLinkAction = { [weak self, weak view] in
                guard let self, let view, let targets = edits?.takeContextLink(),
                    let site = childSource(view, targets.frame)
                else { return nil }
                let document = documentID
                let revision = storage?.proxy?.revision
                var actions = PageNavigation.ContextActions()
                if let link = targets.link {
                    actions.open = { [weak self, weak view] in
                        guard let self, let view, document == documentID, childSource(view, targets.frame) == site
                        else {
                            return
                        }
                        let target = storage?.links.cleans(site) == false ? link : LinkPrivacy.clean(link)
                        _ = status.openBackgroundTab?(target)
                    }
                }
                @MainActor func save(_ target: WebAddress?) -> (() -> Void)? {
                    guard let target, targets.frame.isMainFrame, downloadOwner(for: view) != nil,
                        allowsDownload(target.url)
                    else { return nil }
                    return { [weak self, weak view] in
                        guard let self, let view, document == documentID, childSource(view, targets.frame) == site,
                            revision == storage?.proxy?.revision, allowsDownload(target.url),
                            let owner = downloadOwner(for: view)
                        else { return }
                        view.startDownload(using: URLRequest(url: target.url)) {
                            [weak self, weak view, weak owner] download in
                            guard let self, let view, let owner, document == documentID,
                                downloadOwner(for: view) === owner,
                                revision == storage?.proxy?.revision, allowsDownload(target.url),
                                let transfer = WebTransfer(download, menuTarget: target, in: view)
                            else { download.cancel(nil); return }
                            owner.receive(transfer)
                        }
                    }
                }
                actions.image = save(targets.image)
                actions.link = save(targets.link)
                return actions
            }
        #endif
        status.video.attach(view)
        #if os(macOS)
            status.video.acceptsFloating = { [weak self, weak view] site in
                guard let self, let view, view === page, !provisional, status.canAnswerDevice,
                    status.secureSite == site, status.finishAuthentication == nil, !status.paired,
                    !status.showingAlerts, !status.showingScripts, !status.camera, !status.microphone,
                    status.locationSite == nil, status.peek == nil
                else { return false }
                return true
            }
        #endif
        awaitingInitialRequest = true
        observe(view)
        if restoration?.address != nil {
            initialLoad = Task { [weak self, weak view, starter] in
                let rules = await starter.rules()
                guard let self, let view, !Task.isCancelled, self.page === view else { return }
                guard let rules else { self.fail(view); return }
                self.install(rules, in: view)
                if let visit = self.isolatedVisit, visit.isRouter {
                    let filter = await StarterRules.routerRules(for: visit)
                    guard !Task.isCancelled, self.page === view, self.report != nil else { return }
                    guard let filter else { self.fail(view); return }
                    view.configuration.userContentController.add(filter)
                }
                self.begin(view)
            }
        } else {
            // Let the window present its native controls before WebKit starts its content process.
            initialLoad = Task { [weak self, weak view] in
                guard let self, let view, !Task.isCancelled, page === view, self.report != nil,
                    awaitingInitialRequest
                else { return }
                begin(view)
            }
        }
        return view
    }

    private func install(_ rules: WKContentRuleList, in view: WKWebView) {
        guard !installedRules else { return }
        view.configuration.userContentController.add(rules)
        installedRules = true
    }

    private func begin(_ view: WKWebView) {
        if let address = restoration?.address {
            awaitingInitialRequest = false
            if let isolatedVisit, isolatedVisit.plain == address.url {
                let continuing = status.localSession != nil && status.localSession === restoration?.localSession
                let request = isolatedVisit.initialRequest(continuing: continuing)
                permittedRequest = isolatedVisit
                if let simulated {
                    active = view.loadSimulatedRequest(request, responseHTML: simulated)
                } else {
                    active = view.load(request)
                }
            } else if NavigationPolicy.allows(address.url, mainFrame: true, allowsLocal: false) {
                if let simulated {
                    active = view.loadSimulatedRequest(URLRequest(url: address.url), responseHTML: simulated)
                } else {
                    if status.scripts == nil, let interaction = restoration?.interaction {
                        view.interactionState = interaction
                    }
                    if !view.isLoading {
                        if view.backForwardList.currentItem?.url == address.url {
                            active = view.reload()
                        }
                        if active == nil {
                            active = view.load(URLRequest(url: address.url))
                            trackUpgrade(address, navigation: active)
                        }
                    }
                }
            }
        } else {
            if status.scripts == nil, let interaction = restoration?.interaction {
                view.interactionState = interaction
            }
            if !view.isLoading { active = start(view, Self.document) }
        }
        if restoration?.address != nil, !status.recordInitialVisit { restoredNavigation = active }
        if let point = restoration?.offset, let url = restoration?.address?.url ?? URL(string: "about:blank") {
            position = (url, point)
        }
        restoration = nil
        if active == nil && !view.isLoading {
            awaitingInitialRequest = false
            // Leave SwiftUI's makeNSView update before publishing the failure.
            startFailure = Task { [weak self, weak view] in
                guard let view, !Task.isCancelled else { return }
                self?.fail(view)
            }
        }
    }

    #if DEBUG
        /// Allows the fixed, offline picture fixture to exercise WebKit's rendering without TLS.
        var offlinePictureFixture = false

        private func isPictureFixture(_ url: URL) -> Bool {
            guard offlinePictureFixture, simulated != nil else { return false }
            if url.scheme == "https", FakeSite.document(url.host()) != nil { return true }
            switch url.absoluteString {
            case "https://picture.example/": return true
            case "https://mail.example/", "https://calendar.example/":
                return CommandLine.arguments.contains("-uitest-tab-picture")
            default: return false
            }
        }
    #endif

    #if !PLUME_STORE
        /// Prepares a local review only for the same trusted, unedited document in the temporary window.
        /// - Parameters:
        ///   - kind: A fixed read or viewport command.
        ///   - value: An optional literal argument for the command.
        /// - Returns: A limited excerpt, or nil after navigation, dismissal or a failed safety check.
        func reviewedExcerpt(_ kind: DocumentExcerpt.Kind, value: String = "") async -> String? {
            guard assistant, let page, let edits, let url = page.url, WebAddress.assistantDestination(url) != nil,
                case .web(let address, true) = status.location, address.url == url
            else { return nil }
            let document = documentID
            func current() -> Bool {
                !Task.isCancelled && page === self.page && documentID == document && page.url == url
                    && !provisional && report != nil && hasDisplayedPage && !page.isHiddenOrHasHiddenAncestor
                    && page.serverTrust != nil && page.hasOnlySecureContent && !page.isLoading
                    && !status.showsDeviceAccess
                    && status.finishAuthentication == nil
            }
            guard current(), await edits.isClean(page), current(),
                let text = await DocumentExcerpt.read(kind, value: value, from: page), current(),
                await edits.isClean(page), current()
            else { return nil }
            return text
        }
    #endif

    private func cardPicture(maximumSide: CGFloat = 360, sidebar: Bool = false) async -> PlatformImage? {
        guard let page, let edits, let token = status.pictureIdentity, let url = page.url,
            case .web(let address, true) = status.location, address.url == url,
            !Self.signInAddress(url)
        else { return nil }
        let document = documentID
        func transportVerified() -> Bool {
            #if DEBUG
                if isPictureFixture(url) { return true }
            #endif
            return page.serverTrust != nil && page.hasOnlySecureContent
        }
        func current() -> Bool {
            !Task.isCancelled && page === self.page && status.pictureIdentity == token && documentID == document
                && hasDisplayedPage && report != nil && !provisional && !page.isLoading && page.url == url
                && transportVerified()
                && page.cameraCaptureState == .none && page.microphoneCaptureState == .none
        }
        func eligible() async -> Bool {
            guard current(), await edits.allowsPicture(page, sidebar: sidebar), current() else { return false }
            // Temporary cards can show inline playback. Sleeping pictures still require quiet media.
            if sidebar { return true }
            let state = await page.requestMediaPlaybackState()
            return current() && (state == .none || state == .paused)
        }
        guard await eligible() else { return nil }
        var rect = page.bounds
        // WebKit draws from the document origin. Exclude the unused strip behind the fixed sidebar.
        if sidebar { rect.size.width -= page.obscuredContentInsets.left }
        guard !rect.isEmpty, rect.width.isFinite, rect.height.isFinite, rect.minX.isFinite, rect.minY.isFinite,
            rect.width >= 1, rect.height >= 1
        else { return nil }
        let configuration = WKSnapshotConfiguration()
        configuration.rect = rect
        configuration.snapshotWidth = NSNumber(
            value: Double(rect.width * min(1, maximumSide / max(rect.width, rect.height))))
        // A detached background page must finish drawing the checked document too. Request fresh pixels.
        configuration.afterScreenUpdates = true
        guard let image = try? await page.takeSnapshot(configuration: configuration),
            image.isValid, image.size.width > 0, image.size.height > 0, await eligible()
        else {
            return nil
        }
        return image
    }

    /// Limits icon lookup to the origin of a page outside known sensitive routes.
    ///
    /// - Parameter address: The committed web address.
    /// - Returns: The scheme and authority, or nil when the page should use a fallback.
    static func iconOrigin(for address: WebAddress) -> String? {
        guard let scheme = address.url.scheme, !signInAddress(address.url) else { return nil }
        return "\(scheme)://\(address.authority)"
    }

    /// Excludes common sign-in, payment and credential routes even before a form appears.
    ///
    /// - Parameter url: The current committed destination.
    /// - Returns: Whether previews and icon lookups must be withheld.
    nonisolated static func signInAddress(_ url: URL) -> Bool {
        // A server may decode an address more than once. Anything still encoded after three times is suspicious.
        var decoded = url.absoluteString
        for _ in 0..<4 {
            guard let next = decoded.removingPercentEncoding else { return true }
            if next == decoded { break }
            decoded = next
        }
        guard decoded.removingPercentEncoding == decoded else { return true }
        let lower = decoded.lowercased()
        return [
            "login", "log-in", "signin", "sign-in", "sign_in", "password", "passkey", "auth",
            "checkout", "payment", "token=", "code=", "accounts.", "sso.",
        ].contains { lower.contains($0) }
    }

    func allowsDefaultSwitch() async -> Bool {
        guard let page, let edits, !provisional, !page.isLoading, downloadHandoff == nil,
            isolatedVisit == nil, case .web(let address, true) = status.location, page.url == address.url
        else { return false }
        let document = documentID
        return await edits.isClean(page) && page === self.page && document == documentID && !provisional
            && downloadHandoff == nil
    }

    func prepareForSleep(allowPicture: Bool) async -> PageRestoration? {
        guard isolatedVisit == nil, let page, status.exitWebsite == nil, !status.hasCall, !status.runningScripts,
            hasDisplayedPage,
            report != nil,
            !page.isLoading, !status.isLoading,
            !status.failed, let url = page.url
        else { return nil }
        let checkedDocument = documentID
        let location = status.location
        let address: WebAddress?
        switch location {
        case .empty: return nil
        case .web(let site, _):
            guard site.url == url else { return nil }
            address = site
        case .local:
            guard url.absoluteString == "about:blank" else { return nil }
            address = nil
        }
        if address != nil {
            guard #available(macOS 27, *), await canRuleOutEdits(page, forSleep: true) else { return nil }
        }
        guard !Task.isCancelled, page === self.page, page.url == url else { return nil }
        let point: CGPoint
        do {
            let coordinates = try await page.evaluateJavaScript(
                "[scrollX,scrollY]", in: nil, contentWorld: .defaultClient)
            guard let pair = coordinates as? [Double], pair.count == 2,
                pair.allSatisfy({ $0.isFinite && abs($0) <= 100_000_000 })
            else { return nil }
            point = CGPoint(x: pair[0], y: pair[1])
        } catch { return nil }
        guard !Task.isCancelled, page === self.page, page.url == url else { return nil }
        let bounds = page.bounds
        var picture: PlatformImage?
        if allowPicture, address != nil {
            // A sleeping picture also appears on cards. A refusal must not prevent sleep.
            picture = await cardPicture(maximumSide: 1024)
        } else if allowPicture, bounds.width > 0, bounds.height > 0 {
            // Plume's built-in article has no network origin or server trust.
            let configuration = WKSnapshotConfiguration()
            configuration.afterScreenUpdates = false
            let scale = min(1, 1024 / max(bounds.width, bounds.height))
            configuration.snapshotWidth = NSNumber(value: Double(bounds.width * scale))
            do {
                picture = try await page.takeSnapshot(configuration: configuration)
            } catch {
                return nil
            }
        }
        guard !Task.isCancelled, page === self.page, page.url == url else { return nil }
        let playback = await page.requestMediaPlaybackState()
        let activity = PageActivity(
            playing: playback != .none && playback != .paused,
            camera: page.cameraCaptureState != .none, microphone: page.microphoneCaptureState != .none)
        guard checkedDocument == documentID, !status.hasCall, !status.runningScripts, !Task.isCancelled,
            !activity.mustStayAwake,
            page === self.page,
            report != nil, page.url == url, status.location == location, !page.isLoading, !status.isLoading,
            !status.failed
        else { return nil }
        return PageRestoration(
            address: address, offset: point, interaction: status.scripts == nil ? page.interactionState : nil,
            picture: picture, engine: chosenEngine)
    }

    func close() {
        status.scripts?.webKitPages.remove(self)
        pendingAutoplay = nil
        pendingAutoplayPreferences = nil
        committedAutoplay = nil
        committedAutoplayPreferences = nil
        autoplayHistory = nil
        edits?.detach()
        edits = nil
        printButton?.detach()
        printButton = nil
        #if os(macOS)
            loginFields?.detach()
            loginFields = nil
            passkeyBridge?.detach()
            passkeyBridge = nil
        #endif
        place.end()
        locationBridge?.detach()
        locationBridge = nil
        unavailable = nil
        initialLoad?.cancel()
        initialLoad = nil
        installedRules = false
        resume?.cancel()
        resume = nil
        position = nil
        startFailure?.cancel()
        startFailure = nil
        appOffer?.cancel()
        appOffer = nil
        appHandoff = nil
        #if os(macOS)
            loopbackHandoff = nil
        #endif
        report = nil
        awaitingInitialRequest = false
        nativeNavigation = false
        if let pending = pendingGenerated {
            pendingGenerated = nil
            pendingGeneratedID = nil
            Task { _ = await pending.cancel() }
        }
        status.exitWebsite?()
        observations.removeAll()
        showExit(false, on: page)
        pendingAddress = nil
        failingURL = nil
        pendingProxyDecision = .direct
        proxyRevision = 0
        upgrade = nil
        secureAttempt = nil
        permittedRequest = nil
        permittedResponse = nil
        hasDisplayedPage = false
        active = nil
        pendingProtectionRevision = nil
        protectionHistory.removeAllObjects()
        protectionHistoryRevision = nil
        permitsLocalResponse = false
        clickedResource = nil
        generatedResource = nil
        clickedNavigation = nil
        downloadHandoff = nil
        provisional = false
        if let page { storage?.proxy?.detach(page) }
        #if os(macOS)
            if let page, status.extensionWindow != nil { storage?.extensions?.windows.closed(page) }
        #endif
        status.extensionFocus = nil
        status.reset()
        page?.stopLoading()
        page = nil
        #if os(iOS)
            isLost = false
            if let activation { NotificationCenter.default.removeObserver(activation) }
            activation = nil
        #endif
    }

    private var zoomSite: String? {
        guard case .web(let address, _) = status.location, address.url.scheme?.lowercased() == "https" else {
            return nil
        }
        return DeviceRequest.authority(address)
    }

    private func changeZoom(_ direction: Int) {
        guard let page, !provisional, status.failure == nil, page.url != nil,
            let index = SiteZoom.levels.firstIndex(of: status.zoom)
        else { return }
        let target = index + direction.signum()
        guard direction == 0 || SiteZoom.levels.indices.contains(target) else { return }
        status.zoom = direction == 0 ? 100 : SiteZoom.levels[target]
        #if !PLUME_STORE
            if assistant {
                // Magnify the existing document without a responsive layout change or a stored zoom rule.
                page.magnification = CGFloat(status.zoom) / 100
                return
            }
        #endif
        #if os(macOS)
            if direction == 0 { page.magnification = 1 }
        #else
            if direction == 0 { page.scrollView.zoomScale = page.scrollView.minimumZoomScale }
        #endif
        page.pageZoom = CGFloat(status.zoom) / 100
        if let site = zoomSite { storage?.zoom.set(status.zoom, for: site) }
    }

    func perform(_ command: PageCommand) {
        #if DEBUG
            if uploadExample != nil { return }
        #endif
        guard hasDisplayedPage, let page, report != nil else { return }
        status.externalCallback = nil
        status.invalidateExternalCallback()
        clickedResource = nil
        generatedResource = nil
        clickedNavigation = nil
        downloadHandoff = nil
        upgrade = nil
        secureAttempt = nil
        if let isolatedVisit {
            switch command {
            case .visit(let address):
                status.replacePage?(PageRestoration(address: address))
            case .reload:
                if isolatedVisit.containsRouterURL(page.url) {
                    page.reload()
                } else if let address = WebAddress.submitted(isolatedVisit.plain) {
                    status.replacePage?(PageRestoration(address: address))
                }
            case .stop: page.stopLoading()
            case .back, .forward: break
            }
            return
        }
        nativeNavigation = true
        let request: WKNavigation?
        switch command {
        case .visit(let address):
            guard NavigationPolicy.allows(address.url, mainFrame: true, allowsLocal: false) else {
                nativeNavigation = false
                status.failed = true
                return
            }
            #if DEBUG
                if offlineForm {
                    request = page.loadSimulatedRequest(
                        URLRequest(url: address.url), responseHTML: "<p>Next offline page</p>")
                    break
                }
                if let simulated {
                    request = page.loadSimulatedRequest(URLRequest(url: address.url), responseHTML: simulated)
                    break
                }
            #endif
            request = page.load(URLRequest(url: address.url))
            trackUpgrade(address, navigation: request)
        case .back:
            request = page.goBack()
        case .forward:
            request = page.goForward()
        case .reload:
            #if DEBUG
                if let simulated, let url = page.url {
                    request = page.loadSimulatedRequest(URLRequest(url: url), responseHTML: simulated)
                    break
                }
            #endif
            request = page.reload()
        case .stop:
            nativeNavigation = false
            page.stopLoading()
            status.progress = nil
            return
        }
        // A history move within one document can return a navigation without starting a load.
        // Only didStartProvisionalNavigation opens the progress and commit tracking interval.
        status.failed = request == nil
        if request == nil { nativeNavigation = false }
    }

    func webView(
        _ webView: WKWebView, shouldGoTo item: WKBackForwardListItem, willUseInstantBack: Bool
    ) async -> Bool {
        guard webView === page, report != nil,
            !assistant || WebAddress.assistantDestination(item.url) != nil,
            NavigationPolicy.allows(item.url, mainFrame: true, allowsLocal: true)
        else { return false }
        guard willUseInstantBack else { return true }
        status.cancelSelection()
        let sourceDocument = documentID
        await status.scripts?.flush()
        guard webView === page, report != nil, sourceDocument == documentID else { return false }
        if hasDisplayedPage, case .web(let current, _) = status.location {
            let document = documentID
            guard !provisional, await mayLeave(webView, address: current, document: document),
                webView === page, report != nil, !provisional, documentID == document
            else { return false }
        }
        if let proxy = storage?.proxy, proxy.revision != proxyRevision {
            status.failed = true
            return false
        }
        pendingProtectionRevision = nil
        if let target = WebAddress(item.url), let policy = storage?.protection {
            let observed = protectionHistory.contains(item) ? protectionHistoryRevision : nil
            guard policy.canResume(DeviceRequest.authority(target), observedRevision: observed) else {
                status.failed = true
                return false
            }
            pendingProtectionRevision = policy.revision
        }
        pendingProtection = protection(for: item.url)
        permitsLocalResponse = item.url.absoluteString == "about:blank"
        missingScriptRules = false
        guard let rules = status.scripts, let address = WebAddress(item.url) else {
            pendingScripts = assistantScripts(item.url)
            pendingAutoplay = nil
            pendingAutoplayPreferences = nil
            return true
        }
        // WebKit may resume a suspended page without consulting the action delegate.
        // A cached document can bring back live frames without another navigation callback.
        guard rules.canResume(DeviceRequest.authority(address)),
            firstFrameRevision == nil || firstFrameRevision == rules.frameRevision
        else {
            status.failed = true
            return false
        }
        pendingAutoplay = rules.autoplaySite(item.url)
        pendingAutoplayPreferences = pendingAutoplay == nil ? nil : autoplayHistory?.object(forKey: item)
        // An earlier granting history entry must still be revocable without reconstructing its security policies.
        guard pendingAutoplay == nil || pendingAutoplayPreferences != nil else {
            status.failed = true
            return false
        }
        pendingScripts = rules.allows(DeviceRequest.authority(address))
        return true
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences
    ) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        let decision = await self.webView(webView, decidePolicyFor: action)
        guard decision == .allow, let frame = action.targetFrame else { return (decision, preferences) }
        if !frame.isMainFrame {
            preferences.allowsContentJavaScript =
                !provisional && frame.webView === webView
                && ScriptPolicy.allowsFrame(
                    action.request.url, parent: status.location, running: status.runningScripts, using: status.scripts)
            if preferences.allowsContentJavaScript, firstFrameRevision == nil {
                firstFrameRevision = status.scripts?.frameRevision
            }
            return (decision, preferences)
        }
        let sourceDocument = documentID
        if action.request.url?.scheme?.lowercased() == "https" || permittedResponse?.isRouter == true {
            await status.scripts?.prepare()
        }
        guard webView === page, report != nil, documentID == sourceDocument else { return (.cancel, preferences) }
        if permittedResponse != nil, action.request.url?.scheme == "http" {
            preferences.preferredHTTPSNavigationPolicy = .keepAsRequested
        }
        missingScriptRules = status.scripts?.ready == false
        if let visit = isolatedVisit {
            guard permittedResponse == visit else { return (.cancel, preferences) }
            pendingScripts = routerScripts(visit, at: action.request.url)
        } else {
            pendingScripts =
                assistant
                ? assistantScripts(action.request.url) : ScriptPolicy.allows(action.request.url, using: status.scripts)
        }
        preferences.allowsContentJavaScript = pendingScripts
        pendingAutoplay = nil
        pendingAutoplayPreferences = nil
        status.autoplayUnavailable = false
        let exception =
            status.previewOnly || status.finishAuthentication != nil
            ? nil : status.scripts?.autoplaySite(action.request.url)
        switch PrivateWebKit.live.setAutoplay(exception != nil, on: preferences) {
        case .applied: pendingAutoplay = exception
        case .unavailable: status.autoplayUnavailable = exception != nil
        case .restorationFailed:
            status.failed = true
            return (.cancel, preferences)
        }
        #if !PLUME_STORE
            pageColors?.select(action.request.url.flatMap(WebAddress.init))
        #endif
        pendingProtection = protection(for: action.request.url)
        pendingProtectionRevision = nil
        switch pendingProtection.apply(to: preferences) {
        case .applied:
            pendingProtectionRevision = storage?.protection.revision
            status.fingerprintUnavailable = false
        case .unavailable:
            status.fingerprintUnavailable = true
        case .restorationFailed:
            status.fingerprintUnavailable = true
            status.failed = true
            return (.cancel, preferences)
        }
        if #available(macOS 26.4, *), pendingProtection.hardened, preferences.securityRestrictionMode == .none {
            status.failed = true
            return (.cancel, preferences)
        }
        if #available(macOS 27, *) {
            preferences.globalPrivacyControlEnabled = true
            if action.navigationType == .linkActivated, action.request.httpMethod == "GET",
                action.request.httpBody == nil, action.request.httpBodyStream == nil,
                status.finishAuthentication == nil, let site = source(webView, action.sourceFrame),
                storage?.links.cleans(site) != false, let url = action.request.url, let link = WebAddress(url)
            {
                let clean = LinkPrivacy.clean(link)
                if clean != link {
                    var request = action.request
                    request.url = clean.url
                    preferences.alternateRequest = request
                    pendingAddress = clean
                    if clickedResource == url { clickedResource = clean.url }
                    if generatedResource?.url == url, let generatedResource {
                        self.generatedResource = generatedResource.following(clean.url)
                    }
                }
            }
        }
        if pendingAutoplay != nil { pendingAutoplayPreferences = preferences }
        return (.allow, preferences)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard webView === page, report != nil else { return .cancel }
        if assistant {
            guard action.targetFrame?.isMainFrame == true, !action.shouldPerformDownload,
                action.navigationType != .formSubmitted, action.navigationType != .formResubmitted,
                action.request.httpMethod == "GET", let url = action.request.url,
                WebAddress.assistantDestination(url) != nil
            else { return .cancel }
        }
        if let visit = isolatedVisit, visit.isRouter,
            action.targetFrame == nil
                || (action.targetFrame?.isMainFrame == true && !visit.containsRouterURL(action.request.url))
        {
            await requestLocalService(webView, action: action, from: visit)
            return .cancel
        }
        #if os(macOS)
            let combination: NSEvent.ModifierFlags = [.shift, .command, .option, .control]
        #else
            let combination: UIKeyModifierFlags = [.shift, .command, .alternate, .control]
        #endif
        if action.navigationType == .linkActivated, action.modifierFlags.intersection(combination) == .command {
            await requestChild(webView, action: action, background: true)
            return .cancel
        }
        #if DEBUG
            // A file the page made itself never leaves it either. A tab that it opens shows an offline page too.
            let own =
                action.shouldPerformDownload && action.request.url?.scheme == "blob"
                || simulated != nil && action.targetFrame == nil
            if let uploadExample, !own, hasDisplayedPage || action.request.url != uploadExample.url {
                return .cancel
            }
        #endif
        let main = action.targetFrame?.isMainFrame
        #if os(iOS)
            if main == true, isRecovering {
                isRecovering = false
                if !PageStop.mayRepeat(action.request, type: action.navigationType) {
                    fail(webView, reason: .terminated)
                    return .cancel
                }
            }
        #endif
        if let visit = isolatedVisit {
            guard main == true, !action.shouldPerformDownload, !action.isContentRuleListRedirect,
                let target = action.request.url
            else { return .cancel }
            if let first = permittedRequest {
                guard first == visit, action.navigationType == .other, first.matches(action.request) else {
                    return .cancel
                }
                permittedRequest = nil
            } else {
                let form = action.navigationType == .formSubmitted && action.sourceFrame.isMainFrame
                guard action.navigationType != .formResubmitted,
                    visit.allowsRouterNavigation(action.request, form: form)
                else { return .cancel }
            }
            if let proxy = storage?.proxy {
                let result = await proxy.prepareNavigation(
                    to: target, store: webView.configuration.websiteDataStore, view: webView)
                guard webView === page, report != nil else { return .cancel }
                if case .block(let decision) = result {
                    status.proxyDecision = decision
                    fail(webView, reason: .proxyBlocked)
                    return .cancel
                }
            }
            permittedResponse = visit
            return .allow
        }
        #if os(macOS)
            if main == true, let url = action.request.url, !assistant, !status.previewOnly,
                speaksForPage(action.sourceFrame),
                // Without a displayed page there is nothing to continue from, so the result itself is shown.
                status.returnToLocalApp(
                    url, open: hasDisplayedPage ? { [weak self] in self?.perform(.visit($0)) } : nil)
            {
                // A server redirect arrives while its page still loads. Cancelling it is no failure of that page.
                if provisional { loopbackHandoff = active }
                return .cancel
            }
        #endif
        if main == true, let url = action.request.url, status.finishAuthentication != nil,
            speaksForPage(action.sourceFrame), status.finishAuthentication?(url) == true
        {
            return .cancel
        }
        #if os(macOS)
            if main == true, status.finishAuthentication == nil, let callback = status.externalCallback,
                let url = action.request.url, url.scheme == callback.endpoint.scheme
            {
                await returnToApp(webView, action: action, url: url, callback: callback)
                return .cancel
            }
        #endif
        let link = TransferPolicy.link(
            action.request, type: action.navigationType, main: action.sourceFrame.isMainFrame)
        if status.previewOnly, main != false {
            guard main == true, !action.shouldPerformDownload, action.request.httpMethod == "GET",
                action.request.httpBody == nil, action.request.httpBodyStream == nil
            else { return .cancel }
        }
        #if os(macOS)
            if action.navigationType == .linkActivated,
                action.modifierFlags.intersection([.shift, .command, .option, .control]) == .shift
            {
                guard main != false, let link, let address = WebAddress(link), !action.shouldPerformDownload,
                    action.request.httpBody == nil, action.request.httpBodyStream == nil,
                    status.finishAuthentication == nil, status.canPreview, status.canAnswerDevice, status.peek == nil,
                    let site = source(webView, action.sourceFrame), let window = NSApplication.shared.keyWindow,
                    webView.bounds.width > 0, webView.bounds.height > 0
                else { return .cancel }
                let point = webView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                guard webView.bounds.contains(point) else { return .cancel }
                let y = point.y / webView.bounds.height
                let anchor = CGPoint(x: point.x / webView.bounds.width, y: webView.isFlipped ? y : 1 - y)
                let target = storage?.links.cleans(site) == false ? address : LinkPrivacy.clean(address)
                status.peek = PreviewLink(address: target, point: anchor)
                return .cancel
            }
        #endif
        if action.shouldPerformDownload {
            guard main != false, !action.isContentRuleListRedirect, status.downloads != nil,
                action.navigationType == .linkActivated || action.navigationType == .other
                    || action.navigationType == .formSubmitted,
                let generated = generatedRequest(webView, action: action)
            else { return .cancel }
            let document = documentID
            if let proxy = storage?.proxy, simulated == nil, generated.url.scheme?.lowercased() == "https" {
                let result = await proxy.prepareNavigation(
                    to: generated.url, store: webView.configuration.websiteDataStore, view: webView)
                guard documentID == document, downloadSource(webView, action.sourceFrame) else { return .cancel }
                if case .block = result { return .cancel }
            }
            let navigation: WKNavigation?
            if #available(macOS 27, *) {
                navigation = action.mainFrameNavigation
            } else if provisional, main == true, let active, clickedNavigation === active,
                clickedResource == generated.url || generatedResource?.url == generated.url
                    || pendingAddress?.url == generated.url
            {
                // Older WebKit has no navigation identity on the action. Only the tracked
                // provisional click can associate an action download with a started load.
                navigation = active
            } else {
                navigation = nil
            }
            let ordinary = action.navigationType == .linkActivated && TransferPolicy.address(action.request) != nil
            downloadHandoff = (navigation, action, nil, generated.url, document, generated, ordinary)
            return .download
        }
        if main == true, action.navigationType == .linkActivated, action.request.httpMethod == "GET",
            action.request.httpBody == nil, action.request.httpBodyStream == nil, status.finishAuthentication == nil,
            let site = source(webView, action.sourceFrame), let url = action.request.url,
            url.scheme?.lowercased() == "http", !action.isContentRuleListRedirect, !provisional,
            let destination = WebAddress.submitted(url, clean: storage?.links.cleans(site) != false)
        {
            let identity = documentID
            guard await edits?.takeClick(webView, in: action.sourceFrame) == true, page === webView,
                documentID == identity, status.secureSite == site, status.canAnswer(), !provisional
            else { return .cancel }
            perform(.visit(destination))
            return .cancel
        }
        if main == nil {
            await requestChild(webView, action: action)
            return .cancel
        }
        if main == true, let appLink = AppLink(action.request.url) {
            offerApp(webView, action: action, link: appLink)
            return .cancel
        }
        let local =
            awaitingInitialRequest || action.navigationType == .backForward
            || (action.navigationType == .reload && status.location == .local)
        guard NavigationPolicy.allows(action.request.url, mainFrame: main, allowsLocal: local) else {
            if main == true { status.failed = true }
            return .cancel
        }
        if let proxy = storage?.proxy, simulated == nil, let url = action.request.url,
            let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http"
        {
            let sourceDocument = documentID
            let prep = await proxy.prepareNavigation(
                to: url, store: webView.configuration.websiteDataStore, view: webView)
            guard webView === page, report != nil, documentID == sourceDocument else { return .cancel }
            switch prep {
            case .block(let decision):
                if main == true {
                    status.proxyDecision = decision
                    let retry = TransferPolicy.address(action.request)
                    if !hasDisplayedPage {
                        pendingAddress = retry
                        fail(webView, reason: .proxyBlocked)
                    } else {
                        status.failed = true
                        status.failure = .proxyBlocked
                        status.retryAddress = retry
                    }
                    #if !PLUME_STORE
                        status.armProxyRecovery()
                    #endif
                }
                return .cancel
            case .allow(let decision):
                if main == true {
                    pendingProxyDecision = decision
                    failingURL = url
                    proxyRevision = proxy.revision
                }
            }
        }
        if main == true {
            if !installedRules, action.request.url?.scheme?.lowercased() == "https" {
                guard let rules = await starter.rules(), webView === page,
                    !Task.isCancelled, report != nil
                else {
                    if webView === page { status.failed = true }
                    return .cancel
                }
                install(rules, in: webView)
            }
            status.exitWebsite?()
            status.cancelSelection()
            if hasDisplayedPage, !provisional, case .web(let current, _) = status.location,
                action.navigationType != .formSubmitted, action.navigationType != .formResubmitted
            {
                let document = documentID
                let advancing =
                    action.navigationType == .other && action.sourceFrame.isMainFrame
                    && action.sourceFrame.webView === webView && status.secureSite != nil
                    && status.canAnswer() && !status.passive && !status.previewOnly
                    && action.request.url?.scheme == "https" && webView.url == current.url
                guard await mayLeave(webView, address: current, document: document, advancing: advancing),
                    webView === page, report != nil,
                    !provisional, documentID == document
                else { return .cancel }
            }
            pendingAddress = TransferPolicy.address(action.request)
            issuer = action.request.url.flatMap { $0.scheme?.lowercased() == "https" ? WebAddress($0) : nil }
            downloadHandoff = nil
            if continuesClickedNavigation(action) {
                generatedResource = generatedResource?.following(action.request.url)
            } else {
                clickedResource = action.isContentRuleListRedirect ? nil : link
                generatedResource =
                    !nativeNavigation && !action.isContentRuleListRedirect
                        && (action.navigationType == .linkActivated || action.navigationType == .other
                            || action.navigationType == .formSubmitted)
                    ? generatedRequest(webView, action: action) : nil
                clickedNavigation = nil
            }
            nativeNavigation = false
            awaitingInitialRequest = false
            permitsLocalResponse = local && action.request.url?.absoluteString == "about:blank"
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async
        -> WKNavigationResponsePolicy
    {
        let sourceDocument = documentID
        if response.isForMainFrame, webView === page, report != nil, let url = response.response.url,
            status.finishAuthentication?(url) == true
        {
            return .cancel
        }
        if response.isForMainFrame { await status.scripts?.flush() }
        guard webView === page, report != nil, documentID == sourceDocument else { return .cancel }
        let policy = responsePolicy(
            response.response, main: response.isForMainFrame, displayable: response.canShowMIMEType)
        if policy == .download {
            if #available(macOS 27, *), let navigation = response.mainFrameNavigation, navigation !== active {
                downloadHandoff = nil
                return .cancel
            }
            downloadHandoff?.response = response
        }
        return policy
    }

    /// Whether a redirect to another app follows from a link or form the person used in this page.
    ///
    /// The target is no HTTPS address, so the check for downloads can’t apply to it. macOS 26 can’t tell a server’s
    /// redirect from a script of the page being left, and the question would name the wrong site, so it refuses.
    ///
    /// - Parameter action: The request for the custom link.
    /// - Returns: True only when WebKit ties the request to the clicked load that is still in progress.
    private func returnsToApp(_ action: WKNavigationAction) -> Bool {
        guard provisional, let navigation = clickedNavigation, navigation === active,
            action.targetFrame?.isMainFrame == true, !action.isContentRuleListRedirect
        else { return false }
        if #available(macOS 27, *) { return action.mainFrameNavigation === navigation }
        return false
    }

    private func continuesClickedNavigation(_ action: WKNavigationAction) -> Bool {
        guard provisional, let navigation = clickedNavigation, navigation === active,
            action.navigationType == .other || action.navigationType == .linkActivated,
            !action.isContentRuleListRedirect, let address = TransferPolicy.address(action.request)
        else { return false }
        if let request = generatedResource, request.method == "POST",
            DeviceRequest.authority(address) != DeviceRequest.authority(request.source)
        {
            return false
        }
        if #available(macOS 27, *), let redirectNavigation = action.mainFrameNavigation {
            return redirectNavigation === navigation
        }
        // On macOS 26 the next provisional start invalidates this click, even for the same URL.
        return action.navigationType == .other
    }

    #if os(macOS)
        private func returnToApp(
            _ view: WKWebView, action: WKNavigationAction, url: URL, callback: ExternalAppCallback
        ) async {
            // A server redirect received during a provisional load cannot attest to its
            // own HTTPS issuer through sourceFrame. Keep the committed-source check.
            guard !provisional, !action.shouldPerformDownload, !action.isContentRuleListRedirect,
                action.request.httpMethod == "GET", action.request.httpBody == nil,
                action.request.httpBodyStream == nil,
                status.canAnswerDevice, status.extensionWindow != nil, let site = source(view, action.sourceFrame),
                callback.matches(url, source: site)
            else { return }
            // The transaction is consumed even if the handler is missing, the offer is cancelled,
            // or the selected document changes while waiting for the user.
            status.externalCallback = nil
            let document = documentID
            let revision = status.externalCallbackRevision
            guard let (application, identity) = await ExternalAppHandler.identify(callback.endpoint),
                !Task.isCancelled, documentID == document, status.externalCallbackRevision == revision,
                status.canAnswerDevice,
                source(view, action.sourceFrame) == site, callback.matches(url, source: site)
            else { return }
            let answer: String? = await withCheckedContinuation { continuation in
                status.panels.ask(site: site, kind: .externalApp, message: "\(identity.name) (\(identity.identifier))")
                {
                    value in
                    continuation.resume(returning: value)
                }
            }
            guard answer != nil, !Task.isCancelled, documentID == document, status.externalCallbackRevision == revision,
                status.canAnswerDevice,
                source(view, action.sourceFrame) == site, callback.matches(url, source: site),
                let (current, verified) = await ExternalAppHandler.identify(callback.endpoint),
                current == application, verified == identity, !Task.isCancelled, documentID == document,
                status.externalCallbackRevision == revision, status.canAnswerDevice,
                source(view, action.sourceFrame) == site,
                callback.matches(url, source: site)
            else { return }
            await ExternalAppHandler.open(url, application: application)
        }
    #endif

    /// Asks before a verified page opens another app through a custom URL scheme.
    ///
    /// A committed main-frame document is identified by its verified site. A server redirect during
    /// a clicked navigation, such as an Authorize button, is attributed to the HTTPS server that
    /// issued it. The navigation is cancelled immediately, so the current page stays visible.
    private func offerApp(_ view: WKWebView, action: WKNavigationAction, link: AppLink) {
        guard !assistant, !status.previewOnly, !status.passive, status.finishAuthentication == nil,
            !action.shouldPerformDownload, !action.isContentRuleListRedirect,
            action.request.httpMethod == nil || action.request.httpMethod == "GET",
            action.request.httpBody == nil, action.request.httpBodyStream == nil,
            // A redirect arrives while the next page loads. The current one can answer again once that stops.
            provisional ? status.undisturbed && asks(in: view) : status.canAnswerDevice
        else { return }
        let site: String
        var clicked = false
        if provisional {
            guard returnsToApp(action), let issuer, let host = issuer.url.host(percentEncoded: true)?.lowercased()
            else { return }
            let port = issuer.url.port.map { $0 == 443 ? "" : ":\($0)" } ?? ""
            site = host + port
            appHandoff = active
            clicked = true
        } else {
            guard let verified = source(view, action.sourceFrame) else { return }
            site = verified
        }
        let document = documentID
        let frame = action.sourceFrame
        appOffer?.cancel()
        appOffer = Task { [weak self] in
            // A link or script counts as the person's click only with a fresh, single-use click in its
            // frame. A script can also activate a link, so the navigation type alone is not enough.
            var fromClick = clicked
            if !fromClick, let edits = self?.edits { fromClick = await edits.takeClick(view, in: frame) }
            for _ in 0..<100 where clicked && self?.provisional == true {
                do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
            }
            await self?.askToOpen(view, link: link, site: site, document: document, clicked: fromClick)
        }
    }

    private func askToOpen(_ view: WKWebView, link: AppLink, site: String, document: UUID, clicked: Bool) async {
        guard let handler = await AppHandler.find(for: link), !Task.isCancelled, page === view,
            documentID == document, status.canAnswerDevice
        else { return }
        if !clicked, status.panels.pausing {
            // Don't drop the request silently or interrupt again right away. Show a quiet notice instead.
            status.panels.hold(site: site, app: handler.name) { [weak self] in
                self?.appOffer?.cancel()
                self?.appOffer = Task { [weak self] in
                    await self?.askToOpen(view, link: link, site: site, document: document, clicked: true)
                }
            }
            return
        }
        let answer: String? = await withCheckedContinuation { continuation in
            status.panels.ask(
                site: site, kind: .appLink(handler.name), message: handler.summary, clicked: clicked
            ) { value in
                continuation.resume(returning: value)
            }
        }
        // Recheck the document and the handler after consent: the app could have been replaced meanwhile.
        guard answer != nil, !Task.isCancelled, page === view, documentID == document, status.canAnswer(),
            let current = await AppHandler.find(for: link), current == handler,
            !Task.isCancelled, page === view, documentID == document, !provisional, status.canAnswer()
        else { return }
        await AppHandler.open(link, with: handler)
    }

    private func protection(for url: URL?) -> DocumentProtection {
        guard let url, let address = WebAddress(url), let store = storage else { return DocumentProtection() }
        let protected = status.previewOnly || status.finishAuthentication != nil || status.externalCallback != nil
        return store.protection.document(address, isolated: protected)
    }

    /// Whether a frame may end a sign-in for the page around it.
    ///
    /// An advertisement or widget from someone else must not hand the waiting app an answer of its own.
    private func speaksForPage(_ frame: WKFrameInfo) -> Bool {
        if frame.isMainFrame { return true }
        guard frame.securityOrigin.`protocol` == "https", case .web(let address, _) = status.location,
            let host = address.url.host()?.lowercased()
        else { return false }
        return DomainOwner.sameOwner(frame.securityOrigin.host.lowercased(), host)
    }

    private func routerScripts(_ visit: HTTPDestination, at url: URL?) -> Bool {
        guard !assistant, !status.previewOnly, status.finishAuthentication == nil, status.externalCallback == nil,
            visit.containsRouterURL(url), let rules = status.scripts, !rules.saving
        else { return false }
        return ScriptPolicy.allows(visit.secure, using: rules)
    }

    /// Checks the final address against the policy sent to WebKit for this load.
    ///
    /// - Parameters:
    ///   - response: The final response after any redirects.
    ///   - main: Whether the response replaces the main document.
    ///   - displayable: Whether WebKit can display this content.
    /// - Returns: The action WebKit should take before committing the response.
    func responsePolicy(_ response: URLResponse, main: Bool, displayable: Bool) -> WKNavigationResponsePolicy {
        if assistant {
            guard main, displayable, let url = response.url, assistantScripts(url) == pendingScripts,
                WebAddress.assistantDestination(url) != nil
            else { return .cancel }
        }
        if let visit = isolatedVisit {
            guard main, permittedResponse == visit, let url = response.url, displayable else { return .cancel }
            permittedResponse = nil
            if visit.isRouter {
                guard visit.containsRouterURL(url), pendingScripts == routerScripts(visit, at: url) else {
                    return .cancel
                }
            } else {
                guard HTTPDestination.same(url, visit.plain), !pendingScripts else { return .cancel }
            }
            return .allow
        }
        guard NavigationPolicy.allows(response.url, mainFrame: main, allowsLocal: permitsLocalResponse)
        else { return .cancel }
        // A redirect can replace a permitted frame with a blocked site. WebKit cannot change
        // script preferences at response time, so refuse an uncertain frame without failing its parent.
        if !main, response.url?.scheme?.lowercased() == "https", status.runningScripts,
            provisional
                || !ScriptPolicy.allowsFrame(
                    response.url, parent: status.location, running: status.runningScripts, using: status.scripts)
        {
            return .cancel
        }
        let tracked = status.downloads != nil && active != nil && clickedNavigation === active
        let click = tracked ? clickedResource : nil
        let generated = tracked ? generatedResource?.following(response.url) : nil
        let policy = TransferPolicy.route(response, main: main, displayable: displayable, click: click)
        if policy == .download, let click {
            // Keep ordinary user-initiated GETs and require a native confirmation for
            // a generated fallback without a verified click.
            downloadHandoff = (active, nil, nil, click, documentID, generated, true)
            return policy
        }
        if main, let generated, TransferPolicy.generatedAttachment(response, displayable: displayable),
            generated.method != "POST"
                || response.url.flatMap(WebAddress.init).map(DeviceRequest.authority)
                    == DeviceRequest.authority(generated.source)
        {
            downloadHandoff = (active, nil, nil, generated.url, documentID, generated, false)
            return .download
        }
        if main,
            !pendingProtection.meets(protection(for: response.url))
                || (pendingAutoplay != nil && pendingAutoplay != status.scripts?.autoplaySite(response.url))
                || (!assistant && !ScriptPolicy.accepts(response.url, using: status.scripts, enabled: pendingScripts))
        {
            // Response policy cannot replace preferences. Never replay a redirect as a new request.
            status.failed = true
            return .cancel
        }
        if main, policy == .allow, !assistant, !status.previewOnly, status.finishAuthentication == nil,
            status.externalCallback == nil, let active, let site = PageFailure.missingSite(response)
        {
            // Without content there is nothing to commit. The page before it stays and Plume explains.
            missing = (active, site)
            return .cancel
        }
        return policy
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        guard webView === page, let handoff = downloadHandoff, handoff.document == documentID,
            let action = handoff.action, let site = status.secureSite,
            navigationAction.shouldPerformDownload, navigationAction.sourceFrame.isMainFrame,
            navigationAction.sourceFrame.webView === webView,
            Self.authority(action.sourceFrame.securityOrigin) == site,
            Self.authority(navigationAction.sourceFrame.securityOrigin) == site,
            matchesDownloadAction(action, navigation: handoff.navigation, callback: navigationAction),
            handoff.generated?.matches(navigationAction.request) == true
                || (handoff.ordinary && TransferPolicy.matches(navigationAction.request, click: handoff.source)),
            handoff.generated?.matches(download.originalRequest) == true
                || (handoff.ordinary && TransferPolicy.matches(download.originalRequest, click: handoff.source))
        else {
            download.cancel(nil)
            return
        }
        downloadHandoff = nil
        if let navigation = handoff.navigation, navigation === active, provisional {
            finishDownloadNavigation(webView)
        }
        clickedResource = nil
        generatedResource = nil
        clickedNavigation = nil
        accept(download, in: webView, generated: handoff.generated, ordinary: handoff.ordinary)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        guard webView === page, let handoff = downloadHandoff, handoff.document == documentID,
            let response = handoff.response, let site = status.secureSite,
            response === navigationResponse
                || matchesDownloadNavigation(handoff.navigation, response: navigationResponse),
            navigationResponse.isForMainFrame, response.response.url == navigationResponse.response.url,
            Self.authority(download.originatingFrame.securityOrigin) == site,
            handoff.generated?.matches(download.originalRequest) == true
                || (handoff.ordinary && TransferPolicy.matches(download.originalRequest, click: handoff.source))
        else {
            download.cancel(nil)
            return
        }
        downloadHandoff = nil
        clickedResource = nil
        generatedResource = nil
        clickedNavigation = nil
        if handoff.navigation === active, provisional { finishDownloadNavigation(webView) }
        accept(download, in: webView, generated: handoff.generated, ordinary: handoff.ordinary)
    }

    private func matchesDownloadAction(
        _ action: WKNavigationAction, navigation: WKNavigation?, callback: WKNavigationAction
    ) -> Bool {
        if action === callback { return true }
        if #available(macOS 27, *), let navigation {
            return callback.mainFrameNavigation === navigation
        }
        // Older WebKit and new-window downloads lack an action navigation identity.
        // The caller checks the document generation, source authority and original request.
        return (active == nil || active === navigation)
            && callback.targetFrame?.isMainFrame == action.targetFrame?.isMainFrame
            && callback.navigationType == action.navigationType
    }

    private func matchesDownloadNavigation(_ navigation: WKNavigation?, response: WKNavigationResponse) -> Bool {
        guard #available(macOS 27, *), let navigation else { return false }
        return response.mainFrameNavigation === navigation
    }

    private func finishDownloadNavigation(_ view: WKWebView, failing: Bool = true) {
        active = nil
        provisional = false
        // A transfer keeps the original document, including any site rule changed during navigation.
        pendingAutoplay = nil
        pendingAutoplayPreferences = nil
        if let rules = status.scripts { revokeAutoplay(using: rules) }
        upgrade = nil
        secureAttempt = nil
        pendingAddress = nil
        pendingProtectionRevision = nil
        failingURL = nil
        status.progress = nil
        #if !PLUME_STORE
            if case .web(let old, _) = status.location { pageColors?.select(old) }
        #endif
        if failing, !hasDisplayedPage { fail(view) }
    }

    /// Resolves a fresh download only for the original live view in this page’s space.
    ///
    /// - Parameter view: The web view that accepted the original transfer.
    /// - Returns: The current download list, or nil after closure, replacement or loss of access.
    func downloadOwner(for view: WKWebView) -> (any TransferReceiver)? {
        guard storage?.proxy?.allowsDownloads != false, view === page, report != nil, !status.passive,
            !status.previewOnly,
            status.finishAuthentication == nil, !status.proxyDecision.isFailClosed
        else { return nil }
        return status.downloads
    }

    /// Whether this page may hold a connection that new rules would end.
    var live: Bool { page != nil && report != nil }

    /// Ends the document, because its open connections keep the route that they started with.
    ///
    /// Stopping the load or changing the store’s settings leaves a WebSocket connected. Only a new document closes it.
    func proxyRulesChanged() {
        guard let page, report != nil, let controller = storage?.proxy?.controller else { return }
        var address = pendingAddress
        if case .web(let committed, _) = status.location { address = committed }
        if controller.closed || isolatedVisit != nil || assistant
            || status.reopen?(PageRestoration(address: address, engine: chosenEngine)) != true
        {
            pendingAddress = address
            #if PLUME_STORE
                status.proxyDecision = .blocked(.savedRules)
            #else
                status.proxyDecision = .blocked(
                    !controller.closed
                        ? .routeChanged : controller.engine.lockedOut ? .storageUnavailable : .manualKillSwitch)
            #endif
            fail(page, reason: .proxyBlocked)
        }
        page.navigationDelegate = nil
        page.uiDelegate = nil
        page.stopLoading()
        page.loadHTMLString("", baseURL: nil)
    }

    /// Releases active call permissions when a new routing policy cannot carry them.
    func stopProtectedCall() { status.endCall() }

    /// Revalidates the exact URL before starting or redirecting a transfer.
    ///
    /// - Parameter url: A validated download URL.
    /// - Returns: Whether the current proxy policy can carry this request.
    func allowsDownload(_ url: URL) -> Bool { storage?.proxy?.allowsDownload(url) ?? true }

    private func accept(
        _ download: WKDownload, in webView: WKWebView, generated: TransferPolicy.GeneratedRequest?, ordinary: Bool
    ) {
        guard let receiver = downloadOwner(for: webView) else {
            download.cancel(nil)
            return
        }
        if ordinary, let transfer = WebTransfer(download, in: webView), allowsDownload(transfer.source.url) {
            receiver.receive(transfer)
            return
        }
        guard pendingGenerated == nil, let generated, download.originatingFrame.isMainFrame,
            download.originatingFrame.webView === webView,
            Self.authority(download.originatingFrame.securityOrigin) == DeviceRequest.authority(generated.source)
        else {
            download.cancel(nil)
            return
        }
        let document = documentID
        let verified = download.isUserInitiated
        let admissionID = UUID()
        pendingGeneratedID = admissionID
        pendingGenerated = WebTransfer(
            download, request: generated, in: webView,
            admission: { [weak self, weak webView] transfer, name, mime in
                guard let self, let webView,
                    generatedDownloadSource(webView, source: generated.source, document: document)
                else { return false }
                if !verified {
                    guard await status.confirmGeneratedDownload(name: name, mime: mime) else { return false }
                }
                guard generatedDownloadSource(webView, source: generated.source, document: document),
                    downloadOwner(for: webView) === receiver, pendingGenerated === transfer
                else { return false }
                receiver.receive(transfer)
                return transfer.observer != nil
            },
            release: { [weak self] in
                guard let self, pendingGeneratedID == admissionID else { return }
                pendingGenerated = nil
                pendingGeneratedID = nil
            })
        if pendingGenerated == nil {
            pendingGeneratedID = nil
            download.cancel(nil)
        }
    }

    private func generatedDownloadSource(_ view: WKWebView, source: WebAddress, document: UUID) -> Bool {
        guard view === page, report != nil, documentID == document, !provisional,
            case .web(let address, true) = status.location, address == source,
            status.canAnswerDevice, downloadOwner(for: view) != nil
        else { return false }
        return true
    }

    private func generatedRequest(_ view: WKWebView, action: WKNavigationAction) -> TransferPolicy.GeneratedRequest? {
        guard !nativeNavigation, hasDisplayedPage, action.sourceFrame.isMainFrame,
            downloadSource(view, action.sourceFrame), case .web(let source, true) = status.location
        else { return nil }
        return TransferPolicy.generated(action.request, from: source)
    }

    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?)
    {
        guard webView === page, isolatedVisit == nil else { return (.cancelAuthenticationChallenge, nil) }
        // A challenge ends ordinary upgrade eligibility. Server trust still uses WebKit validation.
        // Only an independent, manually confirmed private visit can survive a server trust failure.
        upgrade = nil
        if challenge.protectionSpace.authenticationMethod != NSURLAuthenticationMethodServerTrust {
            secureAttempt = nil
        }
        if let credential = await signIn(webView, challenge) { return (.useCredential, credential) }
        let space = challenge.protectionSpace
        switch space.authenticationMethod {
        #if os(macOS)
            case NSURLAuthenticationMethodClientCertificate:
                // Without a credential the connection continues, and the server learns nothing.
                return (.useCredential, await certificate(webView, space))
            case NSURLAuthenticationMethodNegotiate, NSURLAuthenticationMethodNTLM:
                guard !space.isProxy() else { return (.performDefaultHandling, nil) }
                // Windows sign-in needs a saved name and password. Without them there is nothing to ask about.
                guard challenge.previousFailureCount == 0,
                    space.authenticationMethod == NSURLAuthenticationMethodNegotiate
                        || challenge.proposedCredential != nil,
                    await agreed(webView, space, offers: [.account]) != nil
                else { return (.rejectProtectionSpace, nil) }
                return (.performDefaultHandling, nil)
        #endif
        default: return (.performDefaultHandling, nil)
        }
    }

    #if os(macOS)
        private func certificate(_ view: WKWebView, _ space: URLProtectionSpace) async -> URLCredential? {
            guard !space.isProxy(), opening(view, space) != nil || storage?.work?.choices.isEmpty == false else {
                return nil
            }
            let found = await WorkCertificate.matching(space.distinguishedNames ?? [])
            guard let proof = await agreed(view, space, offers: found.map(\.proof)) else { return nil }
            return found.first { $0.proof.same(proof) }?.credential
        }

        /// Finds the answer about something this Mac could show a server, asking the first time.
        ///
        /// Only the server being opened can cause a question. A picture or frame uses a saved choice, and only inside a
        /// page the person also marked as safe, so another website can't make the Mac sign in somewhere.
        private func agreed(_ view: WKWebView, _ space: URLProtectionSpace, offers: [WorkProof]) async -> WorkProof? {
            guard !offers.isEmpty, view === page, space.protocol == NSURLProtectionSpaceHTTPS, !assistant,
                !status.previewOnly, !status.passive
            else { return nil }
            let main = opening(view, space)
            let server = space.host.lowercased() + (space.port == 443 ? "" : ":\(space.port)")
            let saved = storage?.work
            if main != nil || status.secureSite.map({ saved?.knows($0) == true }) == true,
                let known = offers.first(where: { saved?.trusts($0, on: server) == true })
            {
                return known
            }
            if let last = workAnswer, last.server == server {
                // Several connections can open at once. They share one question.
                let answer = await last.answer.value
                if let answer { return offers.first { $0.same(answer) } }
                if last.visit === active { return nil }
            }
            guard let main, asks(in: view), view === page, provisional, let visit = active else { return nil }
            let document = documentID
            let answer = Task { [weak self] () -> WorkProof? in
                guard let self else { return nil }
                let names = offers.compactMap(\.name)
                let reply: String? = await withCheckedContinuation { continuation in
                    self.status.panels.ask(
                        site: DeviceRequest.authority(main),
                        kind: .work(WorkRequest(certificates: names, remembers: saved != nil)), message: ""
                    ) { continuation.resume(returning: $0) }
                }
                guard provisional, active === visit, documentID == document,
                    let choice = PageQuestion.work(reply, of: names.count)
                else { return nil }
                if choice.always { saved?.allow(offers[choice.index], on: server) }
                return offers[choice.index]
            }
            workAnswer = (server, visit, answer)
            return await answer.value
        }
    #endif

    /// Whether the person can see a question about this page now.
    private func asks(in view: WKWebView) -> Bool {
        FrontWindow.holds(view)
    }

    /// The address being opened, when it belongs to the server that asks.
    private func opening(_ view: WKWebView, _ space: URLProtectionSpace) -> WebAddress? {
        guard provisional, active != nil, status.finishAuthentication == nil, !assistant, !status.previewOnly,
            !status.passive, let url = view.url, url.scheme?.lowercased() == "https",
            url.host()?.lowercased() == space.host.lowercased(), (url.port ?? 443) == space.port,
            let address = WebAddress(url)
        else { return nil }
        return address
    }

    /// Asks for the name and password of the exact HTTPS server being opened.
    ///
    /// Pictures, frames and other servers never reach this question. WebKit keeps the answer in memory
    /// with this space's website data until Plume quits. Plume itself doesn't keep it.
    private func signIn(_ view: WKWebView, _ challenge: URLAuthenticationChallenge) async -> URLCredential? {
        let space = challenge.protectionSpace
        let failures = challenge.previousFailureCount
        let methods = [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest]
        guard methods.contains(space.authenticationMethod), !space.isProxy(),
            space.protocol == NSURLProtectionSpaceHTTPS,
            failures > 0 || challenge.proposedCredential?.hasPassword != true, failures < 5,
            let navigation = active, let address = opening(view, space), asks(in: view)
        else { return nil }
        let document = documentID
        let answer: String? = await withCheckedContinuation { continuation in
            status.panels.ask(
                site: DeviceRequest.authority(address), kind: .signIn(retry: failures > 0), message: "",
                clicked: failures > 0
            ) { continuation.resume(returning: $0) }
        }
        guard view === page, provisional, active === navigation, documentID == document,
            let login = PageQuestion.login(answer)
        else { return nil }
        return URLCredential(user: login.user, password: login.password, persistence: .forSession)
    }

    private func trackUpgrade(_ address: WebAddress, navigation: WKNavigation?) {
        guard status.finishAuthentication == nil, status.externalCallback == nil, !status.previewOnly,
            address.upgrade != nil || address.canReviewRouter || address.askedForHTTP, let navigation
        else { return }
        upgrade = address.upgrade
        routerReview = address.routerReview
        plainRequest = address.askedForHTTP ? address : nil
        secureAttempt = navigation
    }

    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        guard webView === page, navigation === active else { return }
        upgrade = nil
        secureAttempt = nil
        if let visit = isolatedVisit {
            // The resource filter and final response gate also check the redirected origin.
            if permittedResponse == visit, visit.containsRouterURL(webView.url) { return }
            permittedResponse = nil
            webView.stopLoading()
            fail(webView)
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard webView === page, report != nil else { return }
        startFailure?.cancel()
        startFailure = nil
        nativeNavigation = false
        status.httpOffer = nil
        // A new provisional load cannot inherit an action with no navigation identity.
        let sameDownload =
            downloadHandoff?.action != nil && navigation != nil
            && downloadHandoff?.navigation === navigation
            && downloadHandoff?.document == documentID
        if !sameDownload { downloadHandoff = nil }
        if clickedResource != nil || generatedResource != nil {
            if clickedNavigation == nil {
                clickedNavigation = navigation
            } else if clickedNavigation !== navigation {
                clickedResource = nil
                generatedResource = nil
                clickedNavigation = nil
            }
        }
        if navigation !== secureAttempt { upgrade = nil; secureAttempt = nil }
        status.endAlerts()
        status.showingAlerts = false
        status.video.end()
        documentID = UUID()
        if sameDownload { downloadHandoff?.document = documentID }
        status.dismissPanels()
        status.devices?.cancel(status)
        status.revoke()
        active = navigation
        provisional = true
        place.leave()
        status.failed = false
        status.failure = nil
        status.retryAddress = nil
        status.connectionFailure = nil
        status.showingScripts = false
        status.progress = webView.estimatedProgress
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard webView === page, navigation === active, report != nil else { return }
        if let revision = pendingProtectionRevision, let policy = storage?.protection, revision != policy.revision {
            webView.stopLoading()
            fail(webView)
            return
        }
        upgrade = nil
        secureAttempt = nil
        #if os(macOS)
            if let server = workAnswer?.server,
                webView.url.flatMap(WebAddress.init).map(DeviceRequest.authority) != server
            {
                workAnswer = nil
            }
        #endif
        edits?.committed()
        printButton?.committed()
        status.decoration.clear()
        status.replacedDocument()
        place.replaced()
        provisional = false
        clickedResource = nil
        generatedResource = nil
        clickedNavigation = nil
        downloadHandoff = nil
        status.activeProtection = pendingProtection
        status.runningScripts = pendingScripts
        committedAutoplay = pendingAutoplay
        committedAutoplayPreferences = pendingAutoplayPreferences
        status.runningAutoplay = committedAutoplay != nil
        status.showingScripts = false
        #if DEBUG
            status.simulatedScripts = simulated != nil && CommandLine.arguments.contains("-uitest-scripts")
        #endif
        status.location = .committed(webView.url, trusted: false, encrypted: false)
        if let proxy = storage?.proxy, let url = webView.url,
            let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http"
        {
            status.proxyDecision = proxy.controller.decision(for: url, spaceID: proxy.spaceID)
        } else {
            status.proxyDecision = pendingProxyDecision
        }
        failingURL = nil
        #if !PLUME_STORE
            pageColors?.select(webView.url.flatMap(WebAddress.init))
        #endif
        #if !PLUME_STORE
            if assistant { webView.magnification = 1 }
        #endif
        status.zoom = storage?.zoom.percent(for: zoomSite) ?? 100
        let scale = CGFloat(status.zoom) / 100
        if webView.pageZoom != scale { webView.pageZoom = scale }
        if case .web(let address, _) = status.location, let rules = status.scripts {
            let site = DeviceRequest.authority(address)
            status.showingScripts = rules.unsavedBlocks.contains(site) || rules.failedSite == site
        }
        if missingScriptRules, case .web(let address, _) = status.location {
            status.scripts?.recordUnavailable(DeviceRequest.authority(address))
        }
        guard status.location != .empty, status.location != .local || permitsLocalResponse else {
            fail(webView)
            return
        }
        if let rules = status.scripts { revokeAutoplay(using: rules) }
        recordProtectionRevision(webView)
        refresh(webView)
    }

    /// Revokes a granted live document when its owning site's policy no longer allows autoplay.
    ///
    /// The native update leaves input, scripts and intentionally started media in the existing document.
    func revokeAutoplay(using rules: ScriptPolicy) {
        guard rules === status.scripts, let view = page, report != nil, !provisional,
            let site = committedAutoplay, !rules.allowsAutoplay(site),
            let preferences = committedAutoplayPreferences,
            case .web(let address, _) = status.location, address.url.scheme == "https",
            DeviceRequest.authority(address) == site,
            let url = view.url, url.scheme == "https", let current = WebAddress(url),
            DeviceRequest.authority(current) == site
        else { return }
        guard PrivateWebKit.live.revokeAutoplay(in: view, preferences: preferences).isApplied else { return }
        committedAutoplay = nil
        committedAutoplayPreferences = nil
        status.runningAutoplay = false
    }

    private func recordAutoplayPreferences(_ view: WKWebView) {
        guard committedAutoplay != nil, let preferences = committedAutoplayPreferences,
            let item = view.backForwardList.currentItem, item.url == view.url
        else { return }
        let history =
            autoplayHistory
            ?? NSMapTable<WKBackForwardListItem, WKWebpagePreferences>(
                keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)
        guard history.object(forKey: item) !== preferences else { return }
        history.setObject(preferences, forKey: item)
        autoplayHistory = history
    }

    private func recordProtectionRevision(_ view: WKWebView) {
        guard let policy = storage?.protection, policy.requiresHistoryRevision,
            let revision = pendingProtectionRevision, revision == policy.revision
        else {
            pendingProtectionRevision = nil
            return
        }
        // Some history changes are reflected in the list only after commit.
        guard let item = view.backForwardList.currentItem, item.url == view.url else { return }
        pendingProtectionRevision = nil
        // Forget old generations and bound the bookkeeping even for very long sessions.
        // An evicted item must go through a fresh navigation instead of Instant Back.
        if protectionHistoryRevision != revision || protectionHistory.count >= 64 {
            protectionHistory.removeAllObjects()
            protectionHistoryRevision = revision
        }
        protectionHistory.add(item)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === page, navigation === active, report != nil else { return }
        if let (url, point) = position, url == webView.url, point != .zero {
            position = nil
            resume = Task { [weak self, weak webView] in
                guard let webView, webView.url == url, self?.active === navigation else { return }
                _ = try? await webView.callAsyncJavaScript(
                    "window.scrollTo({left:x,top:y,behavior:'instant'})",
                    arguments: ["x": point.x, "y": point.y], contentWorld: .defaultClient)
                guard !Task.isCancelled, let self, self.active === navigation, self.page === webView else { return }
                self.finish(webView)
            }
        } else {
            finish(webView)
        }
    }

    #if DEBUG
        /// Loads an offline form after the article for the keyboard test.
        var showFormExample = false
        private var offlineForm = false
        /// Identifies the fixed, nonnavigable upload fixture in a memory-only view.
        var uploadExample: WebAddress?
    #endif

    private func finish(_ webView: WKWebView) {
        readDecoration(webView)
        let shouldRecord = active != nil && active !== restoredNavigation && !provisional
        if !provisional { recordProtectionRevision(webView) }
        pendingProtectionRevision = nil
        position = nil
        active = nil
        status.progress = nil
        refresh(webView)
        if shouldRecord, let visit = status.onVisit, case .web(let address, _) = status.location,
            address.url == webView.url, address.url.scheme?.lowercased() == "https", status.failure == nil
        {
            visit(address, webView.title)
        }
        pendingAddress = nil
        hasDisplayedPage = true
        report?(true)
        printButton?.finished()
        #if os(macOS)
            status.login.finished()
        #endif
        #if DEBUG
            if simulated != nil, CommandLine.arguments.contains("-uitest-heavy-pin"),
                case .web(let destination, _) = status.location, destination.authority == "maps.example"
            {
                OSSignposter(subsystem: "Plume", category: .pointsOfInterest).emitEvent("Offline pin loaded")
            }
            if let address = uploadExample, simulated != nil,
                webView.url == address.url, ["upload.example", "login.example"].contains(address.authority)
            {
                // This simulated response has no TLS connection. Confine test trust to this exact document.
                let document = documentID
                status.location = .web(address, secure: true)
                status.canAnswer = { [weak self, weak webView] in
                    guard let self, !status.passive, let webView, webView === page, !provisional,
                        document == documentID,
                        FrontWindow.holds(webView)
                    else { return false }
                    return webView.url == address.url && !webView.isHiddenOrHasHiddenAncestor
                }
            }
            if showFormExample, let url = URL(string: "https://birds.example/") {
                showFormExample = false
                offlineForm = true
                let field = """
                    <label>Field notes<br><textarea rows="4" cols="32">A heron by the pond</textarea></label>
                    """
                let embedded = CommandLine.arguments.contains("-uitest-embedded-form")
                let search =
                    CommandLine.arguments.contains("-uitest-search")
                    ? "<label>Search <input type='search' autocomplete='off'></label>" : ""
                // Keep the child on the permitted local blank document. An inline
                // srcdoc frame navigates to a scheme the real policy denies.
                let frame = "<iframe title='Notebook' width='360' height='180'></iframe>"
                // A site may paint its page against the Mac's appearance, which is hardest on the glass above it.
                let opposite = CommandLine.arguments.contains("-uitest-opposite-page")
                let paint = opposite ? "<style>html{background:light-dark(black,white)}</style>" : ""
                let form = """
                    <!doctype html><html lang="en"><meta name="color-scheme" content="light dark">\(paint)
                    <title>Field notes</title><style>body{padding:2em;font:18px system-ui}textarea{font:inherit}</style>
                    \(search)\(embedded ? frame : field)
                    """
                active = webView.loadSimulatedRequest(URLRequest(url: url), responseHTML: form)
            } else if offlineForm, case .web(let address, _) = status.location, address.authority == "birds.example" {
                let document = documentID
                Task { [weak self, weak webView] in
                    guard let self, let webView, self.page === webView, documentID == document else { return }
                    if CommandLine.arguments.contains("-uitest-embedded-form") {
                        let prepared = try? await webView.callAsyncJavaScript(
                            """
                            const child = document.querySelector('iframe')?.contentDocument;
                            if (!child?.body || child.URL !== 'about:blank') return false;
                            const field = child.createElement('textarea');
                            field.rows = 4;
                            field.cols = 32;
                            field.setAttribute('aria-label', 'Field notes');
                            field.defaultValue = 'A heron by the pond';
                            child.body.append(field);
                            return true;
                            """, contentWorld: .defaultClient)
                        guard prepared as? Bool == true else { return }
                    }
                    guard self.page === webView, documentID == document, !provisional else { return }
                    if CommandLine.arguments.contains("-uitest-external-callback") {
                        // This offline fixture has no callback or registered application.
                        status.panels.ask(
                            site: address.authority, kind: .externalApp, message: "Example (com.example.sample)"
                        ) { _ in }
                    } else if CommandLine.arguments.contains("-uitest-app-link") {
                        // A fixed question and paused notice. No link or application is involved.
                        status.panels.ask(
                            site: address.authority, kind: .appLink("Notes Example"),
                            message: "com.example.notes · EXAMPLE123"
                        ) { [panels = status.panels] _ in
                            panels.hold(site: address.authority, app: "Notes Example") {}
                        }
                    } else {
                        status.panels.ask(site: address.authority, kind: .alert, message: "Your draft is ready.") { _ in
                        }
                    }
                }
            }
        #endif
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        guard webView === page, navigation === active else { return }
        navigationFailed(webView, error: error, beforeCommit: false)
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) {
        guard webView === page, navigation === active else { return }
        navigationFailed(webView, error: error, beforeCommit: true)
    }

    private func navigationFailed(_ view: WKWebView, error: any Error, beforeCommit: Bool) {
        let failure = error as NSError
        // FrameLoadInterruptedByPolicyChange is the WebKit policy-domain cancellation (102).
        // Its legacy SDK constants are deprecated. Only the recorded download may consume it.
        let interruption = failure.domain == "WebKitErrorDomain" && failure.code == 102
        #if os(macOS)
            if beforeCommit, let handoff = loopbackHandoff, handoff === active,
                interruption || (error as? URLError)?.code == .cancelled
            {
                loopbackHandoff = nil
                // The question stays open, even over a first page that never appeared.
                finishDownloadNavigation(view, failing: false)
                return
            }
        #endif
        if beforeCommit, hasDisplayedPage {
            // A redirect to another app keeps the current document, like a download.
            if let handoff = appHandoff, handoff === active, interruption || (error as? URLError)?.code == .cancelled {
                appHandoff = nil
                finishDownloadNavigation(view)
                return
            }
            if let handoff = downloadHandoff, handoff.document == documentID, handoff.navigation === active,
                interruption || (error as? URLError)?.code == .cancelled
            {
                finishDownloadNavigation(view)
                return
            }
            // An action download may never start a navigation. The response download may also
            // have finished its navigation in the didBecome callback before this cancellation.
            if interruption, active == nil, !provisional { return }
        }
        downloadHandoff = nil
        clickedResource = nil
        generatedResource = nil
        clickedNavigation = nil
        let failedTarget = failingURL ?? pendingAddress?.url ?? view.url
        let missingSite =
            beforeCommit && interruption && active != nil && missing?.navigation === active
            ? missing?.site : nil
        missing = nil
        let proxyReason =
            missingSite == nil ? storage?.proxy?.classifyFailure(for: failedTarget, error: error) : nil
        let matched =
            proxyReason == nil && !pendingProxyDecision.isFailClosed && beforeCommit
            && active != nil && active === secureAttempt && status.externalCallback == nil
        let offer = matched ? upgrade : nil
        let review = matched ? routerReview : nil
        let plain = matched && PageFailure.isUnanswered(error) ? plainRequest : nil
        upgrade = nil
        secureAttempt = nil
        defer {
            if let offer, offer.permits(error), status.failure != nil, !status.passive,
                !(review != nil && (error as? URLError)?.code == .secureConnectionFailed),
                !status.previewOnly, status.finishAuthentication == nil, status.replacePage != nil
            {
                status.failure = .unreachable
                status.connectionFailure = nil
                status.httpOffer = offer
            } else if let review, let issue = error as? URLError,
                issue.code != .appTransportSecurityRequiresSecureConnection,
                ConnectionFailure.reason(error) != .client,
                PageFailure.reason(error) == .certificate || (offer == nil && review.permits(error))
            {
                status.offerRouterReview(review, failed: issue.failingURL ?? failedTarget)
            } else if let plain, status.failure == .unreachable {
                status.missingHTTPS = true
                // Another try keeps the explanation if it fails again.
                if status.retryAddress != nil { status.retryAddress = plain }
            }
        }
        active = nil
        provisional = false
        #if !PLUME_STORE
            if beforeCommit, case .web(let old, _) = status.location { pageColors?.select(old) }
        #endif
        status.progress = nil
        defer {
            pendingAddress = nil
            failingURL = nil
            if beforeCommit, let rules = status.scripts { revokeAutoplay(using: rules) }
        }
        if let proxyReason {
            if let proxy = storage?.proxy, let failedTarget {
                status.proxyDecision = proxy.controller.decision(for: failedTarget, spaceID: proxy.spaceID)
            }
            if !beforeCommit || !hasDisplayedPage {
                fail(view, reason: proxyReason)
                return
            }
            status.video.end()
            status.dismissPanels()
            status.devices?.cancel(status)
            status.revoke()
            status.failed = true
            status.failure = proxyReason
            status.retryAddress = pendingAddress
            return
        }
        defer { if let missingSite { status.missingSite = missingSite } }
        guard let reason = missingSite == nil ? PageFailure.reason(error) : .notFound else {
            // WebKit cancels instead of finishing when a person stops a page or returns to one left while loading.
            if !beforeCommit { readDecoration(view) }
            guard !hasDisplayedPage else { return }
            // A replacement load can cancel the first request before its own start callback arrives.
            // Keep the gate alive briefly without retrying any request or hiding a transport failure.
            let cancelled = documentID
            startFailure?.cancel()
            startFailure = Task { [weak self, weak view] in
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self, let view, documentID == cancelled, active == nil, !hasDisplayedPage else { return }
                fail(view)
            }
            return
        }
        defer { status.connectionFailure = ConnectionFailure.reason(error) }
        if !beforeCommit || !hasDisplayedPage || reason == .terminated {
            fail(view, reason: reason)
            return
        }
        status.video.end()
        status.dismissPanels()
        status.devices?.cancel(status)
        status.revoke()
        status.failed = true
        status.failure = reason
        status.retryAddress = reason == .certificate ? nil : pendingAddress
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        #if os(iOS)
            if recover(webView) { return }
        #endif
        fail(webView, reason: .terminated)
    }

    #if os(iOS)
        /// Opens a page again whose process iOS ended to get memory back, which is ordinary here.
        ///
        /// A hidden page waits until the person returns to it. One that ends in front of them, or again right away,
        /// shows the error page. WebKit often reports a loss in the background only once the app is back, so a page
        /// that just came on screen still counts as hidden.
        ///
        /// - Parameter view: The page that lost its process.
        /// - Returns: False when the error page must explain what happened.
        private func recover(_ view: WKWebView) -> Bool {
            let isWatched =
                FrontWindow.shows(view) && appeared.map({ $0.duration(to: .now) > .seconds(3) }) ?? true
            guard view === page, report != nil, isolatedVisit == nil, hasDisplayedPage, view.url != nil,
                !isWatched, status.failure == nil,
                recovered.map({ $0.duration(to: .now) > .seconds(20) }) ?? true
            else { return false }
            status.dismissPanels()
            status.revoke()
            place.replaced()
            status.forgetLocation()
            isLost = true
            returned()
            return true
        }

        /// Loads a lost page as soon as it is on screen in the app that the person uses.
        func returned() {
            guard let page else { return }
            if FrontWindow.shows(page) { appeared = .now }
            guard isLost, FrontWindow.holds(page) else { return }
            isLost = false
            recovered = .now
            isRecovering = true
            perform(.reload)
            // Nothing of the document is left to lose, so leaving it needs no question.
            hasDisplayedPage = false
        }
    #endif

    #if os(macOS)
        /// Places native controls above the page in WebKit’s full-screen window.
        ///
        /// - Parameters:
        ///   - visible: Whether media is entering or occupying full screen.
        ///   - view: The originating web view.
        func showExit(_ visible: Bool, on view: WKWebView?) {
            guard view === page else { return }
            guard visible, let view, report != nil else {
                exitControl?.removeFromSuperview()
                exitControl = nil
                status.exitWebsite = nil
                leavingFullScreen = false
                return
            }
            guard exitControl == nil else { return }
            let exit: () -> Void = { [weak self, weak view] in
                guard let self, let view, view === self.page else { return }
                self.leavingFullScreen = true
                view.closeAllMediaPresentations(completionHandler: nil)
            }
            status.exitWebsite = exit
            let control: NSView
            let container: NSView
            if let makeNotice = status.makeFullScreenNotice {
                status.devices?.cancel(status)
                guard view.fullscreenState == .inFullscreen else { return }
                guard !leavingFullScreen, !provisional, hasDisplayedPage, !view.isHiddenOrHasHiddenAncestor,
                    let window = NSApplication.shared.keyWindow, let content = window.contentView,
                    view.isDescendant(of: content),
                    let site = status.fullScreenSite(at: view.url)
                else {
                    exit()
                    return
                }
                // WebKit's empty title otherwise remains an invisible text element above the page.
                if window.title.isEmpty {
                    window.titleVisibility = .hidden
                    window.title = String(localized: "Website full screen")
                }
                container = content
                control = makeNotice(site, status.secureSite != nil) { [weak self, weak view, weak window] in
                    guard let self, let view, view === self.page, let window, let content = window.contentView,
                        view.isDescendant(of: content), let notice = self.exitControl, notice.isDescendant(of: content),
                        view.fullscreenState == .inFullscreen
                    else { return }
                    guard !self.leavingFullScreen, let controller = window.windowController,
                        controller.window === window
                    else { return exit() }
                    // Let the full-screen host finish returning the document, as Escape does.
                    self.leavingFullScreen = true
                    controller.cancelOperation(notice)
                    Task { @MainActor [weak self, weak view, weak notice] in
                        do { try await Task.sleep(for: .seconds(1)) } catch { return }
                        guard let self, let notice, notice === self.exitControl, let view, view === self.page,
                            view.fullscreenState == .inFullscreen
                        else { return }
                        exit()
                    }
                }
            } else {
                container = view
                control = NSButton(
                    title: String(localized: "Exit full screen (Esc)"), target: self, action: #selector(exitVideo))
            }
            control.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(control, positioned: .above, relativeTo: nil)
            NSLayoutConstraint.activate([
                control.centerXAnchor.constraint(equalTo: container.centerXAnchor),
                control.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor, constant: 12),
            ])
            exitControl = control
        }

        @objc private func exitVideo() {
            page?.closeAllMediaPresentations(completionHandler: nil)
        }
    #else
        /// Offers a way out of WebKit’s full screen, which draws its own controls and closes with a swipe.
        ///
        /// - Parameters:
        ///   - visible: Whether media is entering or occupying full screen.
        ///   - view: The originating web view.
        func showExit(_ visible: Bool, on view: WKWebView?) {
            guard view === page else { return }
            guard visible, let view, report != nil else { return status.exitWebsite = nil }
            guard status.exitWebsite == nil else { return }
            status.devices?.cancel(status)
            status.exitWebsite = { [weak view] in view?.closeAllMediaPresentations(completionHandler: nil) }
        }
    #endif

    /// Takes the title, the color and the icon from the document on screen.
    private func readDecoration(_ view: WKWebView) {
        updateTitle(view)
        guard case .web(let address, _) = status.location, address.url == view.url else { return }
        if !provisional, status.failure == nil, let hue = view.themeColor.flatMap(PageHue.init) {
            status.decoration.hue = hue
        }
        readSiteIcon(view, document: documentID)
    }

    private func updateTitle(_ view: WKWebView) {
        guard view === page, report != nil, !provisional, status.failure == nil,
            case .web(let address, _) = status.location, address.url == view.url
        else { return }
        status.decoration.rename(view.title)
    }

    private func readSiteIcon(_ view: WKWebView, document: UUID) {
        guard iconDocument != document, !provisional, case .web(let source, _) = status.location,
            view.url == source.url, let origin = Self.iconOrigin(for: source)
        else { return }
        iconDocument = document
        Task { [weak self, weak view] in
            guard let view, self?.page === view, self?.documentID == document,
                self?.provisional == false, self?.report != nil, view.url == source.url
            else { return }
            let cache = self?.canRequestIcon == true ? self?.storage?.siteIcons : nil
            let start = ContinuousClock.now
            let site = source.authority
            let cached = cache?.entry(for: site, now: start)
            let arguments: [String: Any] = [
                "remote": cache != nil, "expected": origin, "cached": cached?.path ?? "",
            ]
            guard
                let result = try? await view.callAsyncJavaScript(
                    SiteIcon.script, arguments: arguments, in: nil, contentWorld: .defaultClient) as? [String: Any],
                let self, !Task.isCancelled, page === view, report != nil, !provisional, documentID == document,
                status.failure == nil, case .web(let address, _) = status.location, address.url == view.url,
                address.url == source.url,
                cache == nil || (canRequestIcon && storage?.siteIcons === cache)
            else { return }
            if result["hit"] as? Bool == true, let cached, cached.expires > .now {
                status.decoration.reuse(cached.image)
            } else if let data = result["data"] as? String {
                let path = result["path"] as? String
                let seconds = result["seconds"] as? Int
                let badge = status.decoration
                badge.display(data) { [weak self, weak cache, weak badge] image in
                    guard let self, let cache, storage?.siteIcons === cache, documentID == document,
                        page?.url == source.url, !provisional, canRequestIcon, let path, let seconds, seconds > 0
                    else { return }
                    cache.insert(image, for: site, path: path, seconds: seconds, now: start)
                    badge?.markReusable(image)
                }
            }
        }
    }

    private var canRequestIcon: Bool {
        guard simulated == nil, status.allowsSiteIcon, !status.previewOnly, status.finishAuthentication == nil,
            status.runningScripts, let site = status.secureSite, let scripts = status.scripts, !scripts.saving
        else { return false }
        return scripts.allows(site)
    }

    private func observe(_ view: WKWebView) {
        // These KVO properties belong to the main-actor web view. Always read current values together.
        func watch<Value>(_ path: KeyPath<WKWebView, Value>) -> NSKeyValueObservation {
            view.observe(path) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.refresh(view) }
            }
        }
        observations = [
            view.observe(\.title) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    self?.updateTitle(view)
                    #if os(macOS)
                        if self?.status.extensionWindow != nil {
                            self?.storage?.extensions?.windows.changed(.title, in: view)
                        }
                    #endif
                }
            },
            view.observe(\.isLoading) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    #if os(macOS)
                        if self?.status.extensionWindow != nil {
                            self?.storage?.extensions?.windows.changed(.loading, in: view)
                        }
                    #endif
                }
            },
            view.observe(\.url) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    self?.refresh(view)
                    #if os(macOS)
                        if self?.status.extensionWindow != nil {
                            self?.storage?.extensions?.windows.changed(.URL, in: view)
                        }
                    #endif
                }
            },
            view.observe(\.fullscreenState) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    if view.fullscreenState != .exitingFullscreen {
                        self?.showExit(view.fullscreenState != .notInFullscreen, on: view)
                    }
                }
            },
            view.observe(\.estimatedProgress) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    guard let self, view === self.page, self.status.isLoading else { return }
                    self.status.progress = view.estimatedProgress
                }
            },
            watch(\.cameraCaptureState), watch(\.microphoneCaptureState),
            watch(\.serverTrust), watch(\.hasOnlySecureContent),
            watch(\.canGoBack), watch(\.canGoForward),
        ]
    }

    /// Notes which calls are live before WebKit lets this page capture, because WebKit then mutes all the others.
    private func keepOtherCalls() {
        joining = true
        let limit = ContinuousClock.now + .seconds(2)
        for other in Self.live.allObjects where other !== self && other.status.hasCall {
            guard let view = other.page else { continue }
            var devices = other.interrupted.map { $0.limit > .now ? $0.devices : [] } ?? []
            if view.microphoneCaptureState == .active { devices.insert(.microphone) }
            if view.cameraCaptureState == .active { devices.insert(.camera) }
            other.interrupted = devices.isEmpty ? nil : (devices, limit)
        }
    }

    /// Stops watching the other calls soon after this one is live, because WebKit has muted them by then.
    ///
    /// A mute that comes later was made by the person or the site.
    private func finishJoining() {
        guard joining else { return }
        joining = false
        let limit = ContinuousClock.now + .milliseconds(300)
        for other in Self.live.allObjects where other !== self {
            if let interrupted = other.interrupted, interrupted.limit > limit { other.interrupted?.limit = limit }
        }
    }

    /// Brings back only what was live, and only once.
    ///
    /// WebKit mutes every live device of a page within a millisecond. One that goes quiet while the other stays live was
    /// muted on purpose, so it stays muted. So does a device the site or the person had muted before.
    private func continueInterruptedCall(_ view: WKWebView) {
        guard let interrupted else { return }
        guard status.hasCall, interrupted.limit > .now else {
            self.interrupted = nil
            return
        }
        guard returning == nil, !quiet(interrupted.devices, in: view).isEmpty else { return }
        returning = Task { [weak self, weak view] in
            // WebKit reports the microphone and the camera one after the other.
            do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
            guard let self else { return }
            returning = nil
            guard let view, view === page, status.hasCall, let noted = self.interrupted?.devices else { return }
            let muted = quiet(noted, in: view)
            if muted == noted {
                self.interrupted = nil
                for device in muted { resume(device, in: view) }
            } else {
                self.interrupted?.devices.subtract(muted)
            }
        }
    }

    private func quiet(
        _ devices: Set<DeviceRequest.Resource>, in view: WKWebView
    ) -> Set<DeviceRequest.Resource> {
        devices.filter { ($0 == .microphone ? view.microphoneCaptureState : view.cameraCaptureState) == .muted }
    }

    private func resume(_ resource: DeviceRequest.Resource, in view: WKWebView) {
        if resource == .microphone, status.microphoneAccess, view.microphoneCaptureState == .muted {
            view.setMicrophoneCaptureState(.active, completionHandler: nil)
        } else if resource == .camera, status.cameraAccess, view.cameraCaptureState == .muted {
            view.setCameraCaptureState(.active, completionHandler: nil)
        }
    }

    private func refresh(_ view: WKWebView) {
        guard view === page, report != nil else { return }
        continueInterruptedCall(view)
        status.camera = view.cameraCaptureState == .active
        status.microphone = view.microphoneCaptureState == .active
        if status.camera || status.microphone { finishJoining() }
        status.checkCapture(video: view.cameraCaptureState != .none, audio: view.microphoneCaptureState != .none)
        let microphonePaused = status.hasCall && view.microphoneCaptureState == .muted
        if status.microphonePaused != microphonePaused { status.microphonePaused = microphonePaused }
        let cameraPaused = status.hasCall && view.cameraCaptureState == .muted
        if status.cameraPaused != cameraPaused { status.cameraPaused = cameraPaused }
        status.canGoBack = view.canGoBack
        status.canGoForward = view.canGoForward
        // URL observation can precede didStart. Do not publish a pending download as the
        // displayed page. A same-document history change still updates the current address.
        guard !provisional, case .web(let current, _) = status.location,
            let url = view.url,
            url == current.url
                || (url != clickedResource && url != generatedResource?.url && url != generatedResource?.redirected
                    && downloadHandoff == nil && pendingGenerated == nil)
                || view.backForwardList.currentItem?.url == url
                || url.absoluteString.prefix(while: { $0 != "#" })
                    == current.url.absoluteString.prefix(while: { $0 != "#" }),
            let address = url == current.url ? current : WebAddress(url),
            address.authority == current.authority,
            url.scheme == current.url.scheme
        else { return }
        #if DEBUG
            if !view.isLoading, isPictureFixture(url) {
                status.location = .web(address, secure: true)
                return
            }
        #endif
        status.location = .committed(address, trusted: view.serverTrust != nil, encrypted: view.hasOnlySecureContent)
        recordAutoplayPreferences(view)
        place.ask()
        // Never turn a provisional URL, an authentication callback or a preview into an interactive tab.
        if !hasDisplayedPage, active != nil, status.secureSite != nil, status.failure == nil,
            !status.previewOnly, status.finishAuthentication == nil, status.onFirstPresentation != nil
        {
            hasDisplayedPage = true
            status.onFirstPresentation?()
            status.onFirstPresentation = nil
        }
    }

    /// Remembers which page stopped, before everything about it is cleared.
    private func stopped() -> PageStop {
        var stop = PageStop(address: pendingAddress, isRepeated: status.isReopened)
        // Previews, sign-in windows and services on the local network keep their own rules.
        guard isolatedVisit == nil, !assistant, !status.previewOnly, status.finishAuthentication == nil,
            status.externalCallback == nil
        else { return stop }
        if case .web(let address, _) = status.location { stop.address = address }
        if !stop.isRepeated { stop.harden = PageStop.hardening(status.secureSite, in: storage?.protection) }
        return stop
    }

    private func fail(_ view: WKWebView, reason: PageFailure = .unavailable) {
        guard view === page, report != nil else { return }
        status.decoration.hue = nil
        place.end()
        let savedProxy = status.proxyDecision
        let stop = reason == .terminated ? stopped() : nil
        status.exitWebsite?()
        showExit(false, on: view)
        awaitingInitialRequest = false
        active = nil
        clickedResource = nil
        generatedResource = nil
        clickedNavigation = nil
        downloadHandoff = nil
        status.reset()
        if reason == .proxyBlocked {
            status.proxyDecision = savedProxy
            status.retryAddress = pendingAddress
        }
        status.failure = reason
        status.stop = stop
        let notify = report
        report = nil
        notify?(false)
    }
}

extension WebKitPage: WKUIDelegate {
    /// Handles new windows delivered directly to the UI delegate without sharing an opener.
    ///
    /// - Parameters:
    ///   - webView: The requesting view.
    ///   - configuration: WebKit’s proposed shared configuration, unused for independent tabs.
    ///   - navigationAction: The requested navigation and its source.
    ///   - windowFeatures: Website window preferences, ignored by the native interface.
    /// - Returns: Always nil. Plume owns the new tab and all its controls.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let document = documentID
        Task { [weak self, weak webView] in
            guard let self, let webView, documentID == document else { return }
            await requestChild(webView, action: navigationAction)
        }
        return nil
    }

    private func requestLocalService(_ view: WKWebView, action: WKNavigationAction, from visit: HTTPDestination) async {
        let frame = action.sourceFrame
        let document = documentID
        func current() -> Bool {
            guard view === page, report != nil, documentID == document, !provisional, hasDisplayedPage,
                status.failure == nil, status.replacePage != nil, status.sharesLocalSession(with: visit),
                !view.isHiddenOrHasHiddenAncestor, FrontWindow.holds(view), FrontWindow.current?.isAsking == false,
                visit.containsRouterURL(view.url),
                frame.webView === view, frame.isMainFrame, frame.securityOrigin.`protocol` == "http",
                frame.securityOrigin.host == visit.plain.host()
            else { return false }
            let port = frame.securityOrigin.port
            return (port == 0 ? 80 : port) == (visit.plain.port ?? 80)
        }
        guard action.navigationType == .linkActivated || action.navigationType == .other,
            !action.shouldPerformDownload, !action.isContentRuleListRedirect, current(),
            let target = visit.localLink(action.request),
            await edits?.takeClick(view, in: frame) == true, !Task.isCancelled, current()
        else { return }
        if target.site == visit.site {
            view.load(URLRequest(url: target.plain))
        } else {
            status.retryAddress = nil
            status.connectionFailure = nil
            status.failure = .unreachable
            status.httpOffer = target
        }
    }

    private func requestChild(_ view: WKWebView, action: WKNavigationAction, background: Bool = false) async {
        if let visit = isolatedVisit {
            if visit.isRouter { await requestLocalService(view, action: action, from: visit) }
            return
        }
        let frame = action.sourceFrame
        guard background || action.targetFrame == nil, !action.shouldPerformDownload, !action.isContentRuleListRedirect,
            let site = childSource(view, frame), let address = NavigationPolicy.child(action.request)
        else { return }
        let document = documentID
        let clicked = await edits?.takeClick(view, in: frame) == true
        guard !Task.isCancelled, documentID == document, childSource(view, frame) == site else { return }
        let target = storage?.links.cleans(site) == false ? address : LinkPrivacy.clean(address)
        if background {
            if clicked { _ = status.openBackgroundTab?(target) }
            return
        }
        if clicked, action.navigationType == .linkActivated || action.navigationType == .other,
            status.openClickedTab?(target) == true
        {
            return
        }
        // Never attribute an embedded request to the top site or offer it a persistent choice.
        if frame.isMainFrame { status.panels.offer(from: site, url: target.url) }
    }

    private func childSource(_ view: WKWebView, _ frame: WKFrameInfo) -> String? {
        guard view === page, frame.webView === view, !provisional, status.finishAuthentication == nil,
            status.canAnswerDevice, !status.showingScripts, !status.showingAlerts, let site = status.secureSite
        else { return nil }
        if frame.isMainFrame { return source(view, frame) }
        guard let origin = Self.authority(frame.securityOrigin), !origin.isEmpty,
            let rules = status.scripts, status.runningScripts, !rules.saving,
            rules.allows(site), rules.allows(origin)
        else { return nil }
        return site
    }

    private func source(_ view: WKWebView, _ frame: WKFrameInfo) -> String? {
        guard view === page, frame.webView === view, frame.isMainFrame, status.exitWebsite == nil, status.canAnswer(),
            let site = status.secureSite, Self.authority(frame.securityOrigin) == site
        else { return nil }
        return site
    }

    private func downloadSource(_ view: WKWebView, _ frame: WKFrameInfo) -> Bool {
        if source(view, frame) != nil { return true }
        // During a provisional load WebKit can already expose the pending URL. The visible
        // committed document and its frame still define the requesting site's identity.
        guard provisional || view.isLoading, hasDisplayedPage, view === page, report != nil,
            !status.passive, !status.previewOnly, status.peek == nil, status.exitWebsite == nil,
            status.failure == nil, status.finishAuthentication == nil, status.panels.question == nil,
            status.panels.popup == nil, !status.video.presenting, frame.isMainFrame, frame.webView === view,
            let site = status.secureSite, Self.authority(frame.securityOrigin) == site,
            FrontWindow.holds(view), !view.isHiddenOrHasHiddenAncestor
        else { return false }
        return true
    }

    private func canRuleOutEdits(_ view: WKWebView, forSleep: Bool) async -> Bool {
        let world: WKContentWorld
        let legacy: Bool
        if #available(macOS 27, *) {
            let configuration = WKContentWorld.Configuration()
            configuration.allowAccessingClosedShadowRoots = true
            world = WKContentWorld(configuration: configuration)
            legacy = false
        } else {
            world = .defaultClient
            legacy = true
        }
        // Stop at the host. Never inspect a component or read a form value.
        // Older WebKit cannot expose closed roots. Include custom elements and empty containers.
        let check = """
            if (document.designMode === 'on') return true;
            const walker = document.createTreeWalker(document, NodeFilter.SHOW_ELEMENT);
            const fields = 'textarea,select,[contenteditable],iframe,frame,object,embed,' +
                (sleeping ? 'input' : 'input:not([type=hidden])');
            let count = 0;
            for (let node = walker.nextNode(); node; node = walker.nextNode()) {
                if (++count > 50000 || node.shadowRoot || node.matches(fields)) return true;
                if (legacy && (node.localName.includes('-') ||
                    node.matches('div:empty,span:empty,section:empty,article:empty,main:empty'))) return true;
            }
            return false;
            """
        let result = try? await view.callAsyncJavaScript(
            check, arguments: ["sleeping": forSleep, "legacy": legacy], contentWorld: world)
        return result as? Bool == false
    }

    private func mayLeave(_ view: WKWebView, address: WebAddress, document: UUID, advancing: Bool = false) async
        -> Bool
    {
        if let edits {
            if await edits.isClean(view, leaving: true, advancing: advancing) {
                return !advancing || (status.secureSite != nil && view.url == address.url && status.canAnswer())
            }
        } else if await canRuleOutEdits(view, forSleep: false) {
            return true
        }
        guard view === page, document == documentID, !provisional, report != nil,
            FrontWindow.holds(view)
        else { return false }
        return await withCheckedContinuation { continuation in
            status.panels.ask(site: address.authority, kind: .leave, message: "") { value in
                continuation.resume(returning: value != nil)
            }
        }
    }

    private func ask(_ view: WKWebView, _ frame: WKFrameInfo, _ kind: PageQuestion.Kind, _ message: String) async
        -> String?
    {
        guard let site = source(view, frame) else { return nil }
        let response: String? = await withCheckedContinuation { continuation in
            status.panels.ask(site: site, kind: kind, message: message) { value in
                continuation.resume(returning: value)
            }
        }
        guard source(view, frame) == site else { return nil }
        return response
    }

    func webView(
        _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async {
        _ = await ask(webView, frame, .alert, message)
    }

    func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async -> Bool {
        await ask(webView, frame, .confirm, message) != nil
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?, initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        await ask(webView, frame, .prompt(PageQuestion.clean(defaultText ?? "")), prompt)
    }

    /// Checks the upload control against the current top-level document.
    ///
    /// - Parameters:
    ///   - view: The requesting web view.
    ///   - frame: The frame that owns the upload control.
    ///   - directories: Whether the control asks for a directory.
    /// - Returns: The verified authority, or nil if the request cannot open a file picker.
    func uploadSite(_ view: WKWebView, frame: WKFrameInfo, directories: Bool) -> String? {
        guard !directories, !provisional, hasDisplayedPage, let url = frame.request.url,
            url == view.url, case .web(let address, true) = status.location, address.url == url
        else { return nil }
        return source(view, frame)
    }

    #if os(iOS)
        /// Offers Plume’s own actions for a link, and the system’s for a picture.
        ///
        /// - Parameters:
        ///   - webView: The page under the finger.
        ///   - elementInfo: The link under the finger, if any.
        /// - Returns: The menu, without loading a preview of the link.
        func webView(
            _ webView: WKWebView, contextMenuConfigurationFor elementInfo: WKContextMenuElementInfo
        ) async -> UIContextMenuConfiguration? {
            guard webView === page, !provisional, status.canAnswerDevice else { return nil }
            let link = elementInfo.linkURL.flatMap(WebAddress.init), document = documentID
            return UIContextMenuConfiguration(actionProvider: { [weak self, weak webView] suggested in
                guard let self, let webView, let link, let site = status.secureSite else {
                    return UIMenu(children: suggested)
                }
                @MainActor func isSame() -> Bool {
                    webView === self.page && document == self.documentID && self.status.secureSite == site
                }
                let target = storage?.links.cleans(site) == false ? link : LinkPrivacy.clean(link)
                var actions: [UIMenuElement] = []
                if target.url.scheme?.lowercased() == "https" {
                    actions = [
                        UIAction(
                            title: String(localized: "Open in New Tab"),
                            image: UIImage(systemName: "plus.square.on.square")
                        ) {
                            _ in if isSame() { _ = self.status.openClickedTab?(target) }
                        },
                        UIAction(
                            title: String(localized: "Open in Background"), image: UIImage(systemName: "square.stack")
                        ) {
                            _ in if isSame() { _ = self.status.openBackgroundTab?(target) }
                        },
                    ]
                    if downloadOwner(for: webView) != nil, allowsDownload(target.url) {
                        actions.append(
                            UIAction(
                                title: String(localized: "Download Linked File"),
                                image: UIImage(systemName: "arrow.down.circle")
                            ) {
                                _ in if isSame() { self.save(target, from: webView) }
                            })
                    }
                }
                actions.append(
                    UIAction(title: String(localized: "Copy Link"), image: UIImage(systemName: "document.on.document"))
                    {
                        _ in UIPasteboard.general.url = target.url
                    })
                // Plume opens links itself, and the reading list belongs to Safari. A picture keeps its own Copy.
                var unwanted: Set = ["WKElementActionTypeOpen", "WKElementActionTypeAddToReadingList"]
                let names = suggested.compactMap { ($0 as? UIAction)?.identifier.rawValue }
                if !names.contains("WKElementActionTypeSaveImage") { unwanted.insert("WKElementActionTypeCopy") }
                let others = suggested.filter { !unwanted.contains(($0 as? UIAction)?.identifier.rawValue ?? "") }
                return UIMenu(children: [UIMenu(options: .displayInline, children: actions)] + others)
            })
        }

        private func save(_ target: WebAddress, from view: WKWebView) {
            let document = documentID
            view.startDownload(using: URLRequest(url: target.url)) { [weak self, weak view] download in
                guard let self, let view, document == documentID, let owner = downloadOwner(for: view),
                    allowsDownload(target.url), let transfer = WebTransfer(download, menuTarget: target, in: view)
                else { download.cancel(nil); return }
                owner.receive(transfer)
            }
        }
    #endif

    #if os(macOS)
        func webView(
            _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void
        ) {
            guard let site = uploadSite(webView, frame: frame, directories: parameters.allowsDirectories),
                let window = NSApplication.shared.keyWindow
            else {
                completionHandler(nil)
                return
            }
            let document = documentID
            status.selectFiles(in: window, site: site, multiple: parameters.allowsMultipleSelection) {
                [weak self, weak webView, weak window] files in
                guard let self, let webView, let window, window.isKeyWindow, let files,
                    document == documentID, uploadSite(webView, frame: frame, directories: false) == site
                else {
                    completionHandler(nil)
                    return
                }
                completionHandler(files)
            }
        }
    #endif

    #if os(iOS)
        // Without this, WebKit shows its own question, which can cover one of Plume's.
        func webView(
            _ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin,
            initiatedByFrame frame: WKFrameInfo,
            decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void
        ) {
            guard webView === page, frame.webView === webView, let presenter = status.devices,
                let top = status.secureSite, let requester = Self.authority(frame.securityOrigin),
                let request = DeviceRequest(
                    location: status.location, origin: top, frame: requester,
                    embedded: !frame.isMainFrame, resource: .motion)
            else { return decisionHandler(.deny) }
            let document = documentID
            presenter.request(request, on: status) { [weak self, weak webView] allowed in
                guard allowed, let self, let webView, webView === page, documentID == document,
                    status.secureSite == request.site
                else { return decisionHandler(.deny) }
                decisionHandler(.grant)
            }
        }
    #endif

    func webView(
        _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void
    ) {
        let resource: DeviceRequest.Resource
        switch type {
        case .camera: resource = .camera
        case .microphone: resource = .microphone
        case .cameraAndMicrophone: resource = .both
        @unknown default:
            decisionHandler(.deny)
            return
        }
        guard storage?.proxy?.restrictPeers != true,
            webView === page, frame.webView === webView, let presenter = status.devices,
            let top = Self.authority(origin), let requester = Self.authority(frame.securityOrigin),
            let request = DeviceRequest(
                location: status.location, origin: top, frame: requester,
                embedded: !frame.isMainFrame, resource: resource)
        else {
            decisionHandler(.deny)
            return
        }
        let document = documentID
        presenter.request(request, on: status) { [weak self, weak webView, weak presenter] allowed in
            guard allowed else { return decisionHandler(.deny) }
            Task { @MainActor [weak self, weak webView, weak presenter] in
                guard let self, let webView, webView === page, status.canAnswerDevice,
                    storage?.proxy?.restrictPeers != true, let presenter, status.devices === presenter,
                    documentID == document, status.secureSite == request.site,
                    await status.authorizeHardware(request), webView === page, documentID == document,
                    storage?.proxy?.restrictPeers != true
                else {
                    decisionHandler(.deny)
                    return
                }
                if request.embedded {
                    // Embedded frames keep foreground-only access and cannot join another document's call.
                    guard !status.hasCall else { return decisionHandler(.deny) }
                    status.authorize(request)
                } else if !status.beginCall(request) {
                    return decisionHandler(.deny)
                }
                keepOtherCalls()
                decisionHandler(.grant)
            }
        }
    }

    /// Refuses WebKit's own location requests.
    ///
    /// WebKit on the Mac has no source of positions, so a granted page would wait forever. ``LocationBridge`` handles
    /// main documents instead, and nothing else may have the position.
    @available(macOS 27, *)
    func webView(
        _ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo
    ) async -> WKPermissionDecision { .deny }

    private func locate(_ request: LocationBridge.Request) {
        guard request.needed else { return place.stop(document: request.document) }
        place.show(hidden: !request.visible)
        place.start(document: request.document, site: request.site, precise: request.precise)
    }

    private static func authority(_ origin: WKSecurityOrigin) -> String? {
        guard origin.`protocol` == "https", (0...65535).contains(origin.port) else { return nil }
        let port = origin.port == 0 || origin.port == 443 ? "" : ":\(origin.port)"
        return origin.host.lowercased() + port
    }
}
