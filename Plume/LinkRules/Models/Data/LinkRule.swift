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

/// An application in the shared Applications folder and its signing identity.
nonisolated struct LinkBrowser: Hashable, Codable, Sendable {
    /// The bundle's filename with no extension.
    let name: String
    /// The identifier from the validated signature.
    let identifier: String
    /// The team from the validated signature or the platform identity.
    let team: String

    /// Whether every stored component can safely be used as a local identity.
    var valid: Bool {
        !name.isEmpty && name.utf8.count <= 80 && name.first != "."
            && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || " .-_".contains($0)) }
            && !identifier.isEmpty && identifier.utf8.count <= 200
            && identifier.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-".contains($0)) }
            && (team == "Apple"
                || team.utf8.count == 10 && team.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) })
    }
}
