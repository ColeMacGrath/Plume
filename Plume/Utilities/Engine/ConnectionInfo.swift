import Foundation
import Security
import WebKit

/// Details of the current document's evaluated leaf certificate.
struct ConnectionInfo: Equatable {
    /// Certificate subject text, separate from the browser's verified site name.
    let subject: String
    /// Expiration supplied by Security when present.
    let expiry: Date?

    /// Reads a previously evaluated chain without starting another trust evaluation.
    ///
    /// - Parameters:
    ///   - view: The current page, after its main-frame navigation commits.
    ///   - address: Its committed HTTPS location.
    /// - Returns: A bounded leaf summary, or nil for missing, changed or unevaluated trust.
    static func read(_ view: WKWebView, address: WebAddress) -> Self? {
        guard address.url.scheme?.lowercased() == "https", view.url == address.url,
            view.hasOnlySecureContent, let trust = view.serverTrust
        else { return nil }
        var result = SecTrustResultType.invalid
        // Security writes synchronously into the local result slot.
        guard unsafe SecTrustGetTrustResult(trust, &result) == errSecSuccess,
            result == .proceed || result == .unspecified,
            let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
            let leaf = chain.first, let name = SecCertificateCopySubjectSummary(leaf) as String?,
            name.utf8.count <= 512, !name.isEmpty, PageQuestion.clean(name) == name
        else { return nil }
        return Self(subject: name, expiry: SecCertificateCopyNotValidAfterDate(leaf) as Date?)
    }
}

/// Native causes of a failed secure connection, independent of remote diagnostic strings.
enum ConnectionFailure: Equatable {
    /// A certificate date is invalid.
    case date
    /// The validity period has not started.
    case future
    /// The certificate issuer is unknown.
    case issuer
    /// The system declined the server's identity.
    case untrusted
    /// A client certificate is required or was rejected.
    case client
    /// HTTPS could not be established.
    case transport

    /// Classifies the system's network error without exposing a destination.
    ///
    /// - Parameter error: The failed navigation's error.
    /// - Returns: The known TLS cause or nil for a different failure.
    static func reason(_ error: any Error) -> Self? {
        switch (error as? URLError)?.code {
        case .serverCertificateHasBadDate: .date
        case .serverCertificateNotYetValid: .future
        case .serverCertificateHasUnknownRoot: .issuer
        case .serverCertificateUntrusted: .untrusted
        case .clientCertificateRejected, .clientCertificateRequired: .client
        case .secureConnectionFailed, .appTransportSecurityRequiresSecureConnection: .transport
        default: nil
        }
    }
}
