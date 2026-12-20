import Foundation
import WebKit

/// The main-frame, transport and interaction requirements for downloads.
enum TransferPolicy {
    /// Checks both initial URLs and redirects.
    ///
    /// - Parameter request: A network request provided by WebKit.
    /// - Returns: The checked address for an HTTPS GET only.
    static func address(_ request: URLRequest?) -> WebAddress? {
        guard let request, request.httpMethod == "GET", request.httpBody == nil,
            request.httpBodyStream == nil, let url = request.url,
            url.scheme?.lowercased() == "https"
        else { return nil }
        return WebAddress(url)
    }

    /// Checks which actions can start a download.
    ///
    /// - Parameters:
    ///   - request: The original request.
    ///   - type: The navigation action.
    ///   - main: Whether the source frame is the main frame.
    /// - Returns: The checked URL of a top-level link or nil.
    static func link(_ request: URLRequest, type: WKNavigationType, main: Bool) -> URL? {
        guard type == .linkActivated, main else { return nil }
        return address(request)?.url
    }

    /// Requires WebKit's final confirmation of the original user's action.
    ///
    /// - Parameters:
    ///   - request: The original request before any redirects.
    ///   - initiated: Whether WebKit detected user interaction.
    ///   - main: Whether the originating frame was the main frame.
    /// - Returns: A checked address or nil to refuse the transfer.
    static func accepted(_ request: URLRequest?, initiated: Bool, main: Bool) -> WebAddress? {
        guard initiated, main else { return nil }
        return address(request)
    }

    /// Routes a validated main-frame link response to a download when appropriate.
    ///
    /// - Parameters:
    ///   - response: The final WebKit response, possibly after redirects.
    ///   - main: Whether this response targets the main frame.
    ///   - displayable: Whether WebKit can present this type.
    ///   - click: The tracked link or nil for other navigation.
    /// - Returns: The policy for the navigation delegate.
    static func route(_ response: URLResponse, main: Bool, displayable: Bool, click: URL?) -> WKNavigationResponsePolicy
    {
        let http = response as? HTTPURLResponse
        let disposition = http?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased()
        if main, click != nil,
            response.mimeType == "application/pdf" || disposition?.hasPrefix("attachment") == true || !displayable
        {
            return .download
        }
        return displayable ? .allow : .cancel
    }

    /// Matches the original URL before redirects.
    ///
    /// - Parameters:
    ///   - request: The download's original request.
    ///   - click: The tracked URL or nil for a typed address.
    /// - Returns: True for the exact original GET only.
    static func matches(_ request: URLRequest?, click: URL?) -> Bool {
        guard let click else { return false }
        return address(request)?.url == click
    }
}
