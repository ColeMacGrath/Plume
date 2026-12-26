import SwiftUI

/// Two views in a column, the second one on top.
///
/// Changing to it keeps the text and the keyboard.
struct FieldFirst: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    /// Puts the content in place.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let field = subviews[1].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        subviews[1].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: field.height))
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: bounds.minY + field.height),
            proposal: ProposedViewSize(width: bounds.width, height: max(0, bounds.height - field.height)))
    }
}
