import Foundation

/// A pin that just left the shelf, kept only while its cloud is on screen.
struct ShelfFarewell: Identifiable {
    /// Tells two removals apart, even of the same site.
    let id = UUID()
    /// The pin as it looked, with its small picture.
    let pin: ShelfPin
    /// Where it was let go, in the start page’s coordinates.
    let center: CGPoint
    /// When it was let go.
    let start: Date
}
