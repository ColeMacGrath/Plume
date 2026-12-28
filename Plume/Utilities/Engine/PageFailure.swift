import Foundation
import WebKit

/// A safe reason for replacing web content with browser controls.
nonisolated enum PageFailure: String, CaseIterable {
    /// The network is unavailable.
    case offline
    /// The server could not be found or reached.
    case unreachable
    /// The secure connection could not be verified.
    case certificate
    /// The page's content process ended.
    case terminated
    /// The calling document was closed to stop media capture.
    case callEnded
    /// A required proxy was unreachable or the kill switch blocked traffic locally.
    case proxyBlocked
    #if !PLUME_STORE
        /// A fresh Safe Browsing response contained a matching full hash.
        case suspectedThreat
    #endif
    /// The website answered 404 and sent nothing to show.
    case notFound
    /// The system reported another failure.
    case unavailable

    /// Classifies a navigation failure without retaining its description or URL.
    ///
    /// - Parameter error: The error from WebKit.
    /// - Returns: A display reason or nil for a cancelled navigation.
    static func reason(_ error: any Error) -> Self? {
        if (error as? WKError)?.code == .webContentProcessTerminated { return .terminated }
        switch (error as? URLError)?.code {
        case .cancelled: return nil
        case .notConnectedToInternet, .networkConnectionLost: return .offline
        case .cannotFindHost, .dnsLookupFailed, .timedOut, .cannotConnectToHost: return .unreachable
        case .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateUntrusted,
            .serverCertificateHasUnknownRoot, .secureConnectionFailed, .clientCertificateRejected,
            .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection:
            return .certificate
        default: return .unavailable
        }
    }

    /// Recognizes a server that refused a secure connection or never answered it, unlike an unknown name.
    ///
    /// - Parameter error: The failure of a load over HTTPS.
    /// - Returns: True only for a refused connection or a timeout.
    static func isUnanswered(_ error: any Error) -> Bool {
        [.cannotConnectToHost, .timedOut].contains((error as? URLError)?.code)
    }

    /// Finds the start page of a website that answered 404 without any content.
    ///
    /// A website’s own 404 page has content and always stays visible. An answer of unknown length counts as content.
    ///
    /// - Parameter response: The final answer for the main document.
    /// - Returns: The start page of the server that answered, or nil for every other answer.
    static func missingSite(_ response: URLResponse) -> WebAddress? {
        guard let http = response as? HTTPURLResponse, http.statusCode == 404, http.expectedContentLength == 0 else {
            return nil
        }
        return http.url.flatMap(start(of:))
    }

    /// Reduces an HTTPS address to the start page of its server.
    ///
    /// - Parameter url: The address that answered.
    /// - Returns: The address without its path, query and fragment, or nil for another scheme.
    static func start(of url: URL) -> WebAddress? {
        guard url.scheme?.lowercased() == "https", var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        parts.user = nil
        parts.password = nil
        parts.path = "/"
        parts.query = nil
        parts.fragment = nil
        return parts.url.flatMap(WebAddress.init)
    }
}

/// Reads the system framework version without starting a web process or polling.
nonisolated enum EngineVersion {
    private struct Information: Decodable {
        let CFBundleVersion: String
    }

    /// Reads the version on disk for comparison with the loaded framework.
    ///
    /// - Returns: True only when both version strings exist and differ.
    @concurrent static func changed() async -> Bool {
        let bundle = Bundle(for: WKWebView.self)
        guard let version = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
            let url = bundle.resourceURL?.appending(path: "Info.plist"),
            let data = try? Data(contentsOf: url)
        else { return false }
        return changed(from: version, info: data)
    }

    /// Compares a loaded build with the installed framework's property list.
    ///
    /// - Parameters:
    ///   - version: The version already in use.
    ///   - info: The framework metadata read from disk.
    /// - Returns: False for missing or malformed data.
    static func changed(from version: String, info: Data) -> Bool {
        guard !version.isEmpty, let installed = try? PropertyListDecoder().decode(Information.self, from: info),
            !installed.CFBundleVersion.isEmpty
        else { return false }
        return installed.CFBundleVersion != version
    }
}
