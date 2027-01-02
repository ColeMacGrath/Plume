import SwiftUI

/// Uses the color of a space for words, symbols and small drawings.
private struct SpaceInk: ViewModifier {
    /// The color of the space.
    let color: Color
    /// Whether it colors only the controls inside, not every word.
    let isTint: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let ink = color.readable(in: scheme)
        if isTint { content.tint(ink) } else { content.foregroundStyle(ink) }
    }
}

extension View {
    /// Draws words and symbols in the color of a space, light enough for dark surfaces.
    ///
    /// - Parameter color: The color of the space.
    /// - Returns: The view in that color.
    func spaceInk(_ color: Color) -> some View { modifier(SpaceInk(color: color, isTint: false)) }

    /// Gives the controls inside the color of a space, light enough for dark surfaces.
    ///
    /// - Parameter color: The color of the space.
    /// - Returns: The view with that tint.
    func spaceTint(_ color: Color) -> some View { modifier(SpaceInk(color: color, isTint: true)) }
}
