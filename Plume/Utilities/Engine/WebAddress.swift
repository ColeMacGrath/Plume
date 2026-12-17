import Foundation
import Network

/// A bounded web address with an unambiguous ASCII host and no embedded credentials.
nonisolated struct WebAddress: Sendable, Equatable {
    /// The maximum size of input or an encoded address, in bytes.
    static let limit = 8192

    /// The validated absolute URL.
    let url: URL

    /// The ASCII host and explicit port, without a path or user information.
    let authority: String

    /// Checks a web URL before it crosses the engine boundary.
    ///
    /// Fails for a non-web scheme, ambiguous host, invalid port or oversized input.
    ///
    /// - Parameter url: A candidate address from WebKit or the address field.
    init?(_ url: URL) {
        let raw = url.absoluteString
        guard raw.utf8.count <= Self.limit, !raw.contains("\\"),
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
            let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
            parts.user == nil, parts.password == nil,
            let host = parts.encodedHost?.lowercased(), Self.valid(host)
        else { return nil }

        let source = raw.dropFirst(scheme.utf8.count + 3).prefix { !"/?#".contains($0) }
        var authority = host
        if let port = parts.port {
            guard (1...65535).contains(port) else { return nil }
            authority += ":\(port)"
        }
        guard source.lowercased() == authority else { return nil }
        self.url = url.absoluteURL
        self.authority = authority
    }

    private static func valid(_ host: String) -> Bool {
        guard !host.isEmpty, host.utf8.count <= 253, !host.contains("%") else { return false }
        if host.hasPrefix("[") && host.hasSuffix("]") {
            return IPv6Address(String(host.dropFirst().dropLast())) != nil
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard let last = labels.last else { return false }
        if last.allSatisfy(\.isNumber) || (last.hasPrefix("0x") && last.dropFirst(2).allSatisfy(\.isHexDigit)) {
            // Require four decimal octets. WebKit can interpret shorter or padded forms differently.
            return labels.count == 4
                && labels.allSatisfy { label in
                    guard let byte = UInt8(label) else { return false }
                    return String(byte) == label
                }
        }
        return labels.allSatisfy { label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }
}
