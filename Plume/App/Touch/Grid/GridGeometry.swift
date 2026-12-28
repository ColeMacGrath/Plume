import SwiftUI

/// The cards of all tabs.
///
/// An even number of columns keeps the fold of iPhone Duo between cards.
nonisolated struct GridGeometry: Equatable {
    /// The height of the name under a card.
    static let labelHeight: CGFloat = 44
    /// Its size.
    let size: CGSize
    /// The size of a card.
    let cardSize: CGSize
    /// The height of all cards together.
    let height: CGFloat
    private let columns: [CGFloat]
    private let top: CGFloat

    /// Places a number of cards.
    init(count: Int, bar: BarGeometry) {
        size = bar.size
        let margin: CGFloat = bar.size.width > 560 ? 32 : 18, gap: CGFloat = 16
        // An iPhone on its side has its camera there.
        let left = bar.leadingRoom + max(margin, bar.rail == nil ? bar.insets.leading + 8 : 0)
        let right =
            bar.size.width - bar.trailingRoom
            - (bar.trailingRoom > 0 ? 8 : max(margin, bar.rail == nil ? bar.insets.trailing + 8 : 0))
        let room = right - left, number = (room - gap * 3) / 4 >= 150 ? 4 : 2
        // Never taller than the page itself, or its sides would be cut off.
        let isLandscape = bar.size.width > bar.size.height, shape = max(bar.size.height / max(bar.size.width, 1), 0.6)
        let ratio: CGFloat = min(isLandscape ? 0.84 : 1.24, shape)
        var width = (room - gap * CGFloat(number - 1)) / CGFloat(number)
        if let fold = bar.fold, fold.height > fold.width {
            let half = CGFloat(number / 2), gutter = max(fold.width, 0) / 2 + 10
            let sides = min(fold.midX - gutter - left, right - fold.midX - gutter)
            width = (sides - gap * (half - 1)) / half
            columns = (0..<number).map { index in
                let place = CGFloat(index)
                return place < half
                    ? fold.midX - gutter - (half - place) * width - (half - 1 - place) * gap
                    : fold.midX + gutter + (place - half) * (width + gap)
            }
        } else {
            let step = width + gap
            columns = (0..<number).map { left + CGFloat($0) * step }
        }
        cardSize = CGSize(width: width, height: width * ratio)
        top = max(bar.insets.top, 16) + 56
        let rows = (count + number - 1) / number
        height = top + CGFloat(rows) * (cardSize.height + Self.labelHeight) + 140
    }

    /// The picture part of a card, before scrolling.
    func card(_ index: Int) -> CGRect {
        let column = index % columns.count, row = index / columns.count
        return CGRect(
            origin: CGPoint(x: columns[column], y: top + CGFloat(row) * (cardSize.height + Self.labelHeight)),
            size: cardSize)
    }

    /// The line of cards at the top of the window.
    ///
    /// - Parameter scroll: How far the cards are scrolled.
    /// - Returns: Zero for the first line.
    func row(at scroll: CGFloat) -> Int { max(0, Int((scroll - top) / (cardSize.height + Self.labelHeight))) }

    /// The cards that can be seen, with a line more on both sides.
    ///
    /// - Parameters:
    ///   - row: The first line in the window.
    ///   - count: The number of cards.
    /// - Returns: Their places in the list.
    func visible(from row: Int, count: Int) -> Range<Int> {
        let lines = Int(size.height / (cardSize.height + Self.labelHeight)) + 4
        let first = min(max(0, row - 1) * columns.count, count)
        return first..<min(count, first + lines * columns.count)
    }

    /// How far to scroll so a card is in view when the grid opens.
    func scroll(showing index: Int) -> CGFloat {
        let most = max(0, height - size.height)
        return min(max(0, card(index).midY - size.height / 2), most)
    }
}
