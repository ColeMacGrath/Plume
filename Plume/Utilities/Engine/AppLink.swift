import Foundation

/// A website's request to open another app through its custom URL scheme.
///
/// Sign-in pages use these links to return to a desktop app, for example a Return to app
/// button after signing in. Plume never opens one silently. The browser asks the person
/// first, naming the verified site and the signed app macOS would use.
nonisolated struct AppLink: Sendable, Equatable {
    /// The complete link passed unchanged to the app after consent.
    let url: URL
    /// The lowercase custom scheme, such as `claude`.
    let scheme: String

    /// Schemes that load web content, reach files or network shares, or run commands and scripts.
    ///
    /// These keep their existing handling or stay blocked even with consent.
    static let excluded: Set<String> = [
        "http", "https", "about", "blob", "data", "file", "javascript", "vbscript", "view-source",
        "webkit-extension", "safari-web-extension", "chrome-extension", "moz-extension",
        "ftp", "ftps", "sftp", "ssh", "telnet", "smb", "afp", "nfs", "cifs", "vnc", "rdp", "x-man-page",
        "x-apple-helpviewer", "help", "applescript", "shortcuts", "workflow", "itms-services",
    ]

    /// Recognizes a bounded custom scheme link without interpreting its contents.
    ///
    /// Fails for web schemes, excluded schemes, credentials or oversized links.
    ///
    /// - Parameter url: The navigation target supplied by WebKit.
    init?(_ url: URL?) {
        guard let url, url.baseURL == nil, let raw = url.scheme,
            (2...40).contains(raw.utf8.count), raw.first?.isLetter == true,
            raw.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }),
            url.absoluteString.utf8.count <= WebAddress.limit,
            url.user(percentEncoded: true) == nil, url.password(percentEncoded: true) == nil
        else { return nil }
        let scheme = raw.lowercased()
        guard !Self.excluded.contains(scheme), !scheme.hasPrefix("x-apple"), !scheme.hasPrefix("plume") else {
            return nil
        }
        self.url = url
        self.scheme = scheme
    }
}
