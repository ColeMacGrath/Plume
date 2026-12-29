import Foundation

/// What the person decided about one installed Chrome extension.
///
/// Everything beyond the reviewed installation starts as refused, and a damaged record reads as refused. Only
/// Plume’s own controls change it. No message from an extension or a page does.
nonisolated struct ChromeChoice: Codable, Equatable, Sendable {
    /// Whether Chromium loads the extension.
    var enabled = true
    /// Whether it may run scripts that no store reviewed, which script managers need.
    var userScripts = false
    /// Optional named access the person agreed to after installation.
    var permissions: [String] = []
    /// Optional sites the person agreed to after installation, as Chrome match patterns.
    var origins: [String] = []
    /// Whether its button stays beside the puzzle piece.
    var pinned = false
    /// Keys the person chose for its commands.
    ///
    /// An empty text means no keys.
    var shortcuts: [String: String] = [:]

    /// The part the engine enforces.
    struct Order: Encodable, Equatable, Sendable {
        let enabled: Bool
        let userScripts: Bool
        let permissions: [String]
        let origins: [String]
    }

    /// What the engine must follow, without keys or the pin.
    var order: Order {
        Order(enabled: enabled, userScripts: userScripts, permissions: permissions, origins: origins)
    }
}

/// An extension that Chromium may load, as Plume names it to the engine before each start.
nonisolated struct ChromeApproval: Encodable, Equatable, Sendable {
    /// One version that may run, with what the person allowed for exactly that version.
    struct Version: Encodable, Equatable, Sendable {
        /// Its files, from ``ChromeExtension/digest(of:)``.
        ///
        /// Absent for an extension from before Plume kept this, which the engine accepts once.
        let digest: String?
        /// The person’s choice, without access that this version no longer declares.
        let choice: ChromeChoice.Order
    }

    /// The most extensions the engine takes in one start.
    static let limit = 256

    /// The store identifier.
    let id: String
    /// The version in use and, while an update waits, the next one.
    let versions: [Version]

    /// Describes one extension whose versions share a choice.
    ///
    /// - Parameters:
    ///   - id: The store identifier.
    ///   - digests: The files it may have.
    ///   - choice: The person’s decisions.
    init(id: String, digests: [String], choice: ChromeChoice) {
        self.id = id
        versions =
            digests.isEmpty
            ? [Version(digest: nil, choice: choice.order)]
            : digests.map { Version(digest: $0, choice: choice.order) }
    }

    /// Describes one installed extension.
    ///
    /// - Parameter item: The extension with its choice and any waiting version.
    init(_ item: ChromeStore.Item) {
        id = item.id
        var versions: [Version] = []
        if item.digest != nil || item.nextDigest == nil {
            versions.append(Version(digest: item.digest, choice: item.details.keeping(item.choice).order))
        }
        if let next = item.next, let digest = item.nextDigest {
            versions.append(Version(digest: digest, choice: next.keeping(item.choice).order))
        }
        self.versions = versions
    }
}

nonisolated extension ChromeChoice {
    /// Reads a saved choice.
    ///
    /// A missing value keeps its default, and no default allows anything.
    ///
    /// - Parameter decoder: The saved list.
    /// - Throws: When the record isn’t an object.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // An unreadable switch can’t mean on, because the person may have turned the extension off.
        enabled = values.contains(.enabled) ? (try? values.decode(Bool.self, forKey: .enabled)) ?? false : true
        userScripts = (try? values.decode(Bool.self, forKey: .userScripts)) ?? false
        permissions = (try? values.decode([String].self, forKey: .permissions)) ?? []
        origins = (try? values.decode([String].self, forKey: .origins)) ?? []
        pinned = (try? values.decode(Bool.self, forKey: .pinned)) ?? false
        shortcuts = (try? values.decode([String: String].self, forKey: .shortcuts)) ?? [:]
    }
}
