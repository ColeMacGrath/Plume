import Foundation

/// A single user-selected destination for links from other applications.
nonisolated struct LinkRule: Codable, Identifiable, Equatable, Sendable {
    /// A local profile or a signed web handler.
    enum Target: Codable, Hashable, Sendable {
        /// A stable ordinary profile.
        case space(UUID)
        /// The application identity selected on the local device.
        case browser(LinkBrowser)

        /// The words for this destination.
        ///
        /// - Parameter space: Finds the name of a space that still exists.
        /// - Returns: The name of the space or the app, or a note that the space is gone.
        func name(space: (UUID) -> String?) -> String {
            switch self {
            case .space(let id): space(id) ?? String(localized: "Unavailable space")
            case .browser(let app): app.name
            }
        }
    }

    /// The normalized domain shown in the editor.
    let id: String
    /// The only permitted destination of this rule.
    let target: Target

    /// Accepts only unambiguous, exact ASCII domain names.
    ///
    /// - Parameter text: A domain with no scheme, port, path or credentials.
    /// - Returns: A canonical domain or nil for an ambiguous or unsupported value.
    static func domain(_ text: String) -> String? {
        guard text.utf8.count <= 253, text.utf8.allSatisfy({ $0 < 128 }) else { return nil }
        let host = text.lowercased()
        guard host.contains("."), !host.contains(":"), host.last?.isLetter == true,
            !host.split(separator: ".").contains(where: { $0.hasPrefix("xn--") }),
            let url = URL(string: "https://" + host, encodingInvalidCharacters: false),
            WebAddress(url)?.authority == host
        else { return nil }
        return host
    }
}
