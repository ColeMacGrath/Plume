import Observation

/// Remembers the pin whose cloud is on screen, apart from the page that draws it.
///
/// Removing the last pin can replace the start page. The cloud goes on in the new one.
@Observable final class ShelfExit {
    /// The pin that just left, or nil when nothing is moving.
    var farewell: ShelfFarewell?
}
