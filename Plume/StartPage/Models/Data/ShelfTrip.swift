import Foundation
import SwiftUI

/// A return path from one pin to the tab that displayed its shelf.
struct ShelfTrip {
    /// Original start tab, absent on a fresh shelf until the first return.
    var home: UUID?
    /// Pin that opened, including its bounded fallback icon.
    let pin: ShelfPin
    /// A representative icon color sampled once for this flight.
    let backdrop: Color
    /// Original icon frame relative to the page area.
    var icon: CGRect
    /// One reversible movement, absent while reading.
    var flight: GenieFlight?
    /// A guarded preview held only during movement.
    var picture: PlatformImage?

    /// Starts a journey or skips movement if reduced motion is enabled.
    ///
    /// - Parameters:
    ///   - home: The source tab, or nil when only closed pins were restored.
    ///   - pin: The selected icon.
    ///   - icon: Its rectangle inside the page.
    ///   - still: Whether to switch without animation.
    ///   - now: The start time.
    init(home: UUID?, pin: ShelfPin, icon: CGRect, still: Bool, now: Date = .now) {
        self.home = home
        self.pin = pin
        backdrop = still ? pin.color : pin.backdrop
        self.icon = icon
        if !still { flight = GenieFlight(from: 0, to: 1, start: now, seconds: Theme.genie) }
    }

    /// Discards every picture when motion ends.
    mutating func settle() {
        flight = nil
        picture = nil
    }
}
