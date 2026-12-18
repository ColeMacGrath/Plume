import AppKit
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

/// The properties a window can observe independently during navigation.
@Observable final class PageNavigation {
    /// In-memory metadata supplied by the owning tab and retained while asleep.
    @ObservationIgnored var decoration = PageDecoration()

    /// Creates a page where a single native interaction owns Escape.
    init() {
        panels.didPresent = { [weak self] in
            guard let self else { return }
            exitWebsite?()
            cancelSelection()
            devices?.cancel(self)
            video.end()
        }
        video.didPresent = { [weak self] in
            guard let self else { return }
            devices?.cancel(self)
            dismissPanels()
        }
    }

    /// Whether a permission decision can take keyboard focus on this page.
    var canAnswerDevice: Bool {
        exitWebsite == nil && panels.question == nil && panels.popup == nil && !video.presenting && failure == nil
            && selection == nil && canAnswer()
    }

    /// Creates a notice from the committed host, transport evidence and exit action.
    @ObservationIgnored var makeFullScreenNotice: ((String, Bool, @escaping () -> Void) -> NSView)?
    /// Leaves the current website presentation without handing input to the document.
    @ObservationIgnored var exitWebsite: (() -> Void)?

    /// Returns the top page's ASCII authority when its committed address matches the visible page.
    ///
    /// - Parameter url: The web view’s current address.
    /// - Returns: The host and explicit port, or nil if another document or native interaction may be present.
    func fullScreenSite(at url: URL?) -> String? {
        guard case .web(let address, _) = location, address.url == url, address.url.scheme?.lowercased() == "https",
            !isLoading, failure == nil, !video.presenting, selection == nil, panels.question == nil,
            panels.popup == nil, granted.isEmpty, !camera, !microphone, locationSite == nil
        else { return nil }
        return address.authority
    }

    /// Receives completed HTTPS visits only when the app installed an ordinary recorder.
    @ObservationIgnored var onVisit: ((WebAddress, String?) -> Void)?
    /// The first load is an explicit new tab request instead of a restored destination.
    @ObservationIgnored var recordInitialVisit = false

    /// Ordinary script rules installed by the app before opening a page.
    var scripts: ScriptPolicy?
    /// Whether the site controls are expanded.
    var showingScripts = false
    /// Whether the committed document loaded with content scripts enabled.
    var runningScripts = false
    #if DEBUG
        /// Allows site controls on a simulated offline response without granting device trust.
        var simulatedScripts = false
    #endif

    /// The committed authority eligible for an ordinary script setting.
    var scriptSite: String? {
        guard scripts != nil, !isLoading, failure == nil, !video.presenting else { return nil }
        #if DEBUG
            if simulatedScripts, case .web(let address, _) = location {
                return DeviceRequest.authority(address)
            }
        #endif
        return secureSite
    }

    /// The ordinary space that accepts user-initiated downloads.
    @ObservationIgnored weak var downloads: (any TransferReceiver)?
    /// A file picker supplied only when sandbox access is enabled.
    @ObservationIgnored var pickFiles: ((NSWindow, String, Bool) async -> [URL]?)?
    /// Ends each scope provided by the system picker, including stale selections.
    @ObservationIgnored var releaseFile: (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }
    @ObservationIgnored private var selection: Task<Void, Never>?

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

    /// Invalidates the current reply and asks the system to close its picker.
    func cancelSelection() {
        selection?.cancel()
        selection = nil
    }

    /// Discards any pending file selection when the document or visible tab changes.
    func dismissPanels() {
        exitWebsite?()
        cancelSelection()
        panels.cancel()
    }

    /// Native controls bound to this page.
    let panels = PagePanels()
    /// The question presenter while this page is selected.
    @ObservationIgnored weak var devices: (any DeviceDelegate)?
    /// Checks whether the original view still has focus and trust.
    @ObservationIgnored var canAnswer: () -> Bool = { false }
    /// Stops current streams through the owning engine.
    @ObservationIgnored var stopCapture: (() -> Void)?
    /// The trusted site with location access in this document, even if macOS later denies it.
    private(set) var locationSite: String?
    /// Ends the current document because WebKit has no public stop-location command.
    @ObservationIgnored var endLocationDocument: (() -> Void)?

    /// Ends an existing location grant and releases the document that could still be watching.
    func revokeLocation() {
        guard locationSite != nil else { return }
        locationSite = nil
        endLocationDocument?()
    }

    /// Forgets document-only access after a different document replaces this one.
    func replacedDocument() {
        locationSite = nil
    }

    private var granted = Set<DeviceRequest.Resource>()

    /// Records the capabilities allowed for the live document before WebKit starts capture.
    ///
    /// - Parameter request: The validated request receiving a grant.
    func authorize(_ request: DeviceRequest) {
        guard secureSite == request.site else { return }
        if request.resource == .location {
            if !request.embedded { locationSite = request.site }
            return
        }
        granted.formUnion(request.capabilities.map(\.resource))
    }

    /// Ends even a pending grant, including streams waiting for macOS permission.
    func revoke() {
        guard !granted.isEmpty || camera || microphone else { return }
        granted.removeAll()
        stopCapture?()
    }

    /// Stops streams that arrive after a revocation or page change.
    ///
    /// - Parameters:
    ///   - video: Whether WebKit reports video capture, including muted video.
    ///   - audio: Whether WebKit reports audio capture, including muted audio.
    func checkCapture(video: Bool, audio: Bool) {
        if (video && !granted.contains(.camera)) || (audio && !granted.contains(.microphone)) {
            stopCapture?()
        }
    }

    /// Whether WebKit reports active video capture.
    var camera = false
    /// Whether WebKit reports active audio capture.
    var microphone = false
    /// The current trusted HTTPS authority, or nil without transport evidence.
    var secureSite: String? {
        guard case .web(let address, true) = location, address.url.scheme?.lowercased() == "https" else { return nil }
        return DeviceRequest.authority(address)
    }

    /// The committed location, unchanged by provisional requests.
    var location = PageLocation.empty {
        didSet {
            if oldValue != location {
                dismissPanels()
                devices?.cancel(self)
                if let locationSite, secureSite != locationSite { revokeLocation() }
                if secureSite == nil && !granted.isEmpty { revoke() }
                onLocation?(location)
            }
        }
    }

    /// Receives committed location changes while the tab is live.
    @ObservationIgnored var onLocation: ((PageLocation) -> Void)?

    /// Whether the back command is available.
    var canGoBack = false

    /// Whether the forward command is available.
    var canGoForward = false

    /// The fraction loaded, or nil when idle.
    var progress: Double? {
        didSet { isLoading = progress != nil }
    }

    /// Whether to show Stop, observed separately from each progress update.
    private(set) var isLoading = false

    /// Native video controls for this page.
    let video = VideoPresentation()

    /// The native failure surface, separate from an invalid input warning.
    var failure: PageFailure?
    /// A checked destination safe to retry as a GET.
    var retryAddress: WebAddress?

    /// Whether the latest requested navigation could not complete.
    var failed = false

    /// Clears evidence, history controls and loading state on close.
    func reset() {
        onVisit = nil
        recordInitialVisit = false
        locationSite = nil
        endLocationDocument = nil
        video.end()
        dismissPanels()
        panels.permit(nil)
        devices?.cancel(self)
        revoke()
        stopCapture = nil
        canAnswer = { false }
        camera = false
        microphone = false
        showingScripts = false
        runningScripts = false
        location = .empty
        canGoBack = false
        canGoForward = false
        progress = nil
        failed = false
        failure = nil
        retryAddress = nil
    }
}
