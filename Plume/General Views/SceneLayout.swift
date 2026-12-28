import SwiftUI

/// Stacks a drawing above its words, which always come first.
///
/// The drawing shrinks in a short window and disappears before the words would have to scroll.
nonisolated struct SceneLayout: Layout {
    /// The width of the full drawing.
    let drawing: CGFloat
    /// The widest line of text.
    let words: CGFloat
    /// The space between both.
    let spacing: CGFloat
    /// The visible height, for a layout inside a scroll view.
    ///
    /// Otherwise the proposed height counts.
    var room: CGFloat?

    /// Below this height nobody can read the drawing.
    private static let smallest: CGFloat = 84

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = sizes(proposal, subviews)
        let width = proposal.width.map { $0.isFinite ? $0 : words } ?? max(sizes.art.width, sizes.text.width)
        return CGSize(width: width, height: sizes.text.height + (sizes.art.height > 0 ? sizes.art.height + spacing : 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let sizes = sizes(ProposedViewSize(width: bounds.width, height: proposal.height), subviews)
        subviews[0].place(
            at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top, proposal: ProposedViewSize(sizes.art))
        subviews[1].place(
            at: CGPoint(x: bounds.midX, y: bounds.maxY), anchor: .bottom, proposal: ProposedViewSize(sizes.text))
    }

    private func sizes(_ proposal: ProposedViewSize, _ subviews: Subviews) -> (art: CGSize, text: CGSize) {
        guard subviews.count == 2 else { return (.zero, .zero) }
        let width = proposal.width ?? words
        let text = subviews[1].sizeThatFits(ProposedViewSize(width: min(width, words), height: nil))
        let free = (room ?? proposal.height ?? .infinity) - text.height - spacing
        let ratio = VaneScene.space.height / VaneScene.space.width
        let height = min(min(drawing, width) * ratio, free)
        guard height >= Self.smallest else { return (.zero, text) }
        return (CGSize(width: height / ratio, height: height), text)
    }
}
