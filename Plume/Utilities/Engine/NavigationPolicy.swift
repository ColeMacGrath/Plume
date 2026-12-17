import Foundation

/// The schemes and destinations a web page can open within its own view.
nonisolated enum NavigationPolicy {
    /// Checks the destination independently of page titles and script-provided values.
    ///
    /// - Parameters:
    ///   - url: The action or response destination.
    ///   - mainFrame: True for a main frame, false for an embedded frame, nil for a new window.
    ///   - allowsLocal: Whether the browser is loading its own offline document.
    /// - Returns: True only for a permitted in-view navigation.
    static func allows(_ url: URL?, mainFrame: Bool?, allowsLocal: Bool) -> Bool {
        guard let url, let mainFrame else { return false }
        if url.absoluteString == "about:blank" { return !mainFrame || allowsLocal }
        guard url.scheme?.lowercased() == "https" else { return false }
        return WebAddress(url) != nil
    }
}
