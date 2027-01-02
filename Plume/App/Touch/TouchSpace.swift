import SwiftUI

/// What the touch interface shows of a space.
struct TouchSpace: Identifiable, Equatable {
    /// The identity in the directory, or one that lasts only as long as the private space.
    let id: UUID
    /// The name that a person gave it.
    let name: String
    /// The color that the glass takes.
    let color: Color
    /// A custom mark for an ordinary space.
    let icon: SpaceIcon?
    /// Whether everything in it is forgotten when it closes.
    var isPrivate = false

    /// The letter on its button.
    var letter: String { icon?.emoji ?? String(name.prefix(1)).uppercased() }

    /// Shows an ordinary space.
    ///
    /// - Parameter listing: The space’s name and color.
    init(_ listing: SpaceListing) {
        id = listing.id
        name = listing.name
        color = listing.tint.color
        icon = listing.icon
    }

    /// Shows the private space.
    ///
    /// - Parameter id: An identity made up for this window.
    init(privately id: UUID) {
        self.id = id
        name = String(localized: "Private")
        color = Color(.sRGB, red: 0.36, green: 0.33, blue: 0.47)
        icon = nil
        isPrivate = true
    }
}
