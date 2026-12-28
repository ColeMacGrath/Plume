import SwiftUI

/// The visible part of a page, cropped to a card while it shrinks.
nonisolated struct PageShape: Shape {
    /// The visible width.
    var width: CGFloat
    /// The visible height.
    var height: CGFloat
    /// The round corners, zero for a page that fills the window.
    var corner: CGFloat

    /// What an animation moves.
    var animatableData: AnimatableValues<CGFloat, CGFloat, CGFloat> {
        get { AnimatableValues(width, height, corner) }
        set { (width, height, corner) = newValue.value }
    }

    /// Draws the shape.
    func path(in rect: CGRect) -> Path {
        let page = CGRect(x: 0, y: 0, width: min(width, rect.width), height: min(height, rect.height))
        // A plain rectangle needs no mask, so a page at rest costs nothing.
        return corner < 0.5 ? Path(page) : Path(roundedRect: page, cornerRadius: corner, style: .continuous)
    }
}

/// The circle that a page opens in, or the whole page at rest.
nonisolated struct CircleShape: Shape {
    /// The size at rest, larger than any window.
    static let open: CGFloat = 5000
    /// The size now.
    var radius: CGFloat
    /// The middle, measured in the page.
    let center: CGPoint

    /// What an animation moves.
    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    /// Draws the shape.
    func path(in rect: CGRect) -> Path {
        guard radius < 4000 else { return Path(rect) }
        return Path(
            ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }
}
