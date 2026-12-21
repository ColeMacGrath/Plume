import Foundation
import WebKit

/// The main-frame, transport and interaction requirements for downloads.
enum TransferPolicy {
    /// Accept a bounded, credential-free HTTPS target from a native context menu.
    /// - Returns: The exact resource without a document-only fragment, or nil for an unsupported target.
    static func menuTarget(_ text: String?) -> WebAddress? {
        guard let text, text.utf8.count <= WebAddress.limit, text.hasPrefix("https://"),
            let url = URL(string: String(text.prefix { $0 != "#" }), encodingInvalidCharacters: false)
        else { return nil }
        return WebAddress(url)
    }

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

    /// A renderer-generated request allowed only from a verified top-level document.
    struct GeneratedRequest: Equatable {
        let url: URL
        let method: String
        let source: WebAddress
        var redirected: URL?

        /// Whether the callback represents the original request or its checked final GET.
        func matches(_ request: URLRequest?) -> Bool {
            guard let request else { return false }
            if request.url == url, request.httpMethod == method {
                return method != "GET" || (request.httpBody == nil && request.httpBodyStream == nil)
            }
            return redirected != nil && TransferPolicy.address(request)?.url == redirected
        }

        /// Tracks a validated final URL for WebKit versions that report it as the original request.
        func following(_ target: URL?) -> Self {
            guard let target, target.scheme?.lowercased() == "https", let address = WebAddress(target),
                method != "POST" || DeviceRequest.authority(address) == DeviceRequest.authority(source)
            else { return self }
            var result = self
            result.redirected = address.url == url ? nil : address.url
            return result
        }
    }

    /// Checks a generated GET, same-origin form submission or same-origin blob.
    ///
    /// Only the request identity is kept, never the form body or request headers.
    static func generated(_ request: URLRequest?, from source: WebAddress) -> GeneratedRequest? {
        guard source.url.scheme?.lowercased() == "https", let request, let url = request.url,
            let method = request.httpMethod, url.absoluteString.utf8.count <= WebAddress.limit
        else { return nil }
        if let address = address(request) {
            return GeneratedRequest(url: address.url, method: method, source: source)
        }
        if method == "POST", let address = WebAddress(url), address.url.scheme?.lowercased() == "https",
            DeviceRequest.authority(address) == DeviceRequest.authority(source)
        {
            return GeneratedRequest(url: address.url, method: method, source: source)
        }
        if method == "GET", request.httpBody == nil, request.httpBodyStream == nil,
            url.scheme?.lowercased() == "blob", let embedded = URL(string: String(url.absoluteString.dropFirst(5))),
            let address = WebAddress(embedded), address.url.scheme?.lowercased() == "https",
            DeviceRequest.authority(address) == DeviceRequest.authority(source)
        {
            return GeneratedRequest(url: url, method: method, source: source)
        }
        return nil
    }

    /// Requires an attachment or an unsupported type before converting a renderer-generated response.
    static func generatedAttachment(_ response: URLResponse, displayable: Bool) -> Bool {
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
            let url = response.url, url.scheme?.lowercased() == "https", WebAddress(url) != nil
        else { return false }
        return isAttachment(http) || !displayable
    }

    private static func isAttachment(_ response: HTTPURLResponse?) -> Bool {
        guard let header = response?.value(forHTTPHeaderField: "Content-Disposition") else { return false }
        return header.prefix(while: { $0 != ";" }).trimmingCharacters(in: .whitespaces).lowercased() == "attachment"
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
        if main, click != nil,
            response.mimeType == "application/pdf" || isAttachment(response as? HTTPURLResponse) || !displayable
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
