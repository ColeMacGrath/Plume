import CoreGraphics
import Foundation

/// A small, display-only representation of a pin with a window-local identity.
struct ShelfPin: Identifiable {
    /// The only value passed back to the app for activation.
    let id: UUID
    /// A single bounded caption.
    let name: String
    /// The validated site authority, independent of the page title.
    let site: String
    /// The same fallback as the sidebar, also used during the flight.
    let initial: String
    /// An already decoded thumbnail, if within the display budget.
    let image: CGImage?
    /// Whether an open or sleeping tab belongs to this pin.
    let open: Bool
    /// Whether the pin can have its own name, icon and address, which private windows never save.
    let editable: Bool

    /// Creates a shelf item without resolving a site or decoding more pixels.
    ///
    /// - Parameters:
    ///   - id: The original tab identity.
    ///   - title: An optional, untrusted page caption.
    ///   - site: The committed destination's authority.
    ///   - image: A thumbnail from the page, if available.
    ///   - open: Whether the tab has yet to be closed.
    ///   - editable: Whether the window can save changes to it.
    init(id: UUID, title: String?, site: String, image: CGImage?, open: Bool, editable: Bool = false) {
        self.id = id
        self.site = String(site.unicodeScalars.prefix(255))
        let invalid = CharacterSet.controlCharacters.union(.newlines)
        var text = String.UnicodeScalarView()
        for scalar in (title ?? "").unicodeScalars.prefix(64) where !invalid.contains(scalar) {
            text.append(scalar)
        }
        let trimmed = String(text).trimmingCharacters(in: .whitespacesAndNewlines)
        let caption = PageDecoration.caption(title: trimmed, site: self.site)
        name = String(caption.unicodeScalars.prefix(64))
        initial = PageDecoration.initial(title: trimmed, site: self.site) ?? ""
        self.image = image.flatMap { Self.fits($0) ? $0 : nil }
        self.open = open
        self.editable = editable
    }

    /// Accepts ordinary site thumbnails or the exact square returned for larger custom pictures.
    /// - Parameter image: A decoded raster supplied by the tab.
    /// - Returns: Whether the shelf can draw and sample this already decoded picture.
    static func fits(_ image: CGImage) -> Bool {
        IsolatedImage.fitsIcon(image) || (image.width == IsolatedImage.pinSide && image.height == IsolatedImage.pinSide)
    }
}
