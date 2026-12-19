import Foundation

/// The schemes and destinations a web page can open within its own view.
nonisolated enum NavigationPolicy {
    /// Checks whether a separate tab can safely start from just the requested address.
    ///
    /// - Parameter request: The new window request supplied by WebKit.
    /// - Returns: A validated HTTPS destination for a bodyless GET, or nil for an unsafe replay.
    static func child(_ request: URLRequest) -> WebAddress? {
        guard request.httpMethod == "GET", request.httpBody == nil, request.httpBodyStream == nil,
            let url = request.url, url.scheme?.lowercased() == "https"
        else { return nil }
        return WebAddress(url)
    }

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
