import Foundation

/// Converts a submitted address or search into a web request without contacting a server.
nonisolated enum AddressInput {
    /// Parses a submitted line, preferring HTTPS for web addresses.
    ///
    /// - Parameters:
    ///   - input: The complete line from the address field.
    ///   - search: Builds the selected engine's address after local address checks.
    /// - Returns: A checked address or search, or nil for unsafe or incomplete input.
    static func destination(_ input: String, search: (String) -> WebAddress? = googleSearch) -> WebAddress? {
        guard input.utf8.count <= WebAddress.limit,
            input.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
            !input.contains("\\")
        else { return nil }
        let text = input.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !text.hasPrefix("/") else { return nil }
        let lower = text.lowercased()
        // plume-allow: Identify explicitly typed schemes for the native HTTP consent check.
        let explicit = lower.hasPrefix("https://") || lower.hasPrefix("http://")
        let authority = text.prefix { !"/?#".contains($0) }
        let words = authority.contains(where: \.isWhitespace)
        // A single name that ends in a slash is a device on the local network, not a phrase.
        let named = !words && !authority.isEmpty && text.dropFirst(authority.count) == "/"
        let looksLikeHost =
            authority.unicodeScalars.contains { ".。．｡".unicodeScalars.contains($0) } || authority.hasPrefix("[")
            || authority.lowercased() == "localhost" || lower.hasPrefix("localhost:") || named

        if explicit || (looksLikeHost && !words) {
            guard var parts = URLComponents(string: explicit ? text : "https://" + text),
                let original = parts.url, WebAddress(original) != nil
            else { return nil }
            // A directly entered private IPv4 address can offer an isolated HTTP visit
            // after its exact HTTPS upgrade fails. Explicit HTTPS always stays secure.
            if !explicit, HTTPDestination.privateIPv4(original) { parts.scheme = "http" }
            return parts.url.flatMap {
                WebAddress.submitted($0, typed: true, explicitHTTP: explicit && original.scheme?.lowercased() == "http")
            }
        }
        // Don't send a malformed address, app link, file path or possible credential to search.
        let path =
            text.hasPrefix("~") || (!text.contains(where: \.isWhitespace) && text.count(where: { $0 == "/" }) > 1)
        guard !text.contains("//"), !text.contains("@"), !path,
            !text.prefix(while: { !$0.isWhitespace }).contains(":")
        else { return nil }
        return search(text)
    }

    /// Builds a search without ever treating a suggestion as a URL.
    ///
    /// - Parameter text: The phrase confirmed by the user.
    /// - Returns: A Google search URL, or nil if the phrase exceeds input limits.
    static func googleSearch(_ text: String) -> WebAddress? {
        guard !text.isEmpty, text.utf8.count <= WebAddress.limit else { return nil }
        var search = URLComponents()
        search.scheme = "https"
        search.host = "www.google.com"
        search.path = "/search"
        search.queryItems = [URLQueryItem(name: "q", value: text)]
        search.percentEncodedQuery = search.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return search.url.flatMap(WebAddress.init)
    }
}
