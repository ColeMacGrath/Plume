import Foundation

/// A bounded palette applied only to material behind native controls.
nonisolated enum SpaceTint: String, CaseIterable, Codable, Sendable {
    /// Plume's standard blue-green material.
    case lagoon
    /// A blue accent.
    case ocean
    /// A violet accent.
    case iris
    /// A warm accent.
    case amber
    /// A rose accent.
    case rose
}

/// The visible part of a profile, excluding website rules from the management interface.
nonisolated struct SpaceListing: Equatable, Identifiable, Sendable {
    /// A stable, opaque owner identity.
    let id: UUID
    /// The title displayed in every window.
    var name: String
    /// The selected accent.
    var tint: SpaceTint

    /// Creates a listing from the display fields of a validated profile.
    ///
    /// - Parameter details: An ordinary space.
    init(_ details: SpaceDetails) {
        id = details.id
        name = details.name
        tint = details.tint
    }

    /// Whether these entries can identify distinct spaces safely.
    ///
    /// - Parameter list: The proposed display order.
    /// - Returns: False for empty, ambiguous, spoofed or repeated names and identities.
    static func valid(_ list: [Self]) -> Bool {
        guard (1...1000).contains(list.count), Set(list.map(\.id)).count == list.count else { return false }
        var names: Set<String> = []
        for entry in list {
            let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard name == entry.name, !name.isEmpty, name.utf8.count <= 256,
                name.unicodeScalars.allSatisfy({ scalar in
                    switch scalar.properties.generalCategory {
                    case .format, .control, .lineSeparator, .paragraphSeparator: false
                    default: true
                    }
                }), names.insert(name.lowercased()).inserted
            else { return false }
        }
        return true
    }
}
