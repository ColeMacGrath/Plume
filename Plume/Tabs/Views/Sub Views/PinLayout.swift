import SwiftUI

/// Places pinned tiles in as many columns as the sidebar has room for.
///
/// A wide member, such as a split group or a pin in a call, takes a line of its own without changing the order. One
/// layout holds every pin, so a tile keeps its identity while the sidebar changes size.
struct PinLayout: Layout {
    /// Marks a member that needs the whole width.
    struct Wide: LayoutValueKey {
        static let defaultValue = false
    }

    /// The positions for one proposed width, reused between measuring and placing.
    struct Cache {
        var width: CGFloat?
        var frames: [CGRect] = []
        var height: CGFloat = 0
    }

    /// Counts the tiles in one line.
    ///
    /// - Parameter width: The width inside the sidebar’s margins.
    /// - Returns: One for the rail, then three, four or five.
    nonisolated static func columns(in width: CGFloat) -> Int {
        let sidebar = width + 2 * Theme.inset
        return width < Theme.rail ? 1 : sidebar < 232 ? 3 : sidebar < 296 ? 4 : 5
    }

    nonisolated func makeCache(subviews: Subviews) -> Cache { Cache() }

    nonisolated func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }

    nonisolated func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? Theme.sidebar - 2 * Theme.inset
        arrange(width, subviews: subviews, cache: &cache)
        return CGSize(width: width, height: cache.height)
    }

    nonisolated func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) {
        arrange(bounds.width, subviews: subviews, cache: &cache)
        for (view, frame) in zip(subviews, cache.frames) {
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size))
        }
    }

    private nonisolated func arrange(_ width: CGFloat, subviews: Subviews, cache: inout Cache) {
        guard cache.width != width || cache.frames.count != subviews.count else { return }
        let columns = Self.columns(in: width)
        let gap = columns == 1 ? Theme.hair : Theme.tileGap
        let side = max(1, (width - gap * CGFloat(columns - 1)) / CGFloat(columns))
        var frames: [CGRect] = []
        frames.reserveCapacity(subviews.count)
        var column = 0
        var y: CGFloat = 0
        var line: CGFloat = 0
        func finishLine() {
            guard line > 0 else { return }
            y += line + gap
            column = 0
            line = 0
        }
        for view in subviews {
            let wide = view[Wide.self]
            if wide || column == columns { finishLine() }
            let span = wide ? width : side
            let height = view.sizeThatFits(ProposedViewSize(width: span, height: nil)).height
            frames.append(CGRect(x: CGFloat(column) * (side + gap), y: y, width: span, height: height))
            line = max(line, height)
            column += 1
            if wide { finishLine() }
        }
        finishLine()
        cache = Cache(width: width, frames: frames, height: max(0, y - gap))
    }
}
