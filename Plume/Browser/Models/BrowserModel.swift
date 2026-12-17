import AppKit
import Observation

/// Owns the lifetime and visibility of the page in one tab.
@Observable final class BrowserModel {
    /// What the page area should display.
    enum Phase {
        /// The window background while WebKit prepares the first document.
        case loading
        /// The finished document.
        case ready
        /// A native message if the document could not be shown.
        case failed
    }

    /// Unsubmitted input kept in memory while the address bar is temporarily hidden.
    var draft = ""

    /// The current presentation of the page.
    private(set) var phase = Phase.loading
    /// The last picture of this tab during wake, removed at completion or timeout.
    var picture: NSImage? {
        guard let snapshot else { return nil }
        switch navigation.location {
        case .empty: return snapshot
        case .local: return source == nil ? snapshot : nil
        case .web(let address, _): return source == address ? snapshot : nil
        }
    }
    private var snapshot: NSImage?
    private let source: WebAddress?
    private let engine: any PageEngine
    @ObservationIgnored private weak var borrowedView: NSView?

    /// Creates an unopened page area.
    ///
    /// - Parameters:
    ///   - engine: The page owned by this tab.
    ///   - restoration: The destination and picture captured before sleeping.
    init(engine: any PageEngine, restoration: PageRestoration? = nil) {
        snapshot = restoration?.picture
        source = restoration?.address
        self.engine = engine
    }

    /// Returns the native view to borrow for the lifetime of this page.
    ///
    /// - Returns: The page view, created only when first displayed.
    func open() -> NSView {
        let view = engine.open { [weak self] success in
            self?.snapshot = nil
            self?.phase = success ? .ready : .failed
        }
        borrowedView = view
        return view
    }

    /// Checks whether a browser warning can be presented in this window.
    ///
    /// - Parameter content: The current key window's content view.
    /// - Returns: Whether this page is mounted inside the supplied view.
    func isPresented(in content: NSView) -> Bool {
        borrowedView?.isDescendant(of: content) == true
    }

    /// The page's committed location and history controls.
    var navigation: PageNavigation { engine.status }

    /// Runs a native navigation command only after the first document has finished.
    ///
    /// - Parameter command: A browser control action.
    func perform(_ command: PageCommand) {
        guard phase == .ready else { return }
        engine.perform(command)
    }

    /// Repeats only the checked GET that failed, with normal trust validation.
    func retryFailure() {
        guard navigation.failure != .certificate, let address = navigation.retryAddress else { return }
        perform(.visit(address))
    }

    /// Reveals the still-committed page after an unsuccessful navigation.
    func returnToPage() {
        guard phase == .ready else { return }
        navigation.failure = nil
        navigation.retryAddress = nil
        navigation.failed = false
    }

    /// Visits a submitted address or searches for a phrase.
    ///
    /// - Parameter text: The contents of the address field on Return.
    /// - Returns: False if the page is unavailable or the text could not safely become a request.
    func submit(_ text: String) -> Bool {
        guard phase == .ready, let address = AddressInput.destination(text) else { return false }
        perform(.visit(address))
        return true
    }

    /// Drops the picture after two seconds or as soon as the visible wake is cancelled.
    func expirePicture() async {
        defer { snapshot = nil }
        guard picture != nil else { return }
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
    }

    /// Checks whether this finished page can release its web view.
    ///
    /// - Parameter allowPicture: Whether this window permits snapshots.
    /// - Returns: The transferable state, or nil if busy or unavailable.
    func prepareForSleep(allowPicture: Bool) async -> PageRestoration? {
        guard phase == .ready, draft.isEmpty else { return nil }
        return await engine.prepareForSleep(allowPicture: allowPicture)
    }

    /// Stops the page and resets the tab for its next appearance.
    func close() {
        borrowedView = nil
        draft = ""
        snapshot = nil
        engine.close()
        phase = .loading
    }
}
