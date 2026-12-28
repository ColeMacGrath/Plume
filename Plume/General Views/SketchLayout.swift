import SwiftUI

/// Places each part of a drawing at its own bounds, at any size.
nonisolated struct SketchLayout: Layout {
    /// The area of the drawing that fills this layout.
    let space: CGRect

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard space.width > 0, space.height > 0 else { return .zero }
        let scale = min(
            (proposal.width ?? space.width) / space.width, (proposal.height ?? space.height) / space.height)
        guard scale.isFinite else { return space.size }
        return CGSize(width: space.width * scale, height: space.height * scale)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard space.width > 0 else { return }
        let scale = bounds.width / space.width
        for part in subviews {
            let place = part[SketchBounds.self]
            part.place(
                at: CGPoint(
                    x: bounds.minX + (place.minX - space.minX) * scale,
                    y: bounds.minY + (place.minY - space.minY) * scale),
                proposal: ProposedViewSize(width: place.width * scale, height: place.height * scale))
        }
    }
}

/// The bounds of a part in the drawing’s points.
nonisolated struct SketchBounds: LayoutValueKey {
    static let defaultValue = CGRect.zero
}
