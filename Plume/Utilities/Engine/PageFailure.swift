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
    /// The open document was released to end a location watch.
    case locationEnded
    /// A required proxy was unreachable or the kill switch blocked traffic locally.
    case proxyBlocked
    /// A fresh Safe Browsing response contained a matching full hash.
    case suspectedThreat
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
