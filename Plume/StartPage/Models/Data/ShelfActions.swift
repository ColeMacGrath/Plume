import CoreGraphics
import Foundation

/// What the shelf asks its window to do with the saved pins.
struct ShelfActions {
    /// Puts a pin before another one, or last.
    let move: (_ pin: UUID, _ next: UUID?) -> Void
    /// Takes a pin off the shelf.
    ///
    /// The point is its middle in the start page’s coordinates.
    let remove: (ShelfPin, CGPoint) -> Void
    /// Opens the editor for a pin’s name, icon and address.
    let edit: (UUID) -> Void
}
