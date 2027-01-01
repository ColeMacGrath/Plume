import SwiftUI
import AVFoundation
import Observation

/// A request from a native browser control.
nonisolated enum PageCommand: Equatable, Sendable {
    /// Visit a checked web address.
    case visit(WebAddress)
    /// Return to the previous page.
    case back
    /// Advance to the next page.
    case forward
    /// Fetch the current page again.
    case reload
    /// Cancel the current load.
    case stop
}

/// The location and trust evidence for the document currently on screen.
nonisolated enum PageLocation: Equatable, Sendable {
    /// No document has committed yet.
    case empty
    /// The built-in offline document.
    case local
    /// A committed web document with its current transport evidence.
    case web(WebAddress, secure: Bool)

    /// Derives a location from a committed URL and WebKit's transport evidence.
    ///
    /// - Parameters:
    ///   - url: The URL supplied by WebKit at commit.
    ///   - trusted: Whether the system supplied server trust for this document.
    ///   - encrypted: Whether all resources used secure connections.
    /// - Returns: A checked location, or empty for an unsupported URL.
    static func committed(_ url: URL?, trusted: Bool, encrypted: Bool) -> Self {
        guard let url else { return .empty }
        if url.absoluteString == "about:blank" { return .local }
        guard let address = WebAddress(url) else { return .empty }
        return committed(address, trusted: trusted, encrypted: encrypted)
    }

    /// Refreshes the transport evidence for a checked web address without parsing again.
    ///
    /// - Parameters:
    ///   - address: The committed web address.
    ///   - trusted: Whether WebKit supplied server trust.
    ///   - encrypted: Whether all page resources used secure connections.
    /// - Returns: The web location with its updated security state.
    static func committed(_ address: WebAddress, trusted: Bool, encrypted: Bool) -> Self {
        .web(address, secure: address.url.scheme?.lowercased() == "https" && trusted && encrypted)
    }
}

#if os(macOS)
    /// How a sign-in for an app that waits on this Mac ended.
    nonisolated enum SignInReturn: Equatable, Sendable {
        /// The app took the answer.
        case delivered
        /// The person kept the answer from the app.
        case declined
        /// No app was listening any more.
        case unanswered
        /// The proxy rules don’t allow a direct connection to this Mac.
        case blocked
    }
#endif

/// The properties a window can observe independently during navigation.
@Observable final class PageNavigation {
    /// Whether the ordinary browser factory allows a single same-origin icon request.
    @ObservationIgnored var allowsSiteIcon = false

    /// Whether the owning ordinary window allows on-demand card pictures.
    @ObservationIgnored var allowsTabPicture = false
    /// Requests one checked image, optionally inspecting readable components for temporary cards.
    @ObservationIgnored var tabPicture: ((_ inspectComponents: Bool) async -> PlatformImage?)?

    /// The document eligible for a card, absent for private surfaces and sensitive page states.
    var pictureIdentity: UUID? {
        guard allowsTabPicture, !previewOnly, finishAuthentication == nil, externalCallback == nil, secureSite != nil,
            !isLoading, !failed, failure == nil, !camera, !microphone, granted.isEmpty,
            locationSite == nil, peek == nil, exitWebsite == nil, !video.presenting, video.floatingSite == nil,
            panels.question == nil, panels.popup == nil, !showingAlerts, !showingScripts
        else { return nil }
        return searchIdentity
    }

    /// The page's store for tracking and scoped removal controls.
    weak var privacyStore: WebKitStorage?
    /// Active proxy routing decision for the current document or failed request.
    var proxyDecision: ProxyDecision = .direct
    /// Shared proxy controller exposed to site controls for per-site overrides.
    weak var proxyController: ProxyController?
    /// Owning space identifier for per-site proxy overrides, absent in private windows.
    var proxySpaceID: UUID?
    #if !PLUME_STORE
        /// Opens proxy settings from the recovery page or site lock popover.
        @ObservationIgnored var openProxySettings: (() -> Void)?
    #endif
    /// The last committed navigation's requested privacy level.
    var activeProtection = DocumentProtection()
    /// Whether this WebKit version could not verify fingerprint protection.
    var fingerprintUnavailable = false
    /// Session-only identity for an ordinary browser window.
    var extensionWindow: UUID?
    /// Updates selection as this page returns to the foreground.
    @ObservationIgnored var extensionFocus: ((Bool) -> Void)?
    #if !PLUME_STORE
        /// Opens a Chrome extension’s popup beside this page, or tells the extension about the click when it has none.
        @ObservationIgnored var openExtension: ((ChromeExtension, _ clicked: Bool) -> Bool)?
    #endif

    /// Matches system callbacks only inside the dedicated sign-in window.
    @ObservationIgnored var finishAuthentication: ((URL) -> Bool)?
    /// One app-initiated code transaction tied to this live ordinary tab.
    @ObservationIgnored var externalCallback: ExternalAppCallback?
    #if os(macOS)
        /// The sign-in that an app on this Mac started here and waits for on a local port.
        @ObservationIgnored var loopback: LoopbackReturn?
        /// The end of that sign-in, shown until another document opens.
        private(set) var signInReturn: SignInReturn?
        @ObservationIgnored private var delivery: Task<Void, Never>?
        /// Passes an approved answer to the waiting app.
        ///
        /// Tests replace it, because their sandbox can’t accept connections.
        @ObservationIgnored var handOver: (LoopbackReturn, URL) async -> LoopbackReturn.Answer = {
            await $0.deliver($1)
        }

        /// Offers a sign-in answer to the app that waits for it, in place of opening its plain HTTP address.
        ///
        /// Nothing leaves the page before the person agrees. A website gets one question for each sign-in, so it can’t
        /// repeat a refused one.
        ///
        /// - Parameters:
        ///   - url: A main-frame destination chosen by the page.
        ///   - open: Opens the secure page that the app names next, or nil to show the result instead. The system’s
        ///     sign-in window never follows it.
        /// - Returns: Whether this was the expected return. The engine must then cancel the navigation.
        func returnToLocalApp(_ url: URL, open: ((WebAddress) -> Void)?) -> Bool {
            guard let request = loopback, request.matches(url) else { return false }
            // An unanswered pop-up offer gives way. Without the return, the page would wait forever.
            panels.dismissPopup()
            // Another question or presentation keeps the screen. The page can try again after it.
            guard undisturbed else { return true }
            let document = searchIdentity
            // The visible page can belong to another account provider that the sign-in passed through.
            panels.ask(
                site: request.issuer, kind: .localApp, message: request.site, clicked: true
            ) { [weak self] answer in
                guard let self, searchIdentity == document, loopback != nil else { return }
                loopback = nil
                guard answer != nil else {
                    signInReturn = .declined
                    return
                }
                deliver(url, to: request, open: finishAuthentication == nil ? open : nil)
            }
            return true
        }

        private func deliver(_ url: URL, to request: LoopbackReturn, open: ((WebAddress) -> Void)?) {
            guard proxyController?.decision(for: url, spaceID: proxySpaceID).isFailClosed != true else {
                signInReturn = .blocked
                return
            }
            let document = searchIdentity
            let handOver = handOver
            delivery = Task { [weak self] in
                let answer = await handOver(request, url)
                guard !Task.isCancelled, let self, searchIdentity == document else { return }
                switch answer {
                case .silent: signInReturn = .unanswered
                case .accepted(let next?) where open != nil: open?(next)
                case .accepted: signInReturn = .delivered
                }
            }
        }
    #endif

    /// Changes when a browser action or selection invalidates an in-flight app return.
    @ObservationIgnored private(set) var externalCallbackRevision = 0

    /// Invalidates a consent already being processed without affecting an ordinary site request.
    func invalidateExternalCallback() { externalCallbackRevision &+= 1 }

    /// In-memory metadata supplied by the owning tab and retained while asleep.
    @ObservationIgnored var decoration = PageDecoration()
    /// Opens one verified child link only while this page remains selected.
    @ObservationIgnored var openClickedTab: ((WebAddress) -> Bool)?
    /// Enqueues a checked link in a dormant child without taking focus.
    @ObservationIgnored var openBackgroundTab: ((WebAddress) -> Bool)?
    /// Native document-bound actions from one fresh, trusted context click.
    struct ContextActions {
        /// Open an HTTPS link in a new tab.
        var open: (() -> Void)?
        /// Save the clicked image through this space’s downloads.
        var image: (() -> Void)?
        /// Save the linked file without visiting the target.
        var link: (() -> Void)?
    }

    /// Consumes the most recent trusted click once.
    @ObservationIgnored var takeLinkAction: (() -> ContextActions?)?
    /// A checked link and its normalized source point for an in-window preview.
    var peek: PreviewLink?
    /// Whether the document must stay within an isolated preview surface.
    var previewOnly = false
    /// Whether a native preview may take focus without obscuring another decision.
    var canPreview: Bool {
        !passive && !previewOnly && !paired && !isLoading && !failed && failure == nil && !showingScripts
            && !video.presenting && exitWebsite == nil && selection == nil && panels.question == nil
            && panels.popup == nil
    }
    /// Whether this visible document is the inactive side of a split.
    var passive = false
    /// Whether full-screen presentation must wait for the pair to separate.
    var paired = false
    /// Receives normalized inward progress and a release flag from the active document.
    @ObservationIgnored var onOverview: ((CGFloat, Bool) -> Void)?
    #if os(macOS)
        /// Two fingers that pull the page down to load it again.
        let pull = PagePull()
    #endif

    /// Creates a page where a single native interaction owns Escape.
    init() {
        #if os(macOS)
            login.attach(self)
            passkeys.attach(self)
        #endif
        #if !PLUME_STORE
            playback.attach(self)
        #endif
        panels.didPresent = { [weak self] in
            guard let self else { return }
            exitWebsite?()
            cancelSelection()
            devices?.cancel(self)
            video.end()
        }
        #if os(macOS)
            video.didPresent = { [weak self] in
                guard let self else { return }
                devices?.cancel(self)
                dismissPanels()
            }
        #endif
    }

    /// Whether a permission decision can take keyboard focus on this page.
    var canAnswerDevice: Bool { undisturbed && canAnswer() }

    /// Whether no other question, panel or presentation of this page is waiting for the person.
    var undisturbed: Bool {
        !previewOnly && !passive && exitWebsite == nil && panels.question == nil && panels.popup == nil
            && !video.presenting && failure == nil && selection == nil
    }

    #if os(macOS)
        /// Creates a notice from the committed host, transport evidence and exit action.
        @ObservationIgnored var makeFullScreenNotice: ((String, Bool, @escaping () -> Void) -> NSView)?
    #endif
    /// Leaves the current website presentation without handing input to the document.
    @ObservationIgnored var exitWebsite: (() -> Void)?

    /// Returns the top page's ASCII authority when its committed address matches the visible page.
    ///
    /// - Parameter url: The web view’s current address.
    /// - Returns: The host and explicit port, or nil if another document or native interaction may be present.
    func fullScreenSite(at url: URL?) -> String? {
        guard !previewOnly, !paired, !passive, case .web(let address, _) = location, address.url == url,
            address.url.scheme?.lowercased() == "https",
            !isLoading, failure == nil, !video.presenting, selection == nil, panels.question == nil,
            panels.popup == nil, granted.isEmpty, !camera, !microphone, locationSite == nil
        else { return nil }
        return address.authority
    }

    /// Receives completed HTTPS visits only when the app installed an ordinary recorder.
    @ObservationIgnored var onVisit: ((WebAddress, String?) -> Void)?
    /// The first load is an explicit new tab request instead of a restored destination.
    @ObservationIgnored var recordInitialVisit = false

    /// Per-space or private window script rules installed by the app before opening a page.
    var scripts: ScriptPolicy?
    /// Whether the site controls are expanded.
    var showingScripts = false
    /// Whether the committed document loaded with content scripts enabled.
    var runningScripts = false
    /// Whether the current page received an autoplay exception.
    var runningAutoplay = false
    /// Whether WebKit rejected the most recent playback exception.
    var autoplayUnavailable = false
    #if DEBUG
        /// Allows site controls on a simulated offline response without granting device trust.
        var simulatedScripts = false
    #endif

    /// Whether a replacement main document is awaiting commit and fresh transport evidence.
    var awaitingSiteCommit = false {
        didSet {
            if awaitingSiteCommit { showingScripts = false }
        }
    }

    /// The current authority eligible for read-only inspection, including while resources load.
    var siteDetailsSite: String? {
        guard scripts != nil, !awaitingSiteCommit, !failed, failure == nil, !video.presenting else { return nil }
        return scriptSite ?? secureSite
    }

    /// The committed authority eligible for a site script setting.
    var scriptSite: String? {
        guard scripts != nil, !awaitingSiteCommit, !isLoading, !failed, failure == nil, !video.presenting else {
            return nil
        }
        #if DEBUG
            if simulatedScripts, case .web(let address, _) = location {
                return DeviceRequest.authority(address)
            }
        #endif
        return secureSite
    }

    /// The current window’s receiver for user-initiated downloads.
    @ObservationIgnored weak var downloads: (any TransferReceiver)?

    @ObservationIgnored private var downloadQuestion: UUID?
    /// When this tab saved files of trusted sites without a question, since the last one.
    ///
    /// Loading the page again doesn’t clear it, or a site could go on without end.
    @ObservationIgnored private var unasked: [ContinuousClock.Instant] = []
    /// A tab that saves this many files by itself within the time below has to ask again.
    private static let unaskedLimit = 10
    private static let unaskedTime = Duration.seconds(600)
    /// The clock for that limit, which tests replace.
    @ObservationIgnored var now: () -> ContinuousClock.Instant = { .now }

    /// Asks before accepting a generated file without a browser-confirmed click.
    ///
    /// A site that the person trusts saves ordinary files without a question. Apps, installers, scripts and files of an
    /// unknown kind always ask, and that answer is never remembered.
    ///
    /// - Parameters:
    ///   - name: The file name the site suggests.
    ///   - mime: The type the site claims.
    /// - Returns: True only for this presentation on the same verified document and space.
    func confirmGeneratedDownload(name: String? = nil, mime: String? = nil) async -> Bool {
        guard let site = secureSite, let owner = downloads else { return false }
        let trust = DownloadPolicy.needsQuestion(name, mime: mime) ? nil : scripts?.downloads
        let document = searchIdentity
        func eligible() -> Bool {
            !Task.isCancelled && canAnswerDevice && !awaitingSiteCommit && !failed
                && finishAuthentication == nil && !proxyDecision.isFailClosed
                && downloads === owner && secureSite == site && searchIdentity == document
                && !showingScripts && !showingAlerts
        }
        guard eligible() else { return false }
        if let trust {
            await trust.prepare()
            guard eligible() else { return false }
            let time = now()
            unasked.removeAll { time - $0 >= Self.unaskedTime }
            if trust.allows(site), unasked.count < Self.unaskedLimit {
                unasked.append(time)
                return true
            }
        }
        let remembers = trust.map { $0.ready && ($0.allows(site) || !$0.full) } ?? false
        let request = UUID()
        downloadQuestion = request
        defer { if downloadQuestion == request { downloadQuestion = nil } }
        let answer: String? = await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                panels.ask(site: site, kind: .generatedDownload(remembers: remembers), message: "") {
                    reply.resume(returning: $0)
                }
            }
        } onCancel: { [weak self] in
            Task { @MainActor in
                guard let self, self.downloadQuestion == request,
                    let question = self.panels.question, case .generatedDownload = question.kind
                else { return }
                self.panels.finish(question, value: nil)
            }
        }
        guard let answer, eligible() else { return false }
        unasked = []
        if remembers, answer == PageQuestion.always { trust?.set(site, allow: true) }
        return true
    }

    #if os(macOS)
        /// A file picker supplied only when sandbox access is enabled.
        @ObservationIgnored var pickFiles: ((NSWindow, String, Bool) async -> [URL]?)?
        /// Ends each scope provided by the system picker, including stale selections.
        @ObservationIgnored var releaseFile: (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }
    #endif
    @ObservationIgnored private var selection: Task<Void, Never>?

    #if os(macOS)
        /// Asks the installed picker for files and drops any answer after a page change.
        ///
        /// - Parameters:
        ///   - window: The presenting window.
        ///   - site: The trusted main frame.
        ///   - multiple: Whether the control accepts more than one file.
        ///   - deliver: Receives the selected files while access is active, or nil if cancelled or no longer trusted.
        func selectFiles(in window: NSWindow, site: String, multiple: Bool, deliver: @escaping ([URL]?) -> Void) {
            guard let pickFiles, secureSite == site, canAnswerDevice, window.attachedSheet == nil else {
                deliver(nil)
                return
            }
            selection = Task { [weak self, weak window, releaseFile] in
                guard !Task.isCancelled, let window, self?.secureSite == site, self?.canAnswer() == true else {
                    if !Task.isCancelled { self?.selection = nil }
                    deliver(nil)
                    return
                }
                let files = await pickFiles(window, site, multiple)
                defer { files?.forEach(releaseFile) }
                guard !Task.isCancelled, let self else {
                    deliver(nil)
                    return
                }
                selection = nil
                guard secureSite == site, canAnswerDevice, let files, !files.isEmpty,
                    multiple || files.count == 1, files.allSatisfy(\.isFileURL)
                else {
                    deliver(nil)
                    return
                }
                deliver(files)
            }
            devices?.cancel(self)
        }
    #endif

    /// Invalidates the current reply and asks the system to close its picker.
    func cancelSelection() {
        selection?.cancel()
        selection = nil
    }

    /// Discards any pending file selection when the document or visible tab changes.
    func dismissPanels() {
        invalidateExternalCallback()
        #if os(macOS)
            login.hide()
        #endif
        showingAlerts = false
        peek = nil
        exitWebsite?()
        cancelSelection()
        panels.cancel()
    }

    /// Native controls bound to this page.
    let panels = PagePanels()
    #if os(macOS)
        /// Suggestions for the page's login fields, and the offer to save a login.
        let login = PageLogin()
        /// Passkeys the page asks for.
        let passkeys = PagePasskeys()
    #endif
    #if !PLUME_STORE
        /// Protected playback that Chromium refused, and the offer to try WebKit.
        let playback = PagePlayback()
    #endif
    /// The question presenter while this page is selected.
    @ObservationIgnored weak var devices: (any DeviceDelegate)? {
        didSet { if devices != nil, devices !== oldValue { onPresenter?() } }
    }
    /// Learns that questions can be shown here, for a request that arrived earlier.
    @ObservationIgnored var onPresenter: (() -> Void)?
    /// Checks whether the original view still has focus and trust.
    @ObservationIgnored var canAnswer: () -> Bool = { false }
    /// Stops current streams through the owning engine.
    @ObservationIgnored var stopCapture: (() -> Void)?
    /// The trusted site with location access in this document, even if macOS later denies it.
    private(set) var locationSite: String?
    /// Stops the position and tells the page, which stays open.
    ///
    /// A site may need the location only to sign in, so losing it never costs the person their session.
    @ObservationIgnored var stopLocation: (() -> Void)?

    /// Ends an existing location grant without closing the page.
    func revokeLocation() {
        guard locationSite != nil else { return }
        locationSite = nil
        stopLocation?()
    }

    /// Withdraws an earlier document's access, which a new document must never inherit.
    func forgetLocation() { locationSite = nil }

    /// Forgets document-only access after a different document replaces this one.
    func replacedDocument() {
        devices?.cancel(self)
        systemDenial = nil
        endAlerts()
        showingAlerts = false
        alertsDenied = false
        #if os(macOS)
            login.committed()
            passkeys.forget()
        #endif
        #if !PLUME_STORE
            playback.forget()
        #endif
        searchIdentity = UUID()
        #if os(macOS)
            signInReturn = nil
        #endif
        peek = nil
        locationSite = nil
    }

    /// The last device the system withheld on the current document, for a native recovery notice.
    private(set) var systemDenial: DeviceRequest.Resource? {
        didSet { if systemDenial != nil { systemDenials += 1 } }
    }

    /// How often the system withheld a device, so asking again for the same one is news too.
    private(set) var systemDenials = 0

    /// Notes that macOS withholds the location that the person just allowed for this site.
    func refusedLocation() { systemDenial = .location }

    #if DEBUG
        /// Test-only substitute for macOS consent.
        ///
        /// Never open a system prompt from a simulated page.
        @ObservationIgnored var fixtureHardwareAccess: ((AVMediaType) -> Bool)? = PageNavigation.blocked

        /// An interface test refuses like the system: -uitest-blocked <microphone or camera>.
        private static var blocked: ((AVMediaType) -> Bool)? {
            switch UserDefaults.standard.string(forKey: "uitest-blocked") {
            case "microphone": { $0 != .audio }
            case "camera": { $0 != .video }
            default: nil
            }
        }
    #endif

    /// Rejects an impossible combined request before it consumes either site's device choice.
    ///
    /// A separate microphone-only request can then proceed even when macOS blocks video.
    /// - Returns: Whether both devices can still be requested. Never prompts for system access.
    func canRequestBothDevices() -> Bool {
        #if DEBUG
            if fixtureHardwareAccess != nil { return true }
        #endif
        for type: AVMediaType in [.audio, .video] {
            let consent = AVCaptureDevice.authorizationStatus(for: type)
            if consent == .denied || consent == .restricted {
                systemDenial = type == .audio ? .microphone : .camera
                return false
            }
        }
        return true
    }

    /// Requests only the hardware the person already approved for this exact document.
    /// - Parameters:
    ///   - request: A site-approved device request. Screen sharing uses the system picker separately.
    ///   - access: The system authorization check, replaceable by a hardware-free fixture.
    /// - Returns: False after denial, navigation, focus loss or detachment.
    func authorizeHardware(
        _ request: DeviceRequest,
        access: (AVMediaType) async -> Bool = { type in
            switch AVCaptureDevice.authorizationStatus(for: type) {
            case .authorized: true
            case .notDetermined: await AVCaptureDevice.requestAccess(for: type)
            default: false
            }
        }
    ) async -> Bool {
        let document = searchIdentity
        let presenter = devices
        func current() -> Bool {
            !Task.isCancelled && presenter != nil && devices === presenter && document == searchIdentity
                && secureSite == request.site && canAnswerDevice && !awaitingSiteCommit
        }
        guard current() else { return false }
        if request.resource == .screen { return true }
        systemDenial = nil
        for capability in request.capabilities {
            let type: AVMediaType
            switch capability.resource {
            case .microphone: type = .audio
            case .camera: type = .video
            default: return false
            }
            let granted: Bool
            #if DEBUG
                if let fixtureHardwareAccess {
                    granted = fixtureHardwareAccess(type)
                } else {
                    granted = await access(type)
                }
            #else
                granted = await access(type)
            #endif
            // The system prompt belongs to another process and takes the focus until it closes, also after a refusal.
            if !canAnswerDevice { await focusReturn(document) }
            guard current() else { return false }
            guard granted else {
                systemDenial = capability.resource
                return false
            }
        }
        return true
    }

    /// Waits briefly for the window to become key again after a macOS permission prompt.
    ///
    /// The caller checks the page again, so returning early never grants anything.
    private func focusReturn(_ document: UUID) async {
        let changes = NotificationCenter.default.notifications(named: FrontWindow.changed)
        let focused = Task { [weak self] in
            guard self?.canAnswerDevice == false else { return }
            for await _ in changes.map({ _ in }) {
                guard let self, document == searchIdentity, !canAnswerDevice else { return }
            }
        }
        let limit = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            focused.cancel()
        }
        await focused.value
        limit.cancel()
    }

    private var granted = Set<DeviceRequest.Resource>()

    /// Registers the call with its tab, so it can continue in the background and end from the sidebar.
    @ObservationIgnored var reserveCall: (() -> Bool)?

    /// Releases the calling WebKit document, including any system-managed presentation.
    @ObservationIgnored var endCallDocument: (() -> Void)?
    @ObservationIgnored private var sawWebKitCapture = false
    /// Devices approved during a call that WebKit hasn't started yet.
    @ObservationIgnored private var starting: Set<DeviceRequest.Resource> = []
    @ObservationIgnored private var ending: Task<Void, Never>?

    /// Whether the main document can keep approved capture across tab switches.
    private(set) var hasCall = false

    /// Whether the person put this call’s floating controls away.
    ///
    /// The call goes on and can still be ended elsewhere. A new device or a new call shows the controls again.
    var hidesCall = false

    /// Ends the capturing document when leaving its space, even from another tab.
    func endCall() {
        guard hasCall else { return }
        if let endCallDocument { endCallDocument() } else { revoke() }
    }

    /// Whether WebKit holds back the call’s microphone, for example while another page starts to share the screen.
    var microphonePaused = false

    /// Whether WebKit holds back the call’s camera.
    var cameraPaused = false

    /// Turns a paused device on again after the person asks for it.
    @ObservationIgnored var resumeCapture: ((DeviceRequest.Resource) -> Void)?

    /// Whether the document has camera access, including while waiting for macOS.
    var cameraAccess: Bool { granted.contains(.camera) }

    /// Whether the document has microphone access, including while waiting for macOS.
    var microphoneAccess: Bool { granted.contains(.microphone) }

    /// Whether desktop video was approved during this call.
    var screenAccess: Bool { granted.contains(.screen) }

    /// Reserves capture for the current document before replying to the engine.
    ///
    /// - Parameter request: A foreground permission just approved for this document.
    /// - Returns: False for a stale page, a private window or a tab that is no longer selected.
    func beginCall(_ request: DeviceRequest) -> Bool {
        guard request.resource != .location, !request.embedded,
            request.resource != .screen || sharesScreen,
            granted.isEmpty || hasCall, secureSite == request.site, reserveCall?() == true
        else { return false }
        hasCall = true
        hidesCall = false
        authorize(request)
        return true
    }

    #if !PLUME_STORE
        /// Updates CEF's aggregate capture state and retires access when all tracks end.
        ///
        /// - Parameters:
        ///   - video: Any camera or screen track.
        ///   - audio: Any microphone track.
        func chromiumCapture(video: Bool, audio: Bool) {
            guard (!video || screenAccess || granted.contains(.camera)), !audio || granted.contains(.microphone) else {
                stopCapture?()
                return
            }
            // A combined video bit cannot establish that the camera is running during a presentation.
            camera = video && !screenAccess
            microphone = audio
            if !video && !audio { clearMedia() }
        }
    #endif

    /// Records the capabilities allowed for the live document before WebKit starts capture.
    ///
    /// - Parameter request: The validated request receiving a grant.
    func authorize(_ request: DeviceRequest) {
        guard secureSite == request.site else { return }
        if request.resource == .location {
            if !request.embedded { locationSite = request.site }
            return
        }
        let resources = request.capabilities.map(\.resource)
        granted.formUnion(resources)
        if sawWebKitCapture { starting = Set(resources) }
    }

    private func clearMedia() {
        granted.removeAll()
        sawWebKitCapture = false
        starting = []
        ending?.cancel()
        ending = nil
        hasCall = false
        hidesCall = false
        microphonePaused = false
        cameraPaused = false
    }

    /// Ends even a pending grant, including streams waiting for macOS permission.
    func revoke() {
        guard !granted.isEmpty || camera || microphone else { return }
        clearMedia()
        stopCapture?()
    }

    /// Stops streams that arrive after a revocation or page change, and ends the call with its last device.
    ///
    /// A site that changes devices can stop the old one just before the approved one starts. The call then waits for it,
    /// for five seconds at most.
    ///
    /// - Parameters:
    ///   - video: Whether WebKit reports video capture, including muted video.
    ///   - audio: Whether WebKit reports audio capture, including muted audio.
    func checkCapture(video: Bool, audio: Bool) {
        if (video && !granted.contains(.camera)) || (audio && !granted.contains(.microphone)) {
            stopCapture?()
        } else if hasCall {
            // Other KVO changes can arrive while macOS still has a pending permission prompt.
            if video { starting.remove(.camera) }
            if audio { starting.remove(.microphone) }
            if video || audio {
                sawWebKitCapture = true
                ending?.cancel()
                ending = nil
            } else if sawWebKitCapture, starting.isEmpty {
                clearMedia()
            } else if sawWebKitCapture, ending == nil {
                ending = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                    self?.clearMedia()
                }
            }
        }
    }

    /// Whether an active device or location grant needs a visible indicator.
    var showsDeviceAccess: Bool { hasCall || camera || microphone || locationSite != nil }

    /// Counts the permission icons beside Back, which share a narrow row with extension buttons.
    ///
    /// - Parameter remembered: Whether this site has a saved device choice in the current space.
    /// - Returns: Zero while the row shows none, such as during a call, which has its own controls.
    func permissionIcons(remembered: Bool) -> Int {
        guard scriptSite != nil, !hasCall else { return 0 }
        let active = [camera, microphone, locationSite != nil].count { $0 }
        return active == 0 && remembered ? 1 : active
    }

    /// Whether WebKit reports active video capture.
    var camera = false
    /// Whether WebKit reports active audio capture.
    var microphone = false
    /// The current trusted HTTPS authority, or nil without transport evidence.
    var secureSite: String? { Self.site(location) }

    private static func site(_ location: PageLocation) -> String? {
        guard case .web(let address, true) = location, address.url.scheme?.lowercased() == "https" else { return nil }
        return DeviceRequest.authority(address)
    }

    /// The committed location, unchanged by provisional requests.
    var location = PageLocation.empty {
        didSet {
            if oldValue != location {
                if case .web = oldValue, case .web = location { isReopened = false }
                if hasCall, case .web(let oldAddress, true) = oldValue,
                    secureSite != DeviceRequest.authority(oldAddress)
                {
                    revoke()
                }
                if video.floatingSite != nil { video.end() }
                endAlerts()
                showingAlerts = false
                dismissPanels()
                // A script can change the address without leaving the document. The engines cancel a
                // question themselves when another document replaces this one.
                if secureSite == nil || Self.site(oldValue) != secureSite { devices?.cancel(self) }
                if let locationSite, secureSite != locationSite { revokeLocation() }
                if secureSite == nil && !granted.isEmpty { revoke() }
                onLocation?(location)
            }
        }
    }

    /// Reveals a verified first document while subresources are still loading.
    @ObservationIgnored var onFirstPresentation: (() -> Void)?

    /// Receives committed location changes while the tab is live.
    @ObservationIgnored var onLocation: ((PageLocation) -> Void)?

    /// Whether the back command is available.
    var canGoBack = false

    /// Whether the forward command is available.
    var canGoForward = false

    /// Captures a print action bound to this particular document and key window.
    @ObservationIgnored var output: ((PlatformWindow) -> ((URL?) async -> Bool)?)?

    /// Receives a website's own request to print this document, already limited by the engine.
    @ObservationIgnored var onPrintRequest: (() -> Void)?

    /// Whether the native notification choice is open for this page.
    var showingAlerts = false
    /// Whether this document has an active unread observer.
    var alertsActive = false
    /// Whether the last attempt failed.
    var alertsDenied = false
    /// A pending or active document-scoped grant.
    var alertToken: UUID?
    /// Installs an isolated observer on the current, trusted view.
    @ObservationIgnored var installSignals: ((String, @escaping () -> Void) async -> Bool)?
    /// Removes the document's native message handler.
    @ObservationIgnored var cancelSignals: (() -> Void)?
    /// Removes all pending OS requests for this document.
    @ObservationIgnored var stopAlerts: (() -> Void)?

    /// Whether the current trusted page can receive an explicit grant.
    var canStartAlerts: Bool {
        alertToken == nil && canAnswerDevice && !isLoading && secureSite != nil && runningScripts
            && finishAuthentication == nil && installSignals != nil
    }

    /// Invalidates a pending request or a live channel before the page changes.
    func endAlerts() {
        alertToken = nil
        alertsActive = false
        cancelSignals?()
        cancelSignals = nil
        stopAlerts?()
        stopAlerts = nil
    }

    /// The identity used to reject a stale search selection after a navigation.
    private(set) var searchIdentity = UUID()
    /// A bounded, isolated membership query that returns no page text.
    @ObservationIgnored var containsText: ((String) async -> Bool)?

    /// The engine’s transient in-page search, cleared when the page closes.
    @ObservationIgnored var find: ((String, Bool, @escaping (Bool) -> Void) -> Void)?
    /// The engine drawing this page, fixed for the life of the page.
    var engine = EngineKind.webKit
    /// Whether this page may share the screen, which only Chromium offers.
    private var sharesScreen: Bool {
        #if PLUME_STORE
            false
        #else
            engine == .chromium
        #endif
    }
    #if !PLUME_STORE
        /// Only a completed Google lookup for this Chromium document suppresses the unavailable status.
        var threatChecked = false
        /// Page-scoped lookup information with no key, URL or service error body.
        var threatFailure = ThreatLookup.Failure.pending
        /// A lookup is running for this document.
        var checkingThreat = false
        /// An automatic history check keeps the sidebar stable until it has a result.
        var automaticThreatCheck = false
        /// Check an existing page when protection becomes available.
        @ObservationIgnored var resumeThreatCheck: (() -> Void)?
        /// Retry without resubmitting the page or interrupting a call.
        @ObservationIgnored var retryThreatCheck: (() -> Void)?
        /// Empties what the shown website stored in the Chromium profile that rendered this tab.
        @ObservationIgnored var clearChromiumSite: ((WebAddress) async -> Bool)?
        /// The owning space's engine rules, absent outside ordinary and private browsing.
        var engines: EngineChoice? { privacyStore?.engines }

        /// Resolves a space change made during this load only when the same tab explicitly reloads.
        @ObservationIgnored var engineOnReload: (() -> EngineChoice?)?
    #endif

    /// The current page scale expressed as a percentage.
    var zoom = 100
    /// Changes the current page scale by one step, or resets it for zero.
    @ObservationIgnored var changeZoom: ((Int) -> Void)?

    /// The fraction loaded, or nil when idle.
    var progress: Double? {
        didSet {
            #if !PLUME_STORE
                if progress != nil, !isLoading { engineOnReload = nil }
            #endif
            isLoading = progress != nil
        }
    }

    /// Whether to show Stop, observed separately from each progress update.
    private(set) var isLoading = false

    /// Native video controls for this page.
    let video = VideoPresentation()

    /// Reads only the current document’s evaluated certificate on demand.
    @ObservationIgnored var certificate: (() -> ConnectionInfo?)?
    /// Removes recorded visits for a verified authority from the owning space.
    @ObservationIgnored var forgetVisits: ((String) async throws -> Void)?
    /// The system's reason for declining a connection, without remote diagnostic text.
    var connectionFailure: ConnectionFailure?
    /// The native failure surface, separate from an invalid input warning.
    var failure: PageFailure? {
        didSet {
            routerReview = nil
            httpOffer = nil
            missingSite = nil
            missingHTTPS = false
            stop = nil
        }
    }
    /// What is known about the page behind ``PageFailure/terminated``.
    ///
    /// Every new failure clears it.
    var stop: PageStop?
    /// Whether the person opened this page again after it stopped, until they go somewhere else.
    @ObservationIgnored var isReopened = false
    /// The start page of the website behind ``PageFailure/notFound``.
    ///
    /// Every new failure clears it.
    var missingSite: WebAddress?
    /// Whether a public site asked for over HTTP refused HTTPS or never answered it.
    ///
    /// Every new failure clears it.
    var missingHTTPS = false
    /// An optional separate review, never a certificate exception.
    ///
    /// It opens by itself only when the space has an exception for this host and port.
    private(set) var routerReview: HTTPDestination?

    /// Offers a review only while the failed, directly typed destination still owns the page.
    ///
    /// - Parameters:
    ///   - visit: The private root from the initial submission.
    ///   - failed: The engine’s actual failing address.
    func offerRouterReview(_ visit: HTTPDestination?, failed: URL?) {
        guard failure == .certificate || failure == .unreachable, let visit, visit.isRouter, let failed,
            HTTPDestination.same(HTTPDestination.requested(failed), visit.secure), !passive, !previewOnly,
            finishAuthentication == nil, externalCallback == nil, replacePage != nil
        else { return }
        routerReview = visit
    }

    /// The authorized destination while its matching warning is visible.
    var currentHTTPVisit: HTTPDestination? {
        guard let httpOffer else { return nil }
        if let routerReview { return routerReview == httpOffer ? httpOffer : nil }
        guard failure == .unreachable else { return nil }
        return httpOffer
    }

    /// The exact failed upgrade currently offered by native recovery controls.
    var httpOffer: HTTPDestination?
    /// A local tab’s ephemeral session with no cookies inherited from an ordinary space.
    @ObservationIgnored var localSession: LocalHTTPSession?

    /// Shows the question about an unencrypted visit again, or nothing when this page has none.
    ///
    /// The answer can come late, so the same failed page must still be waiting for it.
    var askAgainAboutHTTP: (() -> Void)? {
        guard let review = routerReview else { return nil }
        return { [weak self] in
            guard let self, routerReview == review, !passive, !previewOnly, !isLoading, finishAuthentication == nil,
                externalCallback == nil
            else { return }
            httpOffer = review
        }
    }

    /// Opens the reviewed HTTP visit without another question if this space has an exception for its host and port.
    func openSavedHTTPVisit() async {
        guard let review = routerReview, let list = httpExceptions else { return }
        await list.prepare()
        // Loading the list takes time, so check again that the same failed page is still waiting.
        guard !Task.isCancelled, list.allows(review.site), httpExceptions === list, routerReview == review,
            !passive, !previewOnly, !isLoading, finishAuthentication == nil, externalCallback == nil,
            let target = WebAddress(review.plain)
        else { return }
        // The tab only accepts the visit this page offers. If it still refuses, the ordinary warning stays.
        httpOffer = review
        replacePage?(PageRestoration(address: target, httpVisit: review, engine: .webKit))
    }

    /// Checks whether a new HTTP decision can keep the active local session.
    ///
    /// - Parameter visit: A candidate already checked for an exact literal host and port.
    /// - Returns: True only for a live HTTP document on the same private device.
    func sharesLocalSession(with visit: HTTPDestination) -> Bool {
        guard let localSession, localSession.matches(visit), case .web(let source, false) = location,
            source.url.scheme == "http", source.url.host() == visit.plain.host(),
            !passive, !previewOnly, !isLoading, finishAuthentication == nil, externalCallback == nil
        else { return false }
        return true
    }

    /// Ordinary local exceptions, absent from private and authentication windows.
    @ObservationIgnored var httpExceptions: HTTPExceptions?
    /// Replaces the selected document with a one-use, isolated HTTP visit or a fresh secure request.
    @ObservationIgnored var replacePage: ((PageRestoration) -> Void)?
    /// Replaces this tab’s page after its route changed.
    ///
    /// Returns false when no tab can open it again.
    @ObservationIgnored var reopen: ((PageRestoration) -> Bool)?
    /// Replaces the engine only for a validated address submitted through native browser controls.
    @ObservationIgnored var routeSubmission: ((WebAddress) -> Bool)?
    /// A checked destination safe to retry as a GET.
    #if PLUME_STORE
        var retryAddress: WebAddress?
    #else
        var retryAddress: WebAddress? {
            didSet { recoveryRevision = nil }
        }
    #endif

    #if !PLUME_STORE
        private var recoveryRevision: UInt64?

        /// Arms automatic retry only for an unsent secure GET stopped by endpoint preflight.
        func armProxyRecovery() {
            guard failure == .proxyBlocked, case .blocked(.proxyUnreachable) = proxyDecision,
                retryAddress?.url.scheme?.lowercased() == "https", finishAuthentication == nil, !previewOnly
            else { return }
            recoveryRevision = proxyController?.revision
        }

        /// The same forced endpoint while its policy and blocked request are still current.
        var recoveryEndpoint: UUID? {
            guard let recoveryRevision, let controller = proxyController, controller.revision == recoveryRevision,
                !passive, !previewOnly, finishAuthentication == nil, failure == .proxyBlocked,
                case .blocked(.proxyUnreachable(let expected)) = proxyDecision, let retryAddress,
                let endpoint = controller.decision(for: retryAddress.url, spaceID: proxySpaceID).forcedEndpoint,
                endpoint.displayAddress == expected
            else { return nil }
            return endpoint.id
        }

        /// Consumes one successful endpoint signal.
        ///
        /// The engine still verifies the route on retry.
        ///
        /// - Returns: True if the foreground page may start a fresh request.
        func takeProxyRetry() -> Bool {
            guard let id = recoveryEndpoint, case .reachable = proxyController?.probeStates[id] else { return false }
            recoveryRevision = nil
            return true
        }
    #endif

    /// Whether the latest requested navigation could not complete.
    var failed = false

    /// Clears evidence, history controls and loading state on close.
    func reset() {
        systemDenial = nil
        #if !PLUME_STORE
            threatChecked = false
            checkingThreat = false
            threatFailure = .pending
            automaticThreatCheck = false
            resumeThreatCheck = nil
            retryThreatCheck = nil
        #endif
        endAlerts()
        showingAlerts = false
        alertsDenied = false
        installSignals = nil
        #if os(macOS)
            login.close()
            passkeys.forget()
        #endif
        #if !PLUME_STORE
            playback.forget()
        #endif
        searchIdentity = UUID()
        peek = nil
        onOverview = nil
        certificate = nil
        connectionFailure = nil
        forgetVisits = nil
        output = nil
        find = nil
        tabPicture = nil
        containsText = nil
        #if !PLUME_STORE
            engineOnReload = nil
        #endif
        changeZoom = nil
        zoom = 100
        onVisit = nil
        recordInitialVisit = false
        locationSite = nil
        stopLocation = nil
        onPresenter = nil
        video.end()
        dismissPanels()
        panels.permit(nil)
        devices?.cancel(self)
        revoke()
        stopCapture = nil
        endCallDocument = nil
        resumeCapture = nil
        takeLinkAction = nil
        canAnswer = { false }
        camera = false
        microphone = false
        showingScripts = false
        runningScripts = false
        runningAutoplay = false
        autoplayUnavailable = false
        location = .empty
        canGoBack = false
        canGoForward = false
        progress = nil
        awaitingSiteCommit = false
        failed = false
        failure = nil
        localSession = nil
        proxyDecision = .direct
        httpOffer = nil
        externalCallback = nil
        #if os(macOS)
            loopback = nil
            delivery?.cancel()
            delivery = nil
        #endif
        retryAddress = nil
    }
}
