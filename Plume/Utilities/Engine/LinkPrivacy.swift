import Foundation
import Observation

/// Removes known advertising fields without rebuilding the path or any surviving value.
nonisolated enum LinkPrivacy {
    private static let trackers: Set<String> = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content", "utm_id",
        "fbclid", "gclid", "dclid", "msclkid", "mc_cid", "mc_eid", "igshid", "ttclid", "li_fat_id",
    ]
    private static let sensitive: Set<String> = [
        "signature", "sig", "token", "state", "code", "access_token", "redirect_uri",
        "redirect", "return_to", "url", "next", "destination", "hmac", "key", "expires", "samlrequest",
        "oauth_signature", "id_token", "jwt", "nonce",
    ]

    /// Cleans one link, preserving opaque, signed, redirect and authorization requests.
    ///
    /// - Parameter address: A previously checked web address.
    /// - Returns: An equivalent HTTPS destination or the unchanged original on any ambiguity.
    static func clean(_ address: WebAddress) -> WebAddress {
        guard address.url.scheme?.lowercased() == "https",
            var parts = URLComponents(url: address.url, resolvingAgainstBaseURL: false),
            let query = parts.percentEncodedQuery, !query.isEmpty, !query.contains(";")
        else { return address }
        var kept: [Substring] = []
        var changed = false
        for field in query.split(separator: "&", omittingEmptySubsequences: false) {
            let name = field.prefix { $0 != "=" }
            guard !name.isEmpty,
                name.utf8.allSatisfy({ byte in
                    (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte)
                        || byte == 45 || byte == 95 || byte == 46
                })
            else { return address }
            let key = name.lowercased()
            guard !sensitive.contains(key), !key.hasPrefix("x-amz-"), !key.hasPrefix("x-goog-") else { return address }
            if trackers.contains(key) { changed = true } else { kept.append(field) }
        }
        guard changed else { return address }
        parts.percentEncodedQuery = kept.isEmpty ? nil : kept.joined(separator: "&")
        guard let url = parts.url, let result = WebAddress(url), result.authority == address.authority,
            let original = URLComponents(url: address.url, resolvingAgainstBaseURL: false),
            parts.scheme == original.scheme, parts.percentEncodedPath == original.percentEncodedPath,
            parts.percentEncodedFragment == original.percentEncodedFragment
        else { return address }
        return result
    }

    /// Builds a secure alternative without forwarding an insecure port.
    ///
    /// - Parameter url: A direct link from the current document.
    /// - Returns: The upgraded destination, or nil for anything other than standard HTTP.
    static func upgrade(_ url: URL?) -> WebAddress? {
        guard let url, url.scheme?.lowercased() == "http", WebAddress(url) != nil,
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.port == nil || parts.port == 80
        else { return nil }
        parts.scheme = "https"
        parts.port = nil
        return parts.url.flatMap(WebAddress.init)
    }
}

/// Temporary outgoing link settings shared only within one website store.
@Observable final class LinkSettings {
    private var exceptions: Set<String> = []

    /// Reports the current cleaning preference for a source site.
    ///
    /// - Parameter site: The trusted page's normalized authority.
    /// - Returns: True unless cleaning was paused during this session.
    func cleans(_ site: String) -> Bool { !exceptions.contains(site) }

    /// Changes cleaning for links followed from a single site until the store closes.
    ///
    /// - Parameter site: The trusted source authority.
    func toggle(_ site: String) {
        if exceptions.remove(site) == nil { exceptions.insert(site) }
    }

    /// Forgets all exceptions when clearing the entire space.
    func clear() { exceptions.removeAll() }
}
