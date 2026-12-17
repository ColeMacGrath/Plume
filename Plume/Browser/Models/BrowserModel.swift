import AppKit
import Observation

/// Owns the lifetime and visibility of the page in one window.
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

    /// The current presentation of the page.
    private(set) var phase = Phase.loading
    private let engine: any PageEngine

    /// Creates an unopened page area.
    ///
    /// - Parameter engine: The page owned by this window.
    init(engine: any PageEngine) {
        self.engine = engine
    }

    /// Returns the native view to borrow for the lifetime of this page.
    ///
    /// - Returns: The page view, created only when first displayed.
    func open() -> NSView {
        engine.open { [weak self] success in
            self?.phase = success ? .ready : .failed
        }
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

    /// Visits a submitted address or searches for a phrase.
    ///
    /// - Parameter text: The contents of the address field on Return.
    /// - Returns: False if the page is unavailable or the text could not safely become a request.
    func submit(_ text: String) -> Bool {
        guard phase == .ready, let address = AddressInput.destination(text) else { return false }
        perform(.visit(address))
        return true
    }

    /// Stops the page and resets the window for its next appearance.
    func close() {
        engine.close()
        phase = .loading
    }
}
