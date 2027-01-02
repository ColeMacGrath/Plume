import Foundation

/// A named accent or an opaque, three-byte sRGB selection from the system picker.
nonisolated struct SpaceTint: RawRepresentable, Codable, Hashable, Sendable {
    /// The original five names retain their on-disk spelling.
    let rawValue: String
    /// Components for a custom color, absent for named colors.
    let rgb: UInt32?

    private init(_ name: String) {
        rawValue = name
        rgb = nil
    }

    /// The original palette understood by the first sync format.
    static let lagoon = Self("lagoon"), ocean = Self("ocean"), iris = Self("iris")
    /// Warm accents in the original palette.
    static let amber = Self("amber"), rose = Self("rose")
    /// Further choices for the two rows of swatches.
    static let forest = Self("forest"), sky = Self("sky"), plum = Self("plum")
    /// Earth tones and a neutral accent.
    static let clay = Self("clay"), slate = Self("slate")
    /// Stable display order shared across all editors.
    static let allCases = [lagoon, ocean, iris, amber, rose, forest, sky, plum, clay, slate]

    /// Whether a client with the original palette would refuse this color.
    var needsUpgrade: Bool {
        switch self {
        case .lagoon, .ocean, .iris, .amber, .rose: false
        default: true
        }
    }

    /// Accepts only a known preset or exactly six lowercase ASCII hex digits after a hash.
    ///
    /// - Parameter rawValue: The saved or synced value.
    init?(rawValue: String) {
        guard rawValue.utf8.count <= 7 else { return nil }
        if let preset = Self.allCases.first(where: { $0.rawValue == rawValue }) {
            self = preset
            return
        }
        guard rawValue.utf8.count == 7, rawValue.first == "#",
            rawValue.utf8.dropFirst().allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
            let value = UInt32(rawValue.dropFirst(), radix: 16)
        else { return nil }
        self.rawValue = rawValue
        rgb = value
    }

    /// Quantizes the picker’s extended sRGB values to one opaque color, clipping out-of-gamut components.
    ///
    /// - Parameters:
    ///   - red: The red component.
    ///   - green: The green component.
    ///   - blue: The blue component.
    init(red: Float, green: Float, blue: Float) {
        func byte(_ value: Float) -> UInt32 {
            value.isFinite ? UInt32((min(1, max(0, value)) * 255).rounded()) : 0
        }
        let value = byte(red) << 16 | byte(green) << 8 | byte(blue)
        let digits = String(value, radix: 16)
        rawValue = "#" + String(repeating: "0", count: 6 - digits.count) + digits
        rgb = value
    }
}

/// The visible part of a profile, excluding website rules from the management interface.
nonisolated struct SpaceListing: Hashable, Identifiable, Sendable {
    /// A stable, opaque owner identity.
    let id: UUID
    /// The title displayed in every window.
    var name: String
    /// The selected accent.
    var tint: SpaceTint
    /// An optional mark independent of the visible name.
    var icon: SpaceIcon?

    /// Creates a listing from the display fields of a validated profile.
    ///
    /// - Parameter details: An ordinary space.
    init(_ details: SpaceDetails) {
        id = details.id
        name = details.name
        tint = details.tint
        icon = details.icon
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
