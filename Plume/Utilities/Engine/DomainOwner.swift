import Foundation

/// Tells which web hosts surely belong to the same owner.
nonisolated enum DomainOwner {
    /// Suffixes with unrelated owners that Apple’s list doesn’t have.
    private static let shared: Set<String> = ["local", "glitch.me"]

    /// Asks the system's cookie rules whether a parent domain belongs to one owner.
    ///
    /// Apple keeps the list of shared suffixes current and offers no other public way to read it. The store lives only
    /// in memory during this call.
    ///
    /// - Parameters:
    ///   - site: The parent domain.
    ///   - host: A name below it.
    /// - Returns: False for a suffix that unrelated sites share, such as `co.uk`.
    static func registrable(_ site: String, _ host: String) -> Bool {
        guard !shared.contains(site), let store = URLSessionConfiguration.ephemeral.httpCookieStorage,
            let page = URL(string: "https://\(host)/"), let sibling = URL(string: "https://plume-check.\(site)/")
        else { return false }
        let cookies = HTTPCookie.cookies(
            withResponseHeaderFields: ["Set-Cookie": "check=1; Domain=\(site); Path=/; Secure"], for: page)
        store.cookieAcceptPolicy = .always
        store.setCookies(cookies, for: page, mainDocumentURL: page)
        return store.cookies(for: sibling)?.isEmpty == false
    }

    /// Finds the domain that a host's owner registered.
    ///
    /// - Parameter host: A lowercase ASCII name, not a numeric address.
    /// - Returns: The shortest parent domain with one owner, or the host itself when it has none.
    static func domain(of host: String) -> String {
        let labels = host.split(separator: ".")
        // No shared suffix comes near this many labels, so a long made-up name can’t make the search expensive.
        for count in 2..<max(3, min(labels.count, 9)) where count < labels.count {
            let site = labels.suffix(count).joined(separator: ".")
            if registrable(site, host) { return site }
        }
        return host
    }

    /// Whether two hosts surely belong to the same owner.
    ///
    /// - Parameters:
    ///   - first: A lowercase host.
    ///   - second: Another lowercase host.
    /// - Returns: False for different numeric addresses and for sites that only share a suffix such as `co.uk`.
    static func sameOwner(_ first: String, _ second: String) -> Bool {
        func isName(_ host: String) -> Bool { !host.contains(":") && host.contains(where: \.isLetter) }
        return first == second || isName(first) && isName(second) && domain(of: first) == domain(of: second)
    }
}
